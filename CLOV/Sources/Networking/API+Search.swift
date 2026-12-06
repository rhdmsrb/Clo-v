import Foundation
import Supabase

extension API {
    private struct TrendingParams: Encodable {
        let pWindowDays: Int
        let pLimit: Int
    }

    /// Most-used tags and occasions on recent posts the viewer can see, busiest
    /// first. Requires migration 20261206000100.
    static func fetchTrendingTags(windowDays: Int = 14, limit: Int = 12) async throws -> [TagCount] {
#if DEBUG
        if SampleData.isActive { return SampleData.trendingTags }
#endif
        return try await client
            .rpc("trending_tags", params: TrendingParams(pWindowDays: windowDays, pLimit: limit))
            .execute().value
    }
}
