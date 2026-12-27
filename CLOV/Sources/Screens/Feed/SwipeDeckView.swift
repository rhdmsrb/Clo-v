import SwiftUI

/// The swipe-to-vote card deck on Home. The top post can be dragged: past the threshold a
/// right swipe votes for the look on screen and a left swipe skips; either way the card
/// tilts and flies off and the next one rises from behind. A toast offers Undo for the
/// last swipe, which brings the card back (and retracts the vote). VoiceOver and Switch
/// Control get the same choices as named actions on the card.
struct SwipeDeckView: View {
    let items: [FeedItemDTO]
    @Binding var position: Int
    let viewerId: UUID
    let likedIDs: Set<UUID>
    let savedIDs: Set<UUID>
    let followingIDs: Set<UUID>
    let isLoadingMore: Bool
    let onToggleFollow: (UUID, Bool) -> Void
    let onLike: (FeedItemDTO, Bool) async throws -> Void
    let onSave: (FeedItemDTO, Bool) async throws -> Void
    let onComment: (FeedItemDTO) -> Void
    let onOpen: (FeedItemDTO, Int) -> Void
    let onVoteChange: (FeedItemDTO, UUID?, Int) -> Void
    let onNearEnd: () -> Void
    let onShown: (FeedItemDTO) -> Void
    let onShowList: () -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var store = SwipeDeckVoteStore()
    @State private var drag: CGSize = .zero
    @State private var isFlying = false
    @State private var lastSwipe: LastSwipe?

    private static let behindScaleStep: CGFloat = 0.05
    private static let behindOffsetStep: CGFloat = 14
    private static let verticalDragFactor: CGFloat = 0.25
    private static let flyOffFactor: CGFloat = 1.6
    private static let flyOff = Animation.easeIn(duration: 0.24)
    private static let springBack = Animation.spring(response: 0.38, dampingFraction: 0.72)
    private static let toastDuration: Duration = .seconds(4)

    private struct LastSwipe: Equatable {
        let item: FeedItemDTO
        let voted: Bool
        let lookTitle: String?

        static func == (lhs: LastSwipe, rhs: LastSwipe) -> Bool {
            lhs.item.id == rhs.item.id && lhs.voted == rhs.voted && lhs.lookTitle == rhs.lookTitle
        }
    }

    private var stack: [FeedItemDTO] {
        guard position < items.count else { return [] }
        return Array(items[position..<min(position + SwipeDeckDecision.visibleDepth, items.count)])
    }

    private var topItem: FeedItemDTO? { stack.first }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if stack.isEmpty {
                    endOfDeck
                } else {
                    ForEach(Array(stack.enumerated()).reversed(), id: \.element.id) { depth, item in
                        deckCard(item, depth: depth, width: proxy.size.width)
                    }
                    // Leave a strip at the foot for the cards behind to peek out of.
                    .padding(.bottom, Self.behindOffsetStep * CGFloat(SwipeDeckDecision.visibleDepth - 1))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .overlay(alignment: .bottom) { undoToast }
        .task(id: lastSwipe) {
            guard lastSwipe != nil else { return }
            try? await Task.sleep(for: Self.toastDuration)
            if !Task.isCancelled { withAnimation(Theme.animation(Theme.quick, reduceMotion: reduceMotion)) { lastSwipe = nil } }
        }
        .onChange(of: topItem?.id, initial: true) { _, _ in
            if let topItem { onShown(topItem) }
            if SwipeDeckDecision.shouldLoadMore(position: position, count: items.count) { onNearEnd() }
        }
        .onChange(of: items.map(\.id)) { _, ids in store.retain(only: Set(ids)) }
    }

    // MARK: Cards

    private func deckCard(_ item: FeedItemDTO, depth: Int, width: CGFloat) -> some View {
        let isTop = depth == 0
        let model = store.model(for: item, viewerId: viewerId)
        let translation = isTop ? drag.width : 0
        return SwipeDeckCard(
            item: item, model: model, viewerId: viewerId, isTop: isTop, dragTranslation: translation,
            isLiked: likedIDs.contains(item.id), isSaved: savedIDs.contains(item.id),
            isFollowing: followingIDs.contains(item.creatorId),
            onToggleFollow: { onToggleFollow(item.creatorId, $0) },
            onLike: { try await onLike(item, $0) },
            onSave: { try await onSave(item, $0) },
            onComment: { onComment(item) },
            onOpen: { onOpen(item, $0) }
        )
        .scaleEffect(1 - Self.behindScaleStep * CGFloat(depth), anchor: .bottom)
        .offset(y: Self.behindOffsetStep * CGFloat(depth))
        .offset(x: isTop ? drag.width : 0, y: isTop ? drag.height * Self.verticalDragFactor : 0)
        .rotationEffect(.degrees(isTop && !reduceMotion ? SwipeDeckDecision.tiltDegrees(translation: drag.width, width: width) : 0),
                        anchor: .bottom)
        .opacity(reduceMotion && isTop ? 1 - SwipeDeckDecision.commitProgress(translation: drag.width) * 0.3 : 1)
        .allowsHitTesting(isTop && !isFlying)
        .accessibilityHidden(!isTop)
        .zIndex(Double(SwipeDeckDecision.visibleDepth - depth))
        .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .identity))
        .gesture(isTop ? dragGesture(item: item, model: model, width: width) : nil)
        .modifier(DeckAccessibilityActions(isEnabled: isTop, model: model,
                                           onVote: { commit(.right, item: item, model: model, width: width) },
                                           onSkip: { commit(.left, item: item, model: model, width: width) },
                                           onOpen: { onOpen(item, model.lookIndex) }))
    }

    private func dragGesture(item: FeedItemDTO, model: ReelVoteModel, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !isFlying else { return }
                drag = value.translation
            }
            .onEnded { value in
                guard !isFlying else { return }
                guard let direction = SwipeDeckDecision.direction(translation: value.translation.width,
                                                                  predictedEnd: value.predictedEndTranslation.width) else {
                    withAnimation(Theme.animation(Self.springBack, reduceMotion: reduceMotion)) { drag = .zero }
                    return
                }
                commit(direction, item: item, model: model, width: width)
            }
    }

    // MARK: Swiping

    private func commit(_ direction: SwipeDeckDirection, item: FeedItemDTO, model: ReelVoteModel, width: CGFloat) {
        let outcome = SwipeDeckDecision.outcome(direction: direction, canVote: model.canVote,
                                                isVotingOpen: model.isVotingOpen, hasVoted: model.myVote != nil,
                                                summaryLoaded: model.summaryLoaded)
        switch outcome {
        case .holdBack:
            Haptics.impact(.light)
            withAnimation(Theme.animation(Self.springBack, reduceMotion: reduceMotion)) { drag = .zero }
            AccessibilityNotification.Announcement("Still loading votes. Try again in a moment.").post()
        case .vote:
            let look = model.currentPhoto.map { PostCardContent.voteButtonTitle(position: $0.position) }
            Haptics.impact(.medium)
            let started = model.voteForCurrentLook { recorded(item, model: model) }
            flyOff(direction, width: width, swipe: LastSwipe(item: item, voted: started, lookTitle: look))
            AccessibilityNotification.Announcement(started ? "Voted for \(look ?? "this look")" : "Vote not recorded").post()
        case .advance:
            Haptics.selection()
            flyOff(direction, width: width, swipe: LastSwipe(item: item, voted: false, lookTitle: nil))
        }
    }

    private func flyOff(_ direction: SwipeDeckDirection, width: CGFloat, swipe: LastSwipe) {
        let finish = {
            position += 1
            drag = .zero
            isFlying = false
        }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) { finish() }
        } else {
            isFlying = true
            let target = width * Self.flyOffFactor * (direction == .right ? 1 : -1)
            withAnimation(Self.flyOff) {
                drag = CGSize(width: target, height: drag.height)
            } completion: {
                withAnimation(Theme.animation(Theme.snap, reduceMotion: reduceMotion)) { finish() }
            }
        }
        withAnimation(Theme.animation(Theme.quick, reduceMotion: reduceMotion)) { lastSwipe = swipe }
    }

    private func undoLastSwipe() {
        guard let swipe = lastSwipe, position > 0, items[position - 1].id == swipe.item.id else { return }
        Haptics.impact(.light)
        withAnimation(Theme.animation(Theme.snap, reduceMotion: reduceMotion)) {
            position -= 1
            lastSwipe = nil
        }
        guard swipe.voted else { return }
        let model = store.model(for: swipe.item, viewerId: viewerId)
        Task {
            await model.waitUntilIdle()
            model.retractVote { recorded(swipe.item, model: model) }
            AccessibilityNotification.Announcement("Vote undone. Pick again.").post()
        }
    }

    /// The server confirmed a vote or an undo: tell the feed, and refresh other screens
    /// without reloading the feed underneath the viewer.
    private func recorded(_ item: FeedItemDTO, model: ReelVoteModel) {
        onVoteChange(item, model.myVote, model.total)
        appState.contentDidChange(reloadHomeFeed: false)
    }

    // MARK: Toast and end of deck

    @ViewBuilder
    private var undoToast: some View {
        if let swipe = lastSwipe {
            HStack(spacing: Spacing.sm) {
                Image(systemName: swipe.voted ? "hand.thumbsup.fill" : "arrow.uturn.left")
                    .foregroundStyle(swipe.voted ? Theme.accent : Theme.inverseText)
                Text(swipe.voted ? "Voted \(swipe.lookTitle ?? "")" : "Skipped")
                    .font(Theme.bodyEmphasis)
                    .foregroundStyle(Theme.inverseText)
                Button("Undo", action: undoLastSwipe)
                    .font(Theme.bodyEmphasis)
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: Theme.minTapSize)
                    .accessibilityIdentifier("feed-deck-undo")
            }
            .padding(.horizontal, Spacing.m)
            .background(Theme.ink.opacity(0.92), in: Capsule())
            .padding(.bottom, Spacing.s)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("feed-deck-toast")
        }
    }

    @ViewBuilder
    private var endOfDeck: some View {
        if isLoadingMore {
            ProgressView()
        } else {
            VStack(spacing: Spacing.m) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("You’re all caught up")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.ink)
                Text("Come back later for new Fit-Checks, or look back through this batch.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.mutedForeground)
                    .multilineTextAlignment(.center)
                HStack(spacing: Spacing.s) {
                    Button("Start over") {
                        withAnimation(Theme.animation(Theme.snap, reduceMotion: reduceMotion)) { position = 0 }
                    }
                    .buttonStyle(OutlineButtonStyle())
                    .accessibilityIdentifier("feed-deck-restart")
                    Button("Show as list", action: onShowList)
                        .buttonStyle(OutlineButtonStyle())
                }
            }
            .padding(Spacing.l)
            .accessibilityIdentifier("feed-deck-end")
        }
    }
}

/// Named actions so VoiceOver and Switch Control users can vote, skip and browse looks
/// without the drag gesture.
private struct DeckAccessibilityActions: ViewModifier {
    let isEnabled: Bool
    @ObservedObject var model: ReelVoteModel
    let onVote: () -> Void
    let onSkip: () -> Void
    let onOpen: () -> Void

    private var voteName: String {
        guard model.canVote, let photo = model.currentPhoto else { return "Next post" }
        return PostCardContent.voteButtonAccessibilityLabel(position: photo.position)
    }

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .accessibilityAction(named: Text(voteName), onVote)
                .accessibilityAction(named: Text("Skip"), onSkip)
                .accessibilityAction(named: Text("Next look")) { model.setLook(model.lookIndex + 1) }
                .accessibilityAction(named: Text("Previous look")) { model.setLook(model.lookIndex - 1) }
                .accessibilityAction(named: Text("Open vote screen"), onOpen)
        } else {
            content
        }
    }
}
