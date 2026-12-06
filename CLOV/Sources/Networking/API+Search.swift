import Foundation
import Supabase

/// How looks in search results and on a tag page are ordered.
enum LookSort: String, CaseIterable, Identifiable {
    case popular, newest

    var id: String { rawValue }
    var title: String { self == .popular ? "Popular" : "Newest" }
}

extension API {
    private struct TrendingParams: Encodable {
        let pWindowDays: Int
        let pLimit: Int
    }

    private struct LookSearchParams: Encodable {
        let pQuery: String?
        let pTag: String?
        let pSort: String
        let pLimit: Int
        let pOffset: Int
    }

    private struct TextSearchParams: Encodable {
        let pQuery: String
        let pLimit: Int
    }

    private struct RankedRow: Decodable {
        let id: UUID
    }

    /// Most-used tags and occasions on recent posts the viewer can see, busiest
    /// first. Requires migration 20261206000500.
    static func fetchTrendingTags(windowDays: Int = 14, limit: Int = 12) async throws -> [TagCount] {
#if DEBUG
        if SampleData.isActive { return SampleData.trendingTags }
#endif
        return try await client
            .rpc("trending_tags", params: TrendingParams(pWindowDays: windowDays, pLimit: limit))
            .execute().value
    }

    /// Looks matching `query` (title, caption, occasion, tags) and/or exactly tagged
    /// `tag`, in `sort` order. Until migration 20261206000600 is applied, a text
    /// search falls back to the older caption-only feed search.
    static func searchLooks(query: String?, tag: String?, sort: LookSort, offset: Int, limit: Int,
                            friendIDs: Set<UUID>) async throws -> FeedPageResult {
#if DEBUG
        if SampleData.isActive {
            return SampleData.searchLooks(query: query, tag: tag, sort: sort, offset: offset, limit: limit)
        }
#endif
        do {
            let params = LookSearchParams(pQuery: query, pTag: tag, pSort: sort.rawValue, pLimit: limit, pOffset: offset)
            let ranked: [RankedRow] = try await client.rpc("search_fit_checks", params: params).execute().value
            let items = try await loadRankedFeedItems(ids: ranked.map(\.id))
            return FeedPageResult(items: items, fetchedCount: ranked.count)
        } catch where isMissingColumnError(error) {
            Log.app.error("search_fit_checks unavailable, using caption search: \(error.localizedDescription)")
            return try await fetchFeedPage(offset: offset, limit: limit, search: query ?? "", occasion: tag,
                                           followingIDs: nil, friendIDs: friendIDs)
        }
    }

    /// Tags and occasions containing `query`, with visible look counts. Until
    /// migration 20261206000600 is applied, matches the known vocabulary without counts.
    static func searchTags(query: String, limit: Int = 20) async throws -> [TagCount] {
#if DEBUG
        if SampleData.isActive { return SampleData.searchTags(query: query) }
#endif
        do {
            return try await client.rpc("search_tags", params: TextSearchParams(pQuery: query, pLimit: limit))
                .execute().value
        } catch where isMissingColumnError(error) {
            Log.app.error("search_tags unavailable, using the known tags: \(error.localizedDescription)")
            return SearchVocabulary.fallbackTrending.filter { $0.tag.localizedCaseInsensitiveContains(query) }
        }
    }

    /// People whose nickname or CLO·V ID contains `query` (2+ characters), never the
    /// caller or a blocked pair. Until migration 20261206000600 is applied, uses the
    /// Friends search and drops blocked people here.
    static func searchPeople(query: String, excluding userId: UUID, limit: Int = 20) async throws -> [AuthorInfoWithId] {
#if DEBUG
        if SampleData.isActive { return SampleData.searchProfiles(query: query, excluding: userId) }
#endif
        do {
            return try await client.rpc("search_people", params: TextSearchParams(pQuery: query, pLimit: limit))
                .execute().value
        } catch where isMissingColumnError(error) {
            Log.app.error("search_people unavailable, using profile search: \(error.localizedDescription)")
            async let blockedTask = fetchBlockedUserIDs()
            let term = SearchTerm.sanitized(query)
            guard term.count >= 2 else { return [] }
            let people: [AuthorInfoWithId] = try await client.from("profiles")
                .select("id, nickname, account_code, avatar_url")
                .or("nickname.ilike.%\(term)%,account_code.ilike.%\(term)%")
                .neq("id", value: userId).limit(limit).execute().value
            let blocked = try await blockedTask
            return people.filter { !blocked.contains($0.id) }
        }
    }
}
