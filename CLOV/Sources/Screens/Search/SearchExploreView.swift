import SwiftUI

/// Explore: a search bar over an edge-to-edge photo mosaic. With no search the grid
/// shows popular posts, then the newest; a search shows the newest matches.
/// Tapping the bar enters search mode (Cancel leaves it): with nothing typed it
/// shows recent searches and trending tags. Tapping a tile opens the vote screen.
struct SearchExploreView: View {
    @EnvironmentObject private var appState: AppState
    @State private var query = ""
    @State private var results: [FeedItemDTO] = []
    @State private var pager = ExplorePager()
    @State private var isLoadingMore = false
    @State private var loadMoreError: String?
    /// Bumped on every fresh load so stale page responses are discarded.
    @State private var generation = 0
    @State private var isLoading = true
    @State private var hasLoaded = false
    @State private var error: String?
    @State private var followingIDs: Set<UUID> = []
    @State private var friendIDs: Set<UUID> = []
    /// Friend/following IDs are fetched once per view lifetime (and on pull-to-refresh).
    @State private var hasLoadedRelationships = false
    @State private var relationshipsNotice: String?
    @State private var openedRoute: FitCheckRoute?
    @State private var recents = RecentSearches()
    /// Entered by focusing the field, left only with Cancel, so dismissing the
    /// keyboard doesn't throw away the recent/trending panel.
    @State private var isSearchMode = false
    @State private var trending: [TagCount] = []
    @State private var hasLoadedTrending = false
    @State private var openedPerson: RecentPerson?
    @State private var resultsTab: SearchResultsTab = .top
    @State private var openedTag: TagCount?
    /// Looks opened from outside `results` (Popular right now), so the reel can show them.
    @State private var openedItems: [UUID: FeedItemDTO] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isSearchFocused: Bool
    @Environment(\.isTabActive) private var isTabActive

    private static let pagePadding: CGFloat = 16
    private static let recentStore = RecentSearchStore()
    /// Shown until the user has searches of their own.
    private static let suggestions = ["Wedding guest", "Interview", "Date night", "Brunch", "Travel fit", "Streetwear"]
    private static let prefetchTileCount = 6
    private static let searchDebounce: Duration = .milliseconds(300)
    /// `popular_fit_checks` accepts 1 to 30 days; Explore looks back the furthest.
    private static let popularWindowDays = 30
    /// Grid opacity while a new search is fetching over the old results.
    private static let refetchingOpacity: Double = 0.55
    /// Opacity-only fades: kept under Reduce Motion, which removes movement, not fades.
    private static let fade: Animation = .easeOut(duration: 0.18)
    private static let focusRingWidth: CGFloat = 2
    private var isRefetching: Bool { isLoading && hasLoaded }
    private var searchTerm: String { SearchTerm.sanitized(query) }
    private var canLoadMore: Bool { !pager.isExhausted }
    private var isEmptyResult: Bool { results.isEmpty && !canLoadMore }

    var body: some View {
        VStack(spacing: 0) {
            // Pinned above the grid so the field keeps focus while results reload.
            HStack(spacing: Spacing.s) {
                searchField
                if isSearchMode { cancelButton }
            }
            .padding(.horizontal, Self.pagePadding)
            .padding(.vertical, Spacing.s)
            if isShowingFocusedPanel {
                ScrollView { focusedPanel }
                    .scrollDismissesKeyboard(.interactively)
            } else {
                ScrollView { scrollContent }
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable { await load(refreshRelationships: true) }
            }
        }
        .clearsTabBar()
        .background(Theme.card)
        .statusBarBackdrop(Theme.card)
        .navigationBarHidden(true)
        .onChange(of: isTabActive) { _, active in
            if !active { isSearchFocused = false }
        }
        .onChange(of: isSearchFocused) { _, focused in
            guard focused, !isSearchMode else { return }
            withAnimation(reduceMotion ? nil : .snappy) { isSearchMode = true }
        }
        .task(id: isSearchMode) {
            if isSearchMode { await loadTrendingIfNeeded() }
        }
        .task(id: searchTerm) {
            if hasLoaded {
                try? await Task.sleep(for: Self.searchDebounce)
                guard !Task.isCancelled else { return }
            }
            await load()
        }
        .task { recents = Self.recentStore.load(for: appState.userId) }
        .navigationDestination(for: FitCheckRoute.self) { route in routeDestination(route) }
        .navigationDestination(item: $openedRoute) { route in routeDestination(route) }
        .navigationDestination(item: $openedPerson) { person in FriendProfileView(person: person.asAuthor) }
        .navigationDestination(item: $openedTag) { tag in
            TagPageView(tag: tag, voterId: appState.userId, friendIDs: friendIDs,
                        isFollowing: { followingIDs.contains($0) },
                        onToggleFollow: { setFollowing($0, creatorId: $1) })
        }
    }

    @ViewBuilder
    private var scrollContent: some View {
        if searchTerm.isEmpty {
            looksContent
        } else {
            SearchResultsView(term: searchTerm, userId: appState.userId, tab: $resultsTab,
                              onSelectPerson: { openPerson(RecentPerson($0)) },
                              onSelectTag: openTag,
                              onOpenLook: openLook) {
                looksContent
            }
            .padding(.bottom, Self.pagePadding)
        }
    }

    /// The photo grid: Explore with no search, or the looks matching it.
    private var looksContent: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            AsyncStateView(isLoading: isLoading, error: error,
                           isEmpty: isEmptyResult && searchTerm.isEmpty,
                           emptyText: "No looks to explore yet. Check back soon.",
                           topPadding: 28, hasLoaded: hasLoaded, retry: { await load() },
                           skeleton: .mosaic) {
                if let relationshipsNotice {
                    relationshipsBanner(relationshipsNotice).padding(.horizontal, Self.pagePadding)
                }
                if isEmptyResult {
                    SearchNoResultsView(term: searchTerm, ideas: Self.suggestions, onSearch: applySearch)
                        .padding(.horizontal, Self.pagePadding)
                    PopularRightNowSection(onOpen: openLook)
                }
                ExploreMosaicGrid(items: results, isComplete: !canLoadMore,
                                  onOpen: openLook,
                                  onTileAppear: prefetchIfNeeded)
                    .opacity(isRefetching ? Self.refetchingOpacity : 1)
                    .animation(Self.fade, value: isRefetching)
            }
            loadMoreFooter.padding(.horizontal, Self.pagePadding)
        }
        .padding(.bottom, searchTerm.isEmpty ? Self.pagePadding : 0)
    }

    private func openLook(_ item: FeedItemDTO) {
        if !searchTerm.isEmpty { record(query) }
        openedItems[item.id] = item
        openedRoute = FitCheckRoute(id: item.id, photoIndex: nil)
    }

    /// Opens the tag page and remembers the tag as a recent search.
    private func openTag(_ tag: TagCount) {
        record(SearchVocabulary.displayName(for: tag.tag))
        isSearchFocused = false
        openedTag = tag
    }

    @ViewBuilder
    private func routeDestination(_ route: FitCheckRoute) -> some View {
        if let item = results.first(where: { $0.id == route.id }) ?? openedItems[route.id] {
            FitCheckReelView(
                item: item,
                voterId: appState.userId,
                isFollowing: followingIDs.contains(item.creatorId),
                initialPhotoIndex: route.photoIndex,
                onToggleFollow: { setFollowing($0, creatorId: item.creatorId) }
            )
        } else {
            FitCheckDetailView(fitCheckId: route.id)
        }
    }

    /// Optimistic; reverted if the server rejects it.
    private func setFollowing(_ follow: Bool, creatorId: UUID) {
        followingIDs = follow ? followingIDs.union([creatorId]) : followingIDs.subtracting([creatorId])
        Task {
            do {
                try await API.setFollowing(follow, followerId: appState.userId, followingId: creatorId)
            } catch {
                Log.app.error("Explore follow toggle failed: \(error.localizedDescription)")
                followingIDs = follow ? followingIDs.subtracting([creatorId]) : followingIDs.union([creatorId])
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.mutedForeground)
                .accessibilityHidden(true)
            TextField("Search", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isSearchFocused)
                .onSubmit { record(query) }
                .accessibilityLabel("Search fit-checks")
                .accessibilityIdentifier("search.query")
            if !query.isEmpty {
                Button { query = ""; isSearchFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.mutedForeground)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Clear search")
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .font(Theme.body)
        .padding(.horizontal, 15).frame(minHeight: Theme.minTapSize + 4)
        .background(Theme.muted, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(isSearchFocused ? Theme.accentDeep : .clear, lineWidth: Self.focusRingWidth)
        }
        .motionSafeAnimation(Theme.quick, value: query.isEmpty)
        .animation(Self.fade, value: isSearchFocused)
    }

    private var isShowingFocusedPanel: Bool { isSearchMode && searchTerm.isEmpty }

    private var cancelButton: some View {
        Button("Cancel", action: cancelSearch)
            .font(Theme.body)
            .foregroundStyle(Theme.ink)
            .frame(minHeight: Theme.minTapSize)
            .fixedSize()
            .transition(.move(edge: .trailing).combined(with: .opacity))
            .accessibilityIdentifier("search.cancel")
    }

    // MARK: - Recent searches and trending

    private var focusedPanel: some View {
        SearchFocusedPanel(
            recents: recents,
            trending: trending,
            onSelectTerm: applySearch,
            onSelectPerson: openPerson,
            onSelectTag: openTag,
            onRemove: { update(recents.removing($0)) },
            onClearAll: { update(recents.cleared()) }
        )
        .padding(.horizontal, Self.pagePadding)
        .padding(.bottom, Self.pagePadding)
    }

    private func cancelSearch() {
        query = ""
        isSearchFocused = false
        withAnimation(reduceMotion ? nil : .snappy) { isSearchMode = false }
    }

    private func openPerson(_ person: RecentPerson) {
        update(recents.adding(person: person))
        isSearchFocused = false
        openedPerson = person
    }

    /// Trending tags once per screen; the known vocabulary stands in if the call fails.
    @MainActor
    private func loadTrendingIfNeeded() async {
        guard !hasLoadedTrending else { return }
        do {
            let tags = try await API.fetchTrendingTags()
            trending = tags.isEmpty ? SearchVocabulary.fallbackTrending : tags
            hasLoadedTrending = true
        } catch is CancellationError {
            return
        } catch {
            Log.app.error("Trending tags failed: \(error.localizedDescription)")
            trending = SearchVocabulary.fallbackTrending
            hasLoadedTrending = true
        }
    }

    private func applySearch(_ term: String) {
        query = term
        isSearchFocused = false
        record(term)
    }

    private func record(_ term: String) {
        update(recents.adding(term))
    }

    private func update(_ updated: RecentSearches) {
        recents = updated
        Self.recentStore.save(updated, for: appState.userId)
    }

    private func relationshipsBanner(_ text: String) -> some View {
        HStack(spacing: 10) {
            Text(text).font(Theme.body).foregroundStyle(Theme.mutedForeground)
            Spacer(minLength: 0)
            Button("Retry") { Task { await load(refreshRelationships: true) } }
                .font(Theme.body.weight(.semibold))
                .frame(minHeight: Theme.minTapSize)
        }
        .accessibilityIdentifier("explore.relationships-notice")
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
        } else if hasLoaded, canLoadMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .accessibilityLabel("Loading more looks")
                .task(id: pager) { await loadMore() }
        }
    }

    private func prefetchIfNeeded(after item: FeedItemDTO) {
        guard canLoadMore, !isLoadingMore, loadMoreError == nil,
              results.suffix(Self.prefetchTileCount).contains(where: { $0.id == item.id }) else { return }
        Task { await loadMore() }
    }

    /// Fetches friend/following IDs once; on failure keeps the previous IDs,
    /// logs, and shows an inline notice so the user knows results may be public-only.
    @MainActor
    private func ensureRelationships(force: Bool) async {
        guard force || !hasLoadedRelationships else { return }
        do {
            friendIDs = try await API.fetchFriendIDs(userId: appState.userId)
            followingIDs = try await API.fetchFollowingIDs(userId: appState.userId)
            hasLoadedRelationships = true
            relationshipsNotice = nil
        } catch is CancellationError {
            return
        } catch {
            Log.app.error("Explore relationship lookup failed: \(error.localizedDescription)")
            relationshipsNotice = "Couldn’t load your friends’ looks. Showing what we have."
        }
    }

    /// One page from the pager's current source.
    private func fetchPage(_ pager: ExplorePager, term: String) async throws -> API.FeedPageResult {
        switch pager.source {
        case .popular:
            return try await API.fetchPopularFeed(offset: pager.offset, limit: ExplorePager.pageSize,
                                                  windowDays: Self.popularWindowDays)
        case .recent where term.isEmpty:
            return try await API.fetchFeedPage(offset: pager.offset, limit: ExplorePager.pageSize, search: "",
                                               occasion: nil, followingIDs: nil, friendIDs: friendIDs)
        case .recent:
            // A search reads one ranked source, most popular matches first.
            return try await API.searchLooks(query: term, tag: nil, sort: .popular, offset: pager.offset,
                                             limit: ExplorePager.pageSize, friendIDs: friendIDs)
        }
    }

    /// Applies a page: appends posts not shown yet and moves the pager on.
    private func apply(_ page: API.FeedPageResult, from current: ExplorePager, replacing: Bool) {
        (results, pager) = current.merging(page, into: replacing ? [] : results)
    }

    @MainActor
    private func load(refreshRelationships: Bool = false) async {
        isLoading = true
        error = nil
        loadMoreError = nil
        generation += 1
        let token = generation
        defer { if token == generation { isLoading = false } }
        await ensureRelationships(force: refreshRelationships)
        guard !Task.isCancelled else { return }
        let term = searchTerm
        let start = ExplorePager(startingAt: term.isEmpty ? .popular : .recent)
        do {
            let page = try await fetchPage(start, term: term)
            guard token == generation, !Task.isCancelled else { return }
            apply(page, from: start, replacing: true)
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard token == generation, !Task.isCancelled else { return }
            Log.app.error("Explore load failed: \(error.localizedDescription)")
            self.error = "Couldn’t load looks. Please try again."
        }
    }

    @MainActor
    private func loadMore() async {
        guard hasLoaded, canLoadMore, !isLoadingMore else { return }
        isLoadingMore = true
        loadMoreError = nil
        let token = generation
        let current = pager
        defer { isLoadingMore = false }
        do {
            let page = try await fetchPage(current, term: searchTerm)
            guard token == generation, current == pager else { return }
            apply(page, from: current, replacing: false)
        } catch is CancellationError {
            return
        } catch {
            guard token == generation else { return }
            Log.app.error("Explore load more failed: \(error.localizedDescription)")
            loadMoreError = "Couldn’t load more looks."
        }
    }
}
