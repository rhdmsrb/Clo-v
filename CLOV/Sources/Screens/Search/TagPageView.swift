import SwiftUI

/// One tag or occasion: its name and look count, a Popular / Newest toggle (the
/// only sort control in Search), then the photo grid. Tiles open the vote screen.
struct TagPageView: View {
    let tag: TagCount
    let voterId: UUID
    let friendIDs: Set<UUID>
    let isFollowing: (UUID) -> Bool
    let onToggleFollow: (Bool, UUID) -> Void

    @State private var sort: LookSort = .popular
    @State private var items: [FeedItemDTO] = []
    @State private var pager = ExplorePager(startingAt: .recent)
    @State private var isLoading = true
    @State private var hasLoaded = false
    @State private var error: String?
    @State private var loadMoreError: String?
    @State private var isLoadingMore = false
    @State private var generation = 0
    @State private var openedRoute: FitCheckRoute?

    private static let pagePadding: CGFloat = 16
    private static let prefetchTileCount = 6

    private var name: String { SearchVocabulary.displayName(for: tag.tag) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                header.padding(.horizontal, Self.pagePadding)
                AsyncStateView(isLoading: isLoading, error: error, isEmpty: items.isEmpty && pager.isExhausted,
                               emptyText: "No looks tagged \(name) right now.", topPadding: 28,
                               hasLoaded: hasLoaded, retry: { await load() }, skeleton: .mosaic) {
                    ExploreMosaicGrid(items: items, isComplete: pager.isExhausted,
                                      onOpen: { openedRoute = FitCheckRoute(id: $0.id) }, onTileAppear: prefetchIfNeeded)
                }
                loadMoreFooter.padding(.horizontal, Self.pagePadding)
            }
            .padding(.vertical, Spacing.s)
        }
        .refreshable { await load() }
        .background(Theme.card)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: sort) { await load() }
        .navigationDestination(item: $openedRoute) { route in
            if let item = items.first(where: { $0.id == route.id }) {
                FitCheckReelView(item: item, voterId: voterId, isFollowing: isFollowing(item.creatorId),
                                 onToggleFollow: { onToggleFollow($0, item.creatorId) })
            } else {
                FitCheckDetailView(fitCheckId: route.id)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.m) {
                Image(systemName: "number")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 64, height: 64)
                    .overlay(Circle().stroke(Theme.controlBorder, lineWidth: 1))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(Theme.editorialFont(size: 28, relativeTo: .title2))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("tagPage.title")
                    if tag.lookCount > 0 {
                        Text(tag.lookCount == 1 ? "1 look" : "\(tag.lookCount) looks")
                            .font(Theme.font(.subheadline))
                            .foregroundStyle(Theme.mutedForeground)
                            .accessibilityIdentifier("tagPage.count")
                    }
                }
            }
            Picker("Sort", selection: $sort) {
                ForEach(LookSort.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("tagPage.sort")
        }
    }

    @ViewBuilder
    private var loadMoreFooter: some View {
        if hasLoaded, let loadMoreError {
            HStack(spacing: 10) {
                Text(loadMoreError).font(Theme.body).foregroundStyle(Theme.mutedForeground)
                Spacer(minLength: 0)
                Button("Retry") { Task { await loadMore() } }
                    .font(Theme.body.weight(.semibold))
                    .frame(minHeight: Theme.minTapSize)
            }
        } else if hasLoaded, !pager.isExhausted {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .accessibilityLabel("Loading more looks")
                .task(id: pager) { await loadMore() }
        }
    }

    private func prefetchIfNeeded(after item: FeedItemDTO) {
        guard !pager.isExhausted, !isLoadingMore, loadMoreError == nil,
              items.suffix(Self.prefetchTileCount).contains(where: { $0.id == item.id }) else { return }
        Task { await loadMore() }
    }

    private func fetch(_ pager: ExplorePager) async throws -> API.FeedPageResult {
        try await API.searchLooks(query: nil, tag: tag.tag, sort: sort, offset: pager.offset,
                                  limit: ExplorePager.pageSize, friendIDs: friendIDs)
    }

    private func apply(_ page: API.FeedPageResult, from current: ExplorePager, replacing: Bool) {
        (items, pager) = current.merging(page, into: replacing ? [] : items)
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        loadMoreError = nil
        generation += 1
        let token = generation
        defer { if token == generation { isLoading = false } }
        let start = ExplorePager(startingAt: .recent)
        do {
            let page = try await fetch(start)
            guard token == generation, !Task.isCancelled else { return }
            apply(page, from: start, replacing: true)
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard token == generation, !Task.isCancelled else { return }
            Log.app.error("Tag page load failed: \(error.localizedDescription)")
            self.error = "Couldn’t load looks. Please try again."
        }
    }

    @MainActor
    private func loadMore() async {
        guard hasLoaded, !pager.isExhausted, !isLoadingMore else { return }
        isLoadingMore = true
        loadMoreError = nil
        let token = generation
        let current = pager
        defer { isLoadingMore = false }
        do {
            let page = try await fetch(current)
            guard token == generation, current == pager else { return }
            apply(page, from: current, replacing: false)
        } catch is CancellationError {
            return
        } catch {
            guard token == generation else { return }
            Log.app.error("Tag page load more failed: \(error.localizedDescription)")
            loadMoreError = "Couldn’t load more looks."
        }
    }
}
