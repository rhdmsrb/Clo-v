import SwiftUI

/// Feed post laid out like an Instagram post, with nothing drawn over the photo:
/// - top: avatar, name and Follow, the vote prompt, the time left and the "…" menu;
/// - middle: the photo carousel, full width (auto-rotating until the first touch). Tap opens
///   the vote screen, double-tap likes, holding for two seconds votes for the look on screen;
/// - bottom: Like, Comment, Send, page dots and Save, then the like total, the vote line
///   (a Vote button before voting, the look's share after), the look thumbnails, the caption,
///   occasion and tags, the comment link and when it was posted.
/// Voting goes through `ReelVoteModel`, so the optimistic update, rollback and resync match the
/// rest of the app, and results stay hidden until the viewer votes (or made the post, or it ended).
struct HomeFitCard: View {
    let item: FeedItemDTO
    let viewerId: UUID
    let isLiked: Bool
    let isBookmarked: Bool
    /// What the feed already knows about this post's votes; `.perCard` makes the card load it.
    let voteSummary: FeedVoteSummaryState
    let isFollowing: Bool
    let showsFollow: Bool
    let onToggleFollow: (Bool) -> Void
    let onLike: (Bool) async throws -> Void
    let onBookmark: (Bool) async throws -> Void
    let onComment: () -> Void
    /// Opens the full-screen vote screen on a look (a tap on the photo); `nil` while that screen is hidden.
    let onOpen: ((Int) -> Void)?
    /// The viewer's vote (`nil` after an undo) and the new total, once the server confirmed it.
    let onVoteChange: (UUID?, Int) -> Void
    var onPhotoDisplay: (() -> Void)? = nil

    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var model: ReelVoteModel
    @State private var photoIndex = 0
    @State private var isHoldingToVote = false
    /// 0...1 while a finger holds the photo; fills the Vote button.
    @State private var holdProgress: Double = 0
    @State private var showsLikeBurst = false
    @State private var likeBurstID = 0

    /// Seconds a finger must stay on the photo to vote, long enough that a scroll or a tap never votes.
    static let holdToVoteSeconds: TimeInterval = 2
    static let photoAspectRatio: CGFloat = 4.0 / 5.0
    private static let sidePadding = Spacing.pageGutter
    private static let likeBurstDuration: Duration = .milliseconds(700)
    private static let likeBurstSize: CGFloat = 96

    init(item: FeedItemDTO, viewerId: UUID, isLiked: Bool, isBookmarked: Bool,
         voteSummary: FeedVoteSummaryState = .perCard, isFollowing: Bool,
         showsFollow: Bool, onToggleFollow: @escaping (Bool) -> Void,
         onLike: @escaping (Bool) async throws -> Void, onBookmark: @escaping (Bool) async throws -> Void,
         onComment: @escaping () -> Void, onOpen: ((Int) -> Void)?,
         onVoteChange: @escaping (UUID?, Int) -> Void,
         onPhotoDisplay: (() -> Void)? = nil) {
        self.item = item
        self.viewerId = viewerId
        self.isLiked = isLiked
        self.isBookmarked = isBookmarked
        self.voteSummary = voteSummary
        self.isFollowing = isFollowing
        self.showsFollow = showsFollow
        self.onToggleFollow = onToggleFollow
        self.onLike = onLike
        self.onBookmark = onBookmark
        self.onComment = onComment
        self.onOpen = onOpen
        self.onVoteChange = onVoteChange
        self.onPhotoDisplay = onPhotoDisplay
        let ready: VoteSummary? = if case .loaded(let summary) = voteSummary { summary } else { nil }
        _model = StateObject(wrappedValue: ReelVoteModel(item: item, voterId: viewerId, initialSummary: ready))
    }

    private var photoURLs: [URL] { PostCardContent.photoURLs(item.fitCheckPhotos) }
    private var posterName: String { item.profiles?.nickname ?? "Someone" }
    private var title: String { PostCardContent.title(votePrompt: item.votePrompt, occasion: item.occasion) }
    private var shownPhoto: FitCheckPhoto? { PostCardContent.photo(at: photoIndex, in: model.photos) }

    var body: some View {
        // Re-renders when the post expires, so the timer, voting and results switch together.
        TimelineView(.expiry(item.expiresAt)) { _ in
            content(expired: isExpired(item.expiresAt))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(posterName)’s Fit-Check")
        .accessibilityIdentifier("feed-post-card")
        // Re-runs when the feed's batch answers (.loading -> .loaded, or -> .perCard if it failed).
        .task(id: voteSummary) {
            switch voteSummary {
            case .loaded(let summary): model.adopt(summary)
            case .loading: break
            case .perCard: if !model.summaryLoaded { await model.loadSummary() }
            }
        }
        .onChange(of: item.ownVote(voterId: viewerId)) { _, seeded in
            guard let seeded, seeded != model.myVote else { return }
            Task { await model.refreshSummary() }
        }
    }

    private func content(expired: Bool) -> some View {
        let canVote = model.canVote && !expired
        return VStack(alignment: .leading, spacing: Spacing.s) {
            // The photo is for press-and-hold voting, so the long-press menu lives on the header.
            HomeFitCardHeader(item: item, posterName: posterName, viewerId: viewerId, isFollowing: isFollowing,
                              onToggleFollow: showsFollow ? onToggleFollow : nil)
                .padding(.horizontal, Self.sidePadding)
                .fitCheckContextMenu(fitCheckId: item.id, creatorId: item.creatorId, posterName: posterName,
                                     viewerId: viewerId, isFollowing: isFollowing,
                                     onToggleFollow: showsFollow ? onToggleFollow : nil)
                .accessibilitySortPriority(3)
            photo(canVote: canVote, expired: expired)
                .accessibilitySortPriority(2)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HomeFitCardActionRow(item: item, title: title, isLiked: isLiked, isBookmarked: isBookmarked,
                                     photoCount: photoURLs.count, photoIndex: photoIndex,
                                     onLike: onLike, onComment: onComment, onBookmark: onBookmark)
                    .padding(.horizontal, Spacing.xs)
                details(canVote: canVote)
                    .padding(.horizontal, Self.sidePadding)
            }
            .accessibilitySortPriority(1)
        }
        // The live summary withheld the tally from a viewer who had not voted; once the post
        // ends everyone may see it, so fetch the closed results instead of showing 0% per look.
        .onChange(of: expired) { _, hasEnded in
            guard hasEnded else { return }
            Task { await model.refreshSummary() }
        }
    }

    // MARK: Photo

    private func photo(canVote: Bool, expired: Bool) -> some View {
        Color.clear
            .aspectRatio(Self.photoAspectRatio, contentMode: .fit)
            .overlay {
                PhotoCarousel(urls: photoURLs, currentIndex: $photoIndex,
                              autoAdvance: !expired && !isHoldingToVote && model.myVote == nil,
                              contentMode: .fill, accessibilityIdentifier: "feed-photo-carousel",
                              onTap: onOpen.map { open in { open(photoIndex) } },
                              onDoubleTap: likeFromDoubleTap,
                              prioritizesSelectedPhoto: true, onPhotoDisplay: onPhotoDisplay,
                              showsPageDots: false, tapActionName: "Open voting", doubleTapActionName: "Like")
                    // On the carousel itself, beside its own gestures, so a hold always reaches it.
                    .holdToVote(isEnabled: canVote, isPressing: $isHoldingToVote, progress: $holdProgress,
                                duration: Self.holdToVoteSeconds) {
                        castVoteForShownPhoto()
                    }
            }
            .clipped()
            // Only the brief double-tap heart crosses the photo; nothing stays on it.
            .overlay {
                if showsLikeBurst {
                    Image(systemName: "heart.fill")
                        .font(.system(size: Self.likeBurstSize))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    // MARK: Text under the photo

    /// Three groups, each tight inside and spaced apart from the next: the likes and the
    /// vote; the look thumbnails; then the words (caption, tags, comments, time).
    private func details(canVote: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let likes = PostCardContent.likesText(item.likeCount) {
                    Text(likes)
                        .font(Theme.font(.subheadline, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("feed-like-count")
                }
                voteLine(canVote: canVote)
            }
            if photoURLs.count > 1 {
                ThumbnailStrip(urls: photoURLs, selectedIndex: $photoIndex)
            }
            textGroup
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var textGroup: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            captionLine
            // Muted, not the accent: the tags are not tappable, and the accent marks actions.
            if let tags = PostCardContent.tagsLine(occasion: item.occasion, tags: item.tags) {
                Text(tags)
                    .font(Theme.font(.subheadline))
                    .foregroundStyle(Theme.mutedForeground)
                    .lineLimit(2)
                    .accessibilityIdentifier("feed-post-tags")
            }
            if let link = PostCardContent.commentsLinkText(item.commentCount) {
                Button(link, action: onComment)
                    .font(Theme.font(.subheadline))
                    .foregroundStyle(Theme.mutedForeground)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("feed-view-comments")
            }
            Text(item.createdAt, format: .relative(presentation: .named))
                .font(Theme.font(.caption2))
                .textCase(.uppercase)
                .foregroundStyle(Theme.mutedForeground)
                .padding(.top, Spacing.xxs)
                .accessibilityIdentifier("feed-post-time")
        }
    }

    @ViewBuilder
    private var captionLine: some View {
        if let caption = item.caption?.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
            (Text(posterName).fontWeight(.semibold) + Text(" ") + Text(caption))
                .font(Theme.font(.subheadline))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
        }
    }

    // MARK: Voting

    /// Before a vote: a Vote button (filled by a hold on the photo) and a hint. After: the shown
    /// look's share, a crown on the leader, the total and Undo. Nothing shows counts before then.
    private func voteLine(canVote: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if model.isVoting {
                // The optimistic vote knows only the viewer's own pick, so its percentages would be
                // wrong; wait for the server's tally before showing any result.
                HStack(spacing: Spacing.s) {
                    ProgressView()
                    Text("Recording your vote…")
                }
                .font(Theme.font(.footnote))
                .foregroundStyle(Theme.mutedForeground)
                .frame(minHeight: Theme.minTapSize)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("feed-vote-pending")
            } else if model.isResultsRevealed, let photo = shownPhoto {
                resultLine(for: photo)
            } else if canVote {
                HStack(spacing: Spacing.sm) {
                    voteButton
                    Text("or hold the photo")
                        .font(Theme.font(.footnote))
                        .foregroundStyle(Theme.mutedForeground)
                        .accessibilityIdentifier("feed-vote-hint")
                }
            }
            if !model.isVoting, model.isResultsRevealed, let insight = model.insight {
                Text(insight)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feed-vote-insight")
            }
            if let error = model.error {
                Text(error)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.danger)
                    .accessibilityIdentifier("feed-vote-error")
            }
        }
    }

    private var voteButton: some View {
        Button(action: castVoteForShownPhoto) {
            Text("Vote for \(shownLookTitle)")
                .font(Theme.font(.subheadline, weight: .semibold))
                .foregroundStyle(Theme.primaryButtonText)
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: Theme.minTapSize)
                .background {
                    // A hold on the photo fills the button from the left.
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Theme.primaryButtonFill
                            Theme.accent.frame(width: proxy.size.width * holdProgress)
                        }
                    }
                }
                .clipShape(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(InstantPressStyle())
        .accessibilityLabel("Vote for \(shownLookTitle)")
        .accessibilityIdentifier("feed-vote-hero")
    }

    private func resultLine(for photo: FitCheckPhoto) -> some View {
        let percent = model.percent(for: photo.id)
        let isMine = model.myVote == photo.id
        let isLeading = isLeadingPhoto(photo.id)
        let lead = PostCardContent.voteLineLead(position: photo.position, isMine: isMine, isLeading: isLeading,
                                                isEnded: model.isEnded, isCreator: model.isCreator)
        let total = PostCardContent.voteCountText(model.total)
        let check = isMine ? Text(Image(systemName: "checkmark.circle.fill")).foregroundStyle(Theme.win) + Text(" ") : Text("")
        let crown = isLeading ? Text(" ") + Text(Image(systemName: "crown.fill")).foregroundStyle(Theme.win) : Text("")
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            (check + Text(lead).fontWeight(.semibold) + Text(" · \(percent)%").fontWeight(.bold) + crown
                + Text(" · \(total)").foregroundStyle(Theme.mutedForeground))
                .font(Theme.font(.subheadline))
                .foregroundStyle(Theme.ink)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(percent)))
                .motionSafeAnimation(Theme.snap, value: photo.id)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(lead), \(percent) percent\(isLeading ? ", leading" : ""), \(total)")
                .accessibilityIdentifier("feed-vote-results")
            if model.canRetract {
                Button("Undo", action: undo)
                    .font(Theme.font(.subheadline, weight: .semibold))
                    .foregroundStyle(Theme.accentDeep)
                    .buttonStyle(.plain)
                    .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Undo vote")
                    .accessibilityHint("Takes your vote back so you can pick again")
                    .accessibilityIdentifier("feed-vote-undo")
            }
        }
        .frame(minHeight: Theme.minTapSize)
    }

    private var shownLookTitle: String {
        shownPhoto.map { PostCardContent.voteButtonTitle(position: $0.position) } ?? "this look"
    }

    /// True for the look (or looks, on a tie) with the most votes, once anyone has voted.
    private func isLeadingPhoto(_ id: UUID) -> Bool {
        let top = model.counts.values.max() ?? 0
        return top > 0 && (model.counts[id] ?? 0) == top
    }

    private func castVoteForShownPhoto() {
        guard model.canVote, let photo = shownPhoto else { return }
        Haptics.impact(.medium)
        let started = model.vote(for: photo.id) { recorded() }
        AccessibilityNotification.Announcement(started ? "Vote recorded, results shown" : "Vote not recorded").post()
    }

    private func undo() {
        guard model.canRetract else { return }
        Haptics.impact(.light)
        model.retractVote { recorded() }
        AccessibilityNotification.Announcement("Vote undone. Pick again.").post()
    }

    /// The server confirmed a vote or an undo: tell the feed, and refresh other screens
    /// without reloading the feed underneath the viewer.
    private func recorded() {
        onVoteChange(model.myVote, model.total)
        appState.contentDidChange(reloadHomeFeed: false)
    }

    // MARK: Double-tap like

    /// Instagram's double-tap: a heart over the photo for a moment, and a like if not liked yet
    /// (a second double-tap never unlikes).
    private func likeFromDoubleTap() {
        Haptics.impact(.light)
        likeBurstID += 1
        let burst = likeBurstID
        withAnimation(Theme.animation(Theme.snap, reduceMotion: reduceMotion)) { showsLikeBurst = true }
        Task { @MainActor in
            try? await Task.sleep(for: Self.likeBurstDuration)
            guard burst == likeBurstID else { return }
            withAnimation(Theme.animation(Theme.quick, reduceMotion: reduceMotion)) { showsLikeBurst = false }
        }
        guard !isLiked else { return }
        AccessibilityNotification.Announcement("Liked").post()
        Task { try? await onLike(true) }
    }
}
