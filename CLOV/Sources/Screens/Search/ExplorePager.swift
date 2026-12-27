import Foundation

/// Paging state for the Explore grid. The default grid reads popular posts first
/// (`popular_fit_checks`) and continues with the newest posts once those run out;
/// a search reads newest matches only. Posts already shown are never repeated.
struct ExplorePager: Equatable {
    enum Source: Equatable {
        case popular
        case recent
    }

    static let pageSize = 30
    /// `popular_fit_checks` clamps its offset to 1000, so paging past it would repeat posts.
    static let popularOffsetLimit = 1000

    private(set) var source: Source
    private(set) var offset = 0
    private(set) var isExhausted = false
    private(set) var seenIDs: Set<UUID> = []

    init(startingAt source: Source = .popular) {
        self.source = source
    }

    /// The pager after a page with `fetchedCount` rows came back (before client-side
    /// filtering, so a short page really means the source ran dry), and the ids from
    /// `ids` that haven't been shown yet, in order.
    func receiving(fetchedCount: Int, ids: [UUID]) -> (pager: ExplorePager, newIDs: [UUID]) {
        var next = self
        var seen = seenIDs
        let fresh = ids.filter { seen.insert($0).inserted }
        next.seenIDs = seen
        let isShortPage = fetchedCount < Self.pageSize
        switch source {
        case .popular:
            let nextOffset = offset + fetchedCount
            if isShortPage || nextOffset >= Self.popularOffsetLimit {
                next.source = .recent
                next.offset = 0
            } else {
                next.offset = nextOffset
            }
        case .recent:
            next.offset = offset + fetchedCount
            next.isExhausted = isShortPage
        }
        return (next, fresh)
    }

    /// `existing` followed by the page's posts not shown yet, and the pager moved on.
    func merging(_ page: API.FeedPageResult, into existing: [FeedItemDTO]) -> ([FeedItemDTO], ExplorePager) {
        let (next, freshIDs) = receiving(fetchedCount: page.fetchedCount, ids: page.items.map(\.id))
        let fresh = Set(freshIDs)
        return (existing + page.items.filter { fresh.contains($0.id) }, next)
    }
}
