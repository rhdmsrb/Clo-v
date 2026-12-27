import SwiftUI

/// One post in the swipe-to-vote deck: the look on screen fills a rounded card, with the
/// author and the question over the top of the photo and the two swipe choices along its
/// foot ("Skip" on the left, "Vote Look N" on the right). Tapping the left or right side
/// of the photo flips between looks. Like, Comment, Send and Save sit in a strip under it.
struct SwipeDeckCard: View {
    let item: FeedItemDTO
    @ObservedObject var model: ReelVoteModel
    let viewerId: UUID
    let isTop: Bool
    /// Horizontal drag of the top card, used to light up the choice it points at.
    let dragTranslation: CGFloat
    let isLiked: Bool
    let isSaved: Bool
    let isFollowing: Bool
    let onToggleFollow: (Bool) -> Void
    let onLike: (Bool) async throws -> Void
    let onSave: (Bool) async throws -> Void
    let onComment: () -> Void
    /// Opens the full-screen vote screen on the look currently shown.
    let onOpen: (Int) -> Void

    private static let photoCornerRadius = Radius.card
    private static let titleLineLimit = 3

    private var posterName: String { item.profiles?.nickname ?? "Someone" }
    private var title: String { PostCardContent.title(votePrompt: item.votePrompt, occasion: item.occasion) }
    private var shownPhoto: FitCheckPhoto? { model.currentPhoto }
    private var showsFollow: Bool { item.creatorId != viewerId && !isFollowing }

    var body: some View {
        VStack(spacing: 0) {
            photo
            SwipeDeckFooter(item: item, title: title, isLiked: isLiked, isSaved: isSaved,
                            onLike: onLike, onSave: onSave, onComment: onComment)
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Self.photoCornerRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Self.photoCornerRadius, style: .continuous))
        .shadow(color: Theme.navyShadowStrong, radius: 18, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(posterName)’s Fit-Check")
        .accessibilityIdentifier(isTop ? "feed-post-card" : "feed-deck-card-behind")
        .task {
            // Only the top few cards are drawn, so each loads its vote state while it waits
            // behind the top one; a right swipe can then vote at once.
            guard !model.summaryLoaded else { return }
            await model.loadSummary()
        }
    }

    // MARK: Photo

    private var photo: some View {
        ZStack {
            lookImage
            Theme.photoScrim.allowsHitTesting(false)
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .center)
                .allowsHitTesting(false)
            lookTapZones
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if model.photos.count > 1 {
                    SwipeDeckLookBars(count: model.photos.count, index: model.lookIndex)
                }
                header
                titleBlock
                Spacer(minLength: 0)
                if item.expiresAt.map({ isExpired($0) }) == true || model.isEnded {
                    SwipeDeckTag(text: "Voting ended", systemImage: "checkmark.seal")
                }
                choices
            }
            .padding(Spacing.m)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: Self.photoCornerRadius,
                                          topTrailingRadius: Self.photoCornerRadius, style: .continuous))
        .accessibilityIdentifier("feed-photo-carousel")
    }

    @ViewBuilder
    private var lookImage: some View {
        GeometryReader { proxy in
            Group {
                if let shownPhoto, let url = URL(string: shownPhoto.imageUrl) {
                    CachedImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: Theme.muted.overlay(Image(systemName: "photo").foregroundStyle(Theme.mutedForeground))
                        case .loading: Theme.muted
                        }
                    }
                } else {
                    Theme.muted
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }

    /// Left and right halves of the photo flip to the previous and next look.
    private var lookTapZones: some View {
        HStack(spacing: 0) {
            Color.clear.contentShape(Rectangle()).onTapGesture { showLook(step: -1) }
            Color.clear.contentShape(Rectangle()).onTapGesture { showLook(step: 1) }
        }
        .accessibilityHidden(true)
    }

    private func showLook(step: Int) {
        let next = SwipeDeckDecision.look(after: model.lookIndex, step: step, count: model.photos.count)
        guard next != model.lookIndex else { return }
        Haptics.selection()
        model.setLook(next)
    }

    // MARK: Overlays

    private var header: some View {
        HStack(spacing: Spacing.s) {
            AvatarView(url: item.profiles?.avatarUrl, nickname: item.profiles?.nickname, size: 32)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Spacing.xs) {
                    Text(posterName).font(Theme.font(.subheadline, weight: .semibold)).lineLimit(1)
                    if showsFollow {
                        Button { onToggleFollow(true) } label: {
                            Text("· follow").font(Theme.font(.subheadline))
                        }
                        .buttonStyle(InstantPressStyle())
                        .accessibilityLabel("Follow \(posterName)")
                        .accessibilityIdentifier("feed-deck-follow")
                    }
                }
                Text(item.createdAt.formatted(.relative(presentation: .named)))
                    .font(Theme.caption)
                    .opacity(0.8)
            }
            Spacer(minLength: 0)
            FitCheckMoreMenu(fitCheckId: item.id, creatorId: item.creatorId, posterName: posterName,
                             viewerId: viewerId, isFollowing: isFollowing,
                             onToggleFollow: item.creatorId == viewerId ? nil : onToggleFollow,
                             tint: .white)
        }
        .foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button { onOpen(model.lookIndex) } label: {
                Text(title)
                    .font(Theme.font(.title2, weight: .bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .lineLimit(Self.titleLineLimit)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            }
            .buttonStyle(InstantPressStyle())
            .accessibilityHint("Opens the full vote screen")
            .accessibilityIdentifier("feed-deck-open")
            let tags = PostCardContent.displayTags(item.tags, limit: 3)
            if !tags.isEmpty {
                Text(tags.joined(separator: "  "))
                    .font(Theme.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: Choices

    @ViewBuilder
    private var choices: some View {
        if model.isResultsRevealed, let shownPhoto {
            SwipeDeckResultPill(lookTitle: PostCardContent.voteButtonTitle(position: shownPhoto.position),
                                percent: model.percent(for: shownPhoto.id), total: model.total,
                                isMine: model.myVote == shownPhoto.id)
        } else {
            HStack(alignment: .bottom) {
                SwipeDeckChoice(title: "Skip", systemImage: "arrow.left", arrowLeading: true,
                                highlight: dragTranslation < 0 ? SwipeDeckDecision.commitProgress(translation: dragTranslation) : 0)
                Spacer(minLength: Spacing.s)
                SwipeDeckChoice(title: voteTitle, systemImage: "arrow.right", arrowLeading: false,
                                highlight: dragTranslation > 0 ? SwipeDeckDecision.commitProgress(translation: dragTranslation) : 0)
            }
            .accessibilityHidden(true)
        }
    }

    private var voteTitle: String {
        guard model.isVotingOpen, let shownPhoto else { return "Next" }
        return "Vote \(PostCardContent.voteButtonTitle(position: shownPhoto.position))"
    }
}
