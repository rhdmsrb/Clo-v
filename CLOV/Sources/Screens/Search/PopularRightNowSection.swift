import SwiftUI

/// "Popular right now": a short popular grid under empty search results, so the
/// page is never blank. Loads one page of popular_fit_checks on appear.
struct PopularRightNowSection: View {
    let onOpen: (FeedItemDTO) -> Void

    @State private var items: [FeedItemDTO] = []
    @State private var hasFailed = false

    private static let tileCount = 12
    private static let windowDays = 30
    private static let pagePadding: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if !items.isEmpty {
                Text("Popular right now")
                    .font(Theme.bodyEmphasis)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, Self.pagePadding)
                ExploreMosaicGrid(items: items, isComplete: true, onOpen: onOpen, onTileAppear: { _ in })
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search.popularNow")
        .task { await load() }
    }

    @MainActor
    private func load() async {
        guard items.isEmpty, !hasFailed else { return }
        do {
            items = try await API.fetchPopularFeed(offset: 0, limit: Self.tileCount, windowDays: Self.windowDays).items
        } catch is CancellationError {
            return
        } catch {
            // Decorative: the empty state above already explains the search; just log.
            Log.app.error("Popular right now failed: \(error.localizedDescription)")
            hasFailed = true
        }
    }
}
