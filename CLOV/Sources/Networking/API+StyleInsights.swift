import Foundation
import Supabase

extension API {
    // MARK: - Profile Insights

    /// Votes on the user's own looks plus their own voting, for one range.
    /// Row-level security already lets a creator read every vote on their posts.
    static func fetchStyleInsights(userId: UUID, range: InsightsRange) async throws -> StyleInsights {
#if DEBUG
        if SampleData.isActive { return SampleData.styleInsights(range) }
#endif
        let now = Date()
        let calendar = Calendar.current
        async let received = fetchReceivedVotes(
            creatorId: userId, since: StyleInsightsCalculator.receivedSince(range, now: now, calendar: calendar))
        async let cast = fetchCastVoteDates(
            voterId: userId, since: StyleInsightsCalculator.castSince(range, now: now, calendar: calendar))
        async let posts = fetchInsightPosts(creatorId: userId)
        async let photos = fetchInsightPhotos(creatorId: userId)

        let insights = try await StyleInsightsCalculator.make(
            range: range, now: now, calendar: calendar,
            received: received, posts: posts, photos: photos, castDates: cast)
        guard let look = insights.topLook else { return insights }
        let signed = try await signedPhotoURLs([look.photoURL])
        return insights.withTopLook(look.withPhotoURL(signed[look.photoURL] ?? ""))
    }

    private static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    private static func fetchReceivedVotes(creatorId: UUID, since: Date?) async throws -> [StyleInsightsInput.ReceivedVote] {
        struct Row: Decodable {
            let fitCheckId: UUID
            let photoId: UUID
            let createdAt: Date
        }
        let rows: [Row] = try await Paging.collectAll { range in
            var query = client.from("fit_check_votes")
                .select("fit_check_id, photo_id, created_at, fit_checks!inner(creator_id)")
                .eq("fit_checks.creator_id", value: creatorId)
                .neq("voter_id", value: creatorId)
            if let since { query = query.gte("created_at", value: iso(since)) }
            return try await query
                .order("created_at").order("id")
                .range(from: range.lowerBound, to: range.upperBound)
                .execute().value
        }
        return rows.map { .init(fitCheckId: $0.fitCheckId, photoId: $0.photoId, createdAt: $0.createdAt) }
    }

    private static func fetchCastVoteDates(voterId: UUID, since: Date?) async throws -> [Date] {
        struct Row: Decodable { let createdAt: Date }
        let rows: [Row] = try await Paging.collectAll { range in
            var query = client.from("fit_check_votes")
                .select("created_at")
                .eq("voter_id", value: voterId)
            if let since { query = query.gte("created_at", value: iso(since)) }
            return try await query
                .order("created_at").order("id")
                .range(from: range.lowerBound, to: range.upperBound)
                .execute().value
        }
        return rows.map(\.createdAt)
    }

    private static func fetchInsightPosts(creatorId: UUID) async throws -> [StyleInsightsInput.Post] {
        struct Row: Decodable {
            let id: UUID
            let caption: String?
            let occasion: String?
        }
        let rows: [Row] = try await Paging.collectAll { range in
            try await client.from("fit_checks")
                .select("id, caption, occasion")
                .eq("creator_id", value: creatorId)
                .neq("status", value: "draft")
                .order("id")
                .range(from: range.lowerBound, to: range.upperBound)
                .execute().value
        }
        return rows.map { .init(id: $0.id, caption: $0.caption, occasion: $0.occasion) }
    }

    private static func fetchInsightPhotos(creatorId: UUID) async throws -> [StyleInsightsInput.Photo] {
        struct Row: Decodable {
            let id: UUID
            let fitCheckId: UUID
            let position: Int
            let imageUrl: String
        }
        let rows: [Row] = try await Paging.collectAll { range in
            try await client.from("fit_check_photos")
                .select("id, fit_check_id, position, image_url, fit_checks!inner(creator_id)")
                .eq("fit_checks.creator_id", value: creatorId)
                .order("id")
                .range(from: range.lowerBound, to: range.upperBound)
                .execute().value
        }
        return rows.map { .init(id: $0.id, fitCheckId: $0.fitCheckId, position: $0.position, imageUrl: $0.imageUrl) }
    }
}
