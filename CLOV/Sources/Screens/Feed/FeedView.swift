import SwiftUI

struct FeedView: View {
    @EnvironmentObject private var appState: AppState

    @State private var items: [FeedItemDTO] = []
    @State private var visibleItems: [FeedItemDTO] = []
    @State private var commentRevision: Int?
    @State private var commentItem: FeedItemDTO?
    @State private var notice: String?
    @State private var isLoading = true
    @State private var hasLoaded = false
    @State private var error: String?
    @State private var likedIDs: Set<UUID> = []
    @State private var bookmarkedIDs: Set<UUID> = []
    /// Posts saved or unsaved in this session; a slower lookup must not override them.
    @State private var bookmarkEditedIDs: Set<UUID> = []
    /// Vote summaries worked out per page, so cards do not each send requests. Absent = `.perCard`.
    @State private var voteSummaries: [UUID: FeedVoteSummaryState] = [:]
    @State private var openedRoute: FitCheckRoute?
    @State private var followingIDs: Set<UUID> = []
    @State private var friendIDs: Set<UUID> = []
    @State private var graphRevision: Int?
    @State private var loggedImpressions: Set<UUID> = []
    @State private var pendingImpressions: [UUID] = []
    private static let impressionBatchSize = 10
    @State private var signalScores: [UUID: Int] = [:]
    @State private var nextCursor: API.HomeFeedCursor?
    @State private var nextOffset = 0
    @State private var canLoadMore = true
    @State private var showFriends = false
    @State private var isLoadingMore = false
    @State private var loadMoreFailed = false
    @State private var pendingFollowIDs: Set<UUID> = []
    @State private var pendingLikeIDs: Set<UUID> = []
    @State private var loadID = UUID()
    @State private var firstPhotoDisplayed = false
    @AppStorage(FeedLayoutMode.layoutStorageKey) private var layout: FeedLayoutMode =
        FeedLayoutMode.launchOverride() ?? .deck
    @State private var audience: FeedAudience = .forYou
    @State private var deckPosition = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabBarClearance) private var tabBarClearance

    private static let pagePadding = Spacing.l
    private static let pageSize = 24
    private static let cardSpacing: CGFloat = 16
    /// Posts have no card surface any more, so they need more air between them.
    private static let postSpacing = Spacing.xl
    private static let noticeDuration: Duration = .seconds(3)
    /// Height of the soft fade under the status bar cover, so photos slide under it without a hard edge.
    private static let statusBarFade: CGFloat = 16

    private var emptyFeedText: String {
        "Your feed is waiting for its first look. Post a Fit-Check to get started."
    }

    var body: some View {
        Group {
            if layout == .deck { deckFeed } else { editorialFeed }
        }
        .navigationBarHidden(true)
        .onAppear { if let forced = FeedLayoutMode.launchOverride(), forced != layout { layout = forced } }
        .navigationDestination(for: FitCheckRoute.self) { route in routeDestination(route) }
        .navigationDestination(item: $openedRoute) { route in routeDestination(route) }
        .navigationDestination(isPresented: $showFriends) { FriendsView() }
        .revisionTask(appState.homeFeedRevision) {
            if commentRevision != appState.homeFeedRevision {
                await load(refreshGraph: graphRevision != appState.homeFeedRevision)
            }
        }
        .sheet(item: $commentItem) { item in
            CommentThreadSheet(fitCheckId: item.id,
                               photoURLs: PostCardContent.photoURLs(item.fitCheckPhotos).map(\.absoluteString),
                               voterId: appState.userId, canComment: !isExpired(item.expiresAt)) { comments in
                commentRevision = appState.homeFeedRevision
                guard let comments else { return }
                let refs = comments.map { CommentRef(id: $0.id) }
                updateItem(item.id) { row in
                    var updated = row
                    updated.fitCheckComments = refs
                    // The fetch is capped, so at the cap trust the previous total plus this comment.
                    updated.visibleCommentCount = refs.count < API.maxCommentsLoaded
                        ? refs.count : max(refs.count, row.commentCount + 1)
                    return updated
                }
            }
        }
        .overlay(alignment: .bottom) { noticeToast }
        .task(id: notice) {
            guard notice != nil else { return }
            try? await Task.sleep(for: Self.noticeDuration)
            if !Task.isCancelled { notice = nil }
        }
        .onChange(of: appState.profile?.stylePreferences) { _, _ in refreshVisibleItems() }
    }

    /// The photo-fan vote screen when the post is in the loaded feed (the usual
    /// case for a photo tap); the detail screen for links from elsewhere.
    @ViewBuilder
    private func routeDestination(_ route: FitCheckRoute) -> some View {
        if let item = items.first(where: { $0.id == route.id }) {
            VoteFanScreen(
                item: item,
                voterId: appState.userId,
                isFollowing: followingIDs.contains(item.creatorId),
                initialPhotoIndex: route.photoIndex,
                initialIsLiked: likedIDs.contains(item.id),
                onToggleFollow: { toggleFollow(item.creatorId, follow: $0) },
                onEvent: { logEvent(item, event: $0) },
                onImpression: { logImpression(for: item) },
                onVoteChange: { photoId, total in applyVote(photoId: photoId, total: total, itemID: item.id) },
                onLikeChange: { likeChangedElsewhere($0, itemID: item.id) },
                onBookmarkChange: { saved in
                    bookmarkEditedIDs.insert(item.id)
                    if saved { bookmarkedIDs.insert(item.id) } else { bookmarkedIDs.remove(item.id) }
                }
            )
        } else {
            FitCheckDetailView(fitCheckId: route.id)
        }
    }

    // MARK: - Swipe deck

    private var deckItems: [FeedItemDTO] { audience.filter(visibleItems, followingIDs: followingIDs) }

    private var deckFeed: some View {
        VStack(spacing: Spacing.sm) {
            SwipeDeckHeader(audience: $audience, layout: $layout)
                .padding(.horizontal, Self.pagePadding)
            AsyncStateView(isLoading: isLoading, error: error, isEmpty: deckItems.isEmpty && !canLoadMore,
                           emptyText: audience == .following
                               ? "No Fit-Checks from people you follow yet."
                               : emptyFeedText,
                           topPadding: 40, hasLoaded: hasLoaded,
                           retry: { await load(refreshGraph: true) }, emptyIllustration: .photoStack,
                           emptyTitle: "No Fit-Checks yet",
                           emptyActionTitle: "Find friends", emptyAction: { showFriends = true },
                           skeleton: .cards) {
                SwipeDeckView(
                    items: deckItems, position: $deckPosition, viewerId: appState.userId,
                    likedIDs: likedIDs, savedIDs: bookmarkedIDs, followingIDs: followingIDs,
                    isLoadingMore: isLoadingMore || (canLoadMore && !loadMoreFailed && deckPosition >= deckItems.count),
                    onToggleFollow: { toggleFollow($0, follow: $1) },
                    onLike: { try await setLiked($1, item: $0) },
                    onSave: { try await setBookmarked($1, item: $0) },
                    onComment: { commentItem = $0 },
                    onOpen: { item, look in openedRoute = FitCheckRoute(id: item.id, photoIndex: look) },
                    onVoteChange: { item, photoId, total in applyVote(photoId: photoId, total: total, itemID: item.id) },
                    onNearEnd: { Task { await loadMoreIfNeeded() } },
                    onShown: { logImpression(for: $0) },
                    onShowList: { layout = .list }
                )
                .padding(.horizontal, Self.pagePadding)
                .padding(.top, Spacing.xs)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.top, Spacing.s)
        .padding(.bottom, tabBarClearance + Spacing.s)
        .background(Theme.background.ignoresSafeArea())
        .statusBarBackdrop()
        .onChange(of: audience) { _, _ in deckPosition = 0 }
        .onDisappear { flushImpressions() }
    }

    // MARK: - Editorial feed

    private var editorialFeed: some View {
        ScrollView {
            // Posts run edge to edge, so the page padding is applied per
            // section instead of on the whole column.
            VStack(alignment: .leading, spacing: Self.cardSpacing) {
                HStack(alignment: .top) {
                    HomeHeader(nickname: appState.profile?.nickname)
                    Spacer(minLength: 0)
                    FeedLayoutToggle(layout: $layout)
                }
                .padding(.horizontal, Self.pagePadding)
                feedList
                olderFitChecksButton.padding(.horizontal, Self.pagePadding)
            }
            .padding(.top, Spacing.s)
            .padding(.bottom, Self.cardSpacing)
        }
        .safeAreaPadding(.bottom, tabBarClearance)
        // A plain canvas: the photos carry the colour, so nothing competes with them.
        .background(Theme.background.ignoresSafeArea())
        .statusBarBackdrop(edgeFade: Self.statusBarFade)
        .refreshable {
            await load(refreshGraph: true)
        }
        .onDisappear { flushImpressions() }
    }

    @ViewBuilder
    private var noticeToast: some View {
        if let notice {
            Text(notice)
                .font(Theme.bodyEmphasis)
                .foregroundStyle(Theme.inverseText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .padding(.bottom, tabBarClearance + 12)
                .transition(.opacity)
                .accessibilityIdentifier("feed-notice")
                .onAppear { AccessibilityNotification.Announcement(notice).post() }
        }
    }

    private var feedList: some View {
        AsyncStateView(isLoading: isLoading, error: error, isEmpty: visibleItems.isEmpty,
                       emptyText: emptyFeedText,
                       topPadding: 40, hasLoaded: hasLoaded,
                       retry: { await load(refreshGraph: true) }, emptyIllustration: .photoStack,
                       emptyTitle: "No Fit-Checks yet",
                       emptyActionTitle: "Find friends", emptyAction: { showFriends = true },
                       skeleton: .cards) {
            LazyVStack(spacing: Self.postSpacing) {
                ForEach(visibleItems) { item in
                    HomeFitCard(
                        item: item,
                        viewerId: appState.userId,
                        isLiked: likedIDs.contains(item.id),
                        isBookmarked: bookmarkedIDs.contains(item.id),
                        voteSummary: voteSummaries[item.id] ?? .perCard,
                        isFollowing: followingIDs.contains(item.creatorId),
                        showsFollow: item.creatorId != appState.userId,
                        onToggleFollow: { follow in toggleFollow(item.creatorId, follow: follow) },
                        onLike: { like in try await setLiked(like, item: item) },
                        onBookmark: { save in try await setBookmarked(save, item: item) },
                        onComment: { commentItem = item },
                        onOpen: { openedRoute = FitCheckRoute(id: item.id, photoIndex: $0) },
                        onVoteChange: { photoId, total in applyVote(photoId: photoId, total: total, itemID: item.id) },
                        onPhotoDisplay: {
                            guard !firstPhotoDisplayed, item.id == visibleItems.first?.id else { return }
                            firstPhotoDisplayed = true
                            Log.performance.emitEvent("First home photo displayed")
                        }
                    )
                    // Photos run edge to edge; the card pads its own text rows. No scroll
                    // transition: a post entering the screen dimmed and shrunk read as disabled.
                    .onAppear { logImpression(for: item) }
                }
                if FeedInvite.shouldShow(postCount: visibleItems.count, hasLoaded: hasLoaded) {
                    FeedInviteCard { showFriends = true }
                        .padding(.horizontal, Self.pagePadding)
                }
                loadMoreFooter
            }
        }
    }

    /// Tail of the list: a spinner while paging, a retry row after a failed
    /// page, otherwise an invisible sentinel that requests the next page when
    /// it scrolls into view.
    @ViewBuilder
    private var loadMoreFooter: some View {
        if isLoadingMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        } else if loadMoreFailed {
            HStack {
                Text("Couldn’t load more.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.mutedForeground)
                Button("Retry") { Task { await loadMoreIfNeeded() } }
                    .font(Theme.bodyEmphasis)
                    .foregroundStyle(Theme.accentDeep)
                    .frame(minHeight: FeedLayout.minHitSize)
            }
            .frame(maxWidth: .infinity)
        } else if canLoadMore {
            Color.clear
                .frame(height: 1)
                .onAppear { Task { await loadMoreIfNeeded() } }
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var olderFitChecksButton: some View {
        if hasLoaded && visibleItems.isEmpty && canLoadMore {
            Button("Search older Fit-Checks") { Task { await loadMoreIfNeeded() } }
                .buttonStyle(OutlineButtonStyle())
        }
    }

    // MARK: - Derived state

    @State private var answered: Set<UUID> = []

    private func rankedItems(_ items: [FeedItemDTO]) -> [FeedItemDTO] {
        let ranked = FeedRanking.visibleItems(
            items: items,
            searchText: "",
            occasion: nil,
            mode: .forYou,
            sort: .forYou,
            stylePreferences: appState.profile?.stylePreferences ?? [],
            signalScores: signalScores
        )
        func varied(_ posts: [FeedItemDTO]) -> [FeedItemDTO] {
            var remaining = posts
            var result: [FeedItemDTO] = []
            while !remaining.isEmpty {
                let index = remaining.firstIndex { $0.creatorId != result.last?.creatorId } ?? 0
                result.append(remaining.remove(at: index))
            }
            return result
        }
        return varied(ranked.filter { !answered.contains($0.id) }) + varied(ranked.filter { answered.contains($0.id) })
    }

    private func refreshVisibleItems() {
        visibleItems = rankedItems(items)
    }

    private func setItems(_ newItems: [FeedItemDTO]) {
        items = preservingPendingLikeCounts(newItems)
        deckPosition = 0
        refreshVisibleItems()
    }

    /// A reload that lands while a like is in flight may predate the write; keep the local
    /// total for those posts (the liked flag is kept the same way in `updateEngagement`).
    private func preservingPendingLikeCounts(_ newItems: [FeedItemDTO]) -> [FeedItemDTO] {
        guard !pendingLikeIDs.isEmpty else { return newItems }
        let current = Dictionary(items.map { ($0.id, $0.likeCount) }, uniquingKeysWith: { first, _ in first })
        return newItems.map { item in
            guard pendingLikeIDs.contains(item.id), let local = current[item.id] else { return item }
            var kept = item
            kept.likeCount = local
            return kept
        }
    }

    // MARK: - Loading

    /// Scores are fetched alongside a reload and applied together with the new
    /// items, so visible cards are never re-ranked underneath the user.
    private func fetchSignalScores() async -> [UUID: Int] {
        do { return try await API.fetchFeedSignalScores(userId: appState.userId) } catch {
            Log.app.error("Load feed signal scores failed: \(error.localizedDescription)")
            return signalScores
        }
    }

    private func fetchSocialGraph() async throws -> (following: Set<UUID>, friends: Set<UUID>) {
        async let followingTask = API.fetchFollowingIDs(userId: appState.userId)
        async let friendsTask = API.fetchFriendIDs(userId: appState.userId)
        let following = try await followingTask
        let friends: Set<UUID>
        do { friends = try await friendsTask } catch {
            Log.app.error("Load friend IDs failed: \(error.localizedDescription)")
            friends = friendIDs // keep the last known list instead of hiding friends-only posts
        }
        return (following, friends)
    }

    /// Reloads the first page. The social graph and signal scores are only
    /// refreshed on initial load, pull-to-refresh, and content changes.
    private func load(refreshGraph: Bool) async {
        let interval = Log.performance.beginInterval("Home feed first page", id: Log.performance.makeSignpostID())
        defer { Log.performance.endInterval("Home feed first page", interval) }
        let requestID = UUID()
        loadID = requestID
        isLoading = true
        error = nil
        loadMoreFailed = false
        defer { if loadID == requestID { isLoading = false } }
        do {
            if let page = try await API.fetchHomeFeedPage(limit: Self.pageSize) {
                guard !Task.isCancelled, loadID == requestID else { return }
                answered = page.answeredPosts
                signalScores = page.scores
                updateEngagement(from: page)
                nextCursor = page.nextCursor
                canLoadMore = page.nextCursor != nil
                voteSummaries = [:]
                prepareVoteSummaries(for: page.items, requestID: requestID)
                setItems(page.items)
                hasLoaded = true
                Task { await loadBookmarkedState(for: page.items, requestID: requestID) }
                // A later fallback must refresh the legacy social graph.
                graphRevision = nil
                return
            }
            let needsGraph = refreshGraph || graphRevision == nil
            async let freshScores = needsGraph ? fetchSignalScores() : signalScores
            let graph = needsGraph ? try await fetchSocialGraph() : (following: followingIDs, friends: friendIDs)
            let page = try await API.fetchFeedPage(offset: 0, limit: Self.pageSize,
                                                   search: "", occasion: nil,
                                                   followingIDs: nil,
                                                   friendIDs: graph.friends)
            let votes = try? await API.answeredPosts(page.items, viewer: appState.userId)
            let scores = await freshScores
            guard !Task.isCancelled, loadID == requestID else { return }
            if let votes { answered = votes }
            signalScores = scores
            followingIDs = graph.following
            friendIDs = graph.friends
            voteSummaries = [:]
            nextCursor = nil
            nextOffset = page.fetchedCount
            canLoadMore = page.fetchedCount == Self.pageSize
            setItems(page.items)
            hasLoaded = true
            Task { await loadLikedState(for: page.items, requestID: requestID) }
            Task { await loadBookmarkedState(for: page.items, requestID: requestID) }
            if needsGraph { refreshSideData() }
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            Log.app.error("Feed load failed: \(String(describing: error))")
            if loadID == requestID { self.error = "Couldn’t load this content. Please try again." }
        }
    }

    private func refreshSideData() {
        graphRevision = appState.homeFeedRevision
    }

    private func loadMoreIfNeeded() async {
        guard !isLoading, !isLoadingMore, canLoadMore else { return }
        loadMoreFailed = false
        isLoadingMore = true
        defer { isLoadingMore = false }
        // A reload replaces `items`; a page fetched
        // for the old query must not be appended to the new list.
        let requestID = loadID
        do {
            if let cursor = nextCursor,
               let page = try await API.fetchHomeFeedPage(after: cursor, limit: Self.pageSize) {
                guard !Task.isCancelled, loadID == requestID else { return }
                let existing = Set(items.map(\.id))
                let fresh = page.items.filter { !existing.contains($0.id) }
                answered.formUnion(page.answeredPosts)
                signalScores.merge(page.scores) { _, newer in newer }
                updateEngagement(from: page)
                prepareVoteSummaries(for: fresh, requestID: requestID)
                items.append(contentsOf: fresh)
                visibleItems.append(contentsOf: rankedItems(fresh))
                Task { await loadBookmarkedState(for: fresh, requestID: requestID) }
                nextCursor = page.nextCursor
                canLoadMore = page.nextCursor != nil
                return
            }
            let page = try await API.fetchFeedPage(offset: nextOffset, limit: Self.pageSize,
                                                   search: "", occasion: nil,
                                                   followingIDs: nil,
                                                   friendIDs: friendIDs)
            guard loadID == requestID else { return }
            let existing = Set(items.map(\.id))
            let fresh = page.items.filter { !existing.contains($0.id) }
            let votes = try? await API.answeredPosts(fresh, viewer: appState.userId)
            guard loadID == requestID else { return }
            answered.formUnion(votes ?? [])
            items.append(contentsOf: fresh)
            visibleItems.append(contentsOf: rankedItems(fresh))
            Task { await loadLikedState(for: fresh, requestID: requestID) }
            Task { await loadBookmarkedState(for: fresh, requestID: requestID) }
            nextOffset += page.fetchedCount
            canLoadMore = page.fetchedCount == Self.pageSize
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            // Pagination is additive. Keep the loaded feed usable and offer an
            // explicit retry instead of re-requesting in a loop.
            if loadID == requestID { loadMoreFailed = true }
        }
    }

    // MARK: - Likes

    private func updateEngagement(from page: API.HomeFeedPage) {
        let authors = Set(page.items.map(\.creatorId)).subtracting(pendingFollowIDs)
        followingIDs.subtract(authors)
        followingIDs.formUnion(page.followedAuthors.intersection(authors))
        let posts = Set(page.items.map(\.id)).subtracting(pendingLikeIDs)
        likedIDs.subtract(posts)
        likedIDs.formUnion(page.likedPosts.intersection(posts))
    }

    /// Likes are best-effort: if the engagement tables are unavailable the feed
    /// still works and every post simply shows as not liked.
    private func loadLikedState(for loaded: [FeedItemDTO], requestID: UUID) async {
        let ids = loaded.map(\.id)
        guard !ids.isEmpty else { return }
        guard let liked = await Log.attempt("Load liked posts", {
            try await API.fetchLikedFitCheckIDs(among: ids, userId: appState.userId)
        }), !Task.isCancelled, loadID == requestID else { return }
        let posts = Set(ids).subtracting(pendingLikeIDs)
        likedIDs.subtract(posts)
        likedIDs.formUnion(liked.intersection(posts))
    }

    /// Optimistic: the liked set and the row's like total change before the request, and
    /// both roll back if it fails. Throws so `LikeButton` can roll back its own state too.
    private func setLiked(_ like: Bool, item: FeedItemDTO) async throws {
        // One write per post at a time: a double tap while the heart's request is in flight
        // must not start a second, possibly reordered, request.
        guard !pendingLikeIDs.contains(item.id) else { throw CancellationError() }
        let wasLiked = likedIDs.contains(item.id)
        guard like != wasLiked else { return }
        pendingLikeIDs.insert(item.id)
        defer { pendingLikeIDs.remove(item.id) }
        applyLike(like, wasLiked: wasLiked, itemID: item.id)
        do {
            if like {
                try await API.likeFitCheck(id: item.id, userId: appState.userId)
            } else {
                try await API.unlikeFitCheck(id: item.id, userId: appState.userId)
            }
        } catch {
            applyLike(wasLiked, wasLiked: like, itemID: item.id)
            if !(error is CancellationError) {
                Log.app.error("Like toggle failed: \(error.localizedDescription)")
                withAnimation(Theme.animation(Theme.quick, reduceMotion: reduceMotion)) {
                    notice = friendlyMessage(for: error, fallback: "Couldn’t update your like. Please try again.")
                }
            }
            throw error
        }
    }

    // MARK: - Vote summaries

    /// For rows from the home feed RPC (which embeds the viewer's own vote): unvoted live posts
    /// need no request, and the creator's and voted posts share one batch tally request.
    /// Anything the batch cannot answer falls back to the card's own summary request.
    private func prepareVoteSummaries(for page: [FeedItemDTO], requestID: UUID) {
        var batch: [UUID: UUID?] = [:]
        for item in page {
            switch FeedVoteSummaries.need(for: item, viewerId: appState.userId, ownVotesKnown: true) {
            case .known(let summary): voteSummaries[item.id] = .loaded(summary)
            case .tally(let myVote):
                voteSummaries[item.id] = .loading
                batch[item.id] = myVote
            case .perCard: voteSummaries[item.id] = .perCard
            }
        }
        guard !batch.isEmpty else { return }
        Task {
            let tallies: [UUID: [LivePhotoTally]]?
            do {
                tallies = try await API.fetchVoteTallies(fitCheckIds: Array(batch.keys))
            } catch {
                Log.app.error("Batch vote tallies failed: \(error.localizedDescription)")
                tallies = nil
            }
            // A newer load replaced the page and planned its own summaries.
            guard loadID == requestID else { return }
            for (id, myVote) in batch where voteSummaries[id] == .loading {
                voteSummaries[id] = tallies.map { .loaded(FeedVoteSummaries.summary(rows: $0[id], myVote: myVote)) }
                    ?? .perCard
            }
        }
    }

    // MARK: - Saves

    /// Saves are best-effort like likes: if the lookup fails every post shows as not saved.
    private func loadBookmarkedState(for loaded: [FeedItemDTO], requestID: UUID) async {
        let ids = loaded.map(\.id)
        guard !ids.isEmpty else { return }
        guard let saved = await Log.attempt("Load saved posts", {
            try await API.fetchBookmarkedFitCheckIDs(among: ids, userId: appState.userId)
        }), !Task.isCancelled, loadID == requestID else { return }
        let untouched = Set(ids).subtracting(bookmarkEditedIDs)
        bookmarkedIDs.subtract(untouched)
        bookmarkedIDs.formUnion(saved.intersection(untouched))
    }

    /// Throws so `BookmarkButton` can roll back its optimistic state.
    private func setBookmarked(_ save: Bool, item: FeedItemDTO) async throws {
        bookmarkEditedIDs.insert(item.id)
        do {
            if save {
                try await API.bookmarkFitCheck(id: item.id, userId: appState.userId)
                bookmarkedIDs.insert(item.id)
            } else {
                try await API.unbookmarkFitCheck(id: item.id, userId: appState.userId)
                bookmarkedIDs.remove(item.id)
            }
        } catch {
            if !(error is CancellationError) {
                Log.app.error("Save toggle failed: \(error.localizedDescription)")
                withAnimation(Theme.animation(Theme.quick, reduceMotion: reduceMotion)) {
                    notice = friendlyMessage(for: error, fallback: "Couldn’t update your saved looks. Please try again.")
                }
            }
            throw error
        }
    }

    /// Records a like change in the liked set and in the row's like total.
    private func applyLike(_ liked: Bool, wasLiked: Bool, itemID: UUID) {
        if liked { likedIDs.insert(itemID) } else { likedIDs.remove(itemID) }
        updateItem(itemID) { PostCardContent.applyingLike(liked, wasLiked: wasLiked, to: $0) }
    }

    /// A like the server already confirmed on another screen (the vote screen).
    private func likeChangedElsewhere(_ liked: Bool, itemID: UUID) {
        applyLike(liked, wasLiked: likedIDs.contains(itemID), itemID: itemID)
    }

    /// Replaces one post in both the loaded and the visible lists.
    private func updateItem(_ id: UUID, _ transform: (FeedItemDTO) -> FeedItemDTO) {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index] = transform(items[index]) }
        if let index = visibleItems.firstIndex(where: { $0.id == id }) {
            visibleItems[index] = transform(visibleItems[index])
        }
    }

    // MARK: - Actions

    private func applyVote(photoId: UUID?, total: Int, itemID: UUID) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        var item = items[index]
        item.fitCheckVotes.removeAll { $0.voterId == appState.userId }
        if let photoId {
            answered.insert(itemID)
            item.fitCheckVotes.append(VoteRef(photoId: photoId, voterId: appState.userId))
        } else {
            answered.remove(itemID)
        }
        item.voteCount = total
        items[index] = item
        voteSummaries[itemID] = .perCard
        if let index = visibleItems.firstIndex(where: { $0.id == itemID }) { visibleItems[index] = item }
    }

    private func toggleFollow(_ creatorId: UUID, follow: Bool) {
        guard pendingFollowIDs.insert(creatorId).inserted else { return }
        setFollowing(creatorId, follow)
        Task {
            defer { pendingFollowIDs.remove(creatorId) }
            do {
                try await API.setFollowing(follow, followerId: appState.userId, followingId: creatorId)
                logEventForCreator(creatorId, event: follow ? "follow" : "unfollow")
            } catch {
                // Only undo our own optimistic change.
                if followingIDs.contains(creatorId) == follow { setFollowing(creatorId, !follow) }
                withAnimation(Theme.animation(Theme.quick, reduceMotion: reduceMotion)) {
                    notice = "Couldn’t update your following list. Please try again."
                }
            }
        }
    }

    private func setFollowing(_ creatorId: UUID, _ follow: Bool) {
        followingIDs = follow ? followingIDs.union([creatorId]) : followingIDs.subtracting([creatorId])
    }

    private func logImpression(for item: FeedItemDTO) {
        guard loggedImpressions.insert(item.id).inserted else { return }
        pendingImpressions.append(item.id)
        if pendingImpressions.count >= Self.impressionBatchSize { flushImpressions() }
    }

    private func flushImpressions() {
        guard !pendingImpressions.isEmpty else { return }
        let ids = pendingImpressions
        pendingImpressions = []
        let userId = appState.userId
        Task {
            _ = await Log.attempt("Log feed impressions") {
                try await API.logFeedEvents(userId: userId, fitCheckIds: ids, event: "impression")
            }
        }
    }

    private func logEvent(_ item: FeedItemDTO, event: String) {
        Task {
            _ = await Log.attempt("Log feed event") {
                try await API.logFeedEvent(userId: appState.userId, fitCheckId: item.id, event: event)
            }
        }
    }

    private func logEventForCreator(_ creatorId: UUID, event: String) {
        guard let item = items.first(where: { $0.creatorId == creatorId }) else { return }
        logEvent(item, event: event)
    }
}

/// Covers the status bar with the screen background so scrolled content
/// never runs under (and collides with) the clock and battery. Drawn as an
/// overlay, so it does not change layout. `edgeFade` adds a gradient below the
/// cover, so content meets it softly instead of at a hard line.
private struct StatusBarBackdrop: ViewModifier {
    var color: Color = Theme.background
    var edgeFade: CGFloat = 0

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            GeometryReader { proxy in
                color
                    .frame(height: proxy.safeAreaInsets.top)
                    .ignoresSafeArea(edges: .top)
            }
            .frame(height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        // A separate overlay that stays inside the safe area, so it starts right under the
        // cover. It reads no geometry: wrapping the cover itself in a stack that ignores the
        // safe area made layout keep re-running.
        .overlay(alignment: .top) {
            if edgeFade > 0 {
                LinearGradient(colors: [color, color.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: edgeFade)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    func statusBarBackdrop(_ color: Color = Theme.background, edgeFade: CGFloat = 0) -> some View {
        modifier(StatusBarBackdrop(color: color, edgeFade: edgeFade))
    }
}
