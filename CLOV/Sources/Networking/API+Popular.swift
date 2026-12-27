import Foundation
import Supabase

extension API {
    private struct PopularParams: Encodable {
        let pLimit: Int
        let pOffset: Int
        let pWindowDays: Int
    }

    private struct PopularRow: Decodable {
        let id: UUID
    }

    /// Popular public Fit-Checks from the last `windowDays` days, most voted
    /// and discussed first. Meant as the cold-start feed when a new user has no
    /// friends or follows. Requires migration 20261102000300.
    static func fetchPopularFeed(offset: Int, limit: Int, windowDays: Int = 7) async throws -> FeedPageResult {
#if DEBUG
        if SampleData.isActive {
            return SampleData.feedPage(offset: offset, limit: limit, search: "", occasion: nil, followingIDs: nil)
        }
#endif
        let ranked: [PopularRow] = try await client
            .rpc("popular_fit_checks", params: PopularParams(pLimit: limit, pOffset: offset, pWindowDays: windowDays))
            .execute().value
        let visible = try await loadRankedFeedItems(ids: ranked.map(\.id))
        return FeedPageResult(items: visible, fetchedCount: ranked.count)
    }

    /// Feed rows for ids an RPC ranked, in that order, with prompts and signed
    /// photos, minus blocked authors. Ids the caller can no longer read are dropped.
    static func loadRankedFeedItems(ids: [UUID]) async throws -> [FeedItemDTO] {
        guard !ids.isEmpty else { return [] }
        async let blockedTask = fetchBlockedUserIDs()
        let rows: [FeedItemDTO] = try await client.from("fit_checks")
            .select(feedColumns)
            .in("id", values: ids)
            .execute().value
        // The IN query has no order; restore the server's ranking.
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = ids.compactMap { byID[$0] }

        let blocked = try await blockedTask
        let withPrompts = await attachVotePrompts(ordered)
        return try await signFeedPhotos(withPrompts.filter { !blocked.contains($0.creatorId) })
    }
}
