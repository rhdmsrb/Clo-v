import SwiftUI

/// Thin progress bars across the top of the photo, one per look, like story pages.
struct SwipeDeckLookBars: View {
    let count: Int
    let index: Int

    private static let barHeight: CGFloat = 3

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(0..<count, id: \.self) { look in
                Capsule()
                    .fill(.white.opacity(look == index ? 0.95 : 0.35))
                    .frame(height: Self.barHeight)
            }
        }
        .motionSafeAnimation(Theme.quick, value: index)
        .accessibilityHidden(true)
    }
}

/// One of the two swipe choices at the foot of the photo: an arrow in a white circle
/// and a label. It brightens as a drag heads its way.
struct SwipeDeckChoice: View {
    let title: String
    let systemImage: String
    let arrowLeading: Bool
    /// 0...1 from `SwipeDeckDecision.commitProgress`.
    let highlight: Double

    private static let arrowSize: CGFloat = 28
    private static let maxGrowth = 0.12

    var body: some View {
        HStack(spacing: Spacing.s) {
            if arrowLeading { arrow }
            Text(title)
                .font(Theme.font(.footnote, weight: .semibold))
                .lineLimit(1)
            if !arrowLeading { arrow }
        }
        .foregroundStyle(.white)
        .padding(.vertical, Spacing.xs)
        .padding(arrowLeading ? .trailing : .leading, Spacing.sm)
        .padding(arrowLeading ? .leading : .trailing, Spacing.xs)
        .background(.white.opacity(0.12 + 0.25 * highlight), in: Capsule())
        .background(.ultraThinMaterial.opacity(highlight), in: Capsule())
        .scaleEffect(1 + Self.maxGrowth * highlight, anchor: arrowLeading ? .leading : .trailing)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var arrow: some View {
        Image(systemName: systemImage)
            .font(Theme.font(.footnote, weight: .bold))
            .foregroundStyle(Color.black)
            .frame(width: Self.arrowSize, height: Self.arrowSize)
            .background(.white, in: Circle())
    }
}

/// After voting (or for creators and ended posts): the shown look's share of the votes.
struct SwipeDeckResultPill: View {
    let lookTitle: String
    let percent: Int
    let total: Int
    let isMine: Bool

    var body: some View {
        HStack(spacing: Spacing.s) {
            if isMine {
                Image(systemName: "hand.thumbsup.fill").foregroundStyle(Theme.accent)
            }
            Text("\(lookTitle) · \(percent)%")
                .font(Theme.font(.subheadline, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(percent)))
            Text(total == 1 ? "1 vote" : "\(total) votes")
                .font(Theme.caption)
                .opacity(0.8)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.s)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lookTitle), \(percent) percent of \(total) votes\(isMine ? ", your vote" : "")")
        .accessibilityIdentifier("feed-vote-results")
    }
}

/// A small frosted tag on the photo, e.g. "Voting ended".
struct SwipeDeckTag: View {
    let text: String
    let systemImage: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(Theme.caption)
            .foregroundStyle(.white)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
            .background(.ultraThinMaterial, in: Capsule())
            .environment(\.colorScheme, .dark)
    }
}

/// The strip under the photo: Like, Comment and Send counts, then a Save pill.
struct SwipeDeckFooter: View {
    let item: FeedItemDTO
    let title: String
    let isLiked: Bool
    let isSaved: Bool
    let onLike: (Bool) async throws -> Void
    let onSave: (Bool) async throws -> Void
    let onComment: () -> Void

    var body: some View {
        HStack(spacing: Spacing.xs) {
            LikeButton(isLiked: isLiked, count: PostCardContent.displayLikeCount(item.likeCount),
                       accessibilityIdentifier: "feed-like-button", perform: onLike)
            Button(action: onComment) {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "bubble.left")
                    if item.commentCount > 0 {
                        Text("\(item.commentCount)").font(Theme.font(.footnote, weight: .semibold)).monospacedDigit()
                    }
                }
                .foregroundStyle(Theme.ink)
                .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(InstantPressStyle())
            .accessibilityLabel("Comments")
            .accessibilityValue(item.commentCount > 0 ? "\(item.commentCount)" : "")
            .accessibilityIdentifier("feed-comment-button")
            ShareLink(item: PostCardContent.shareText(title: title, url: ShareURL.make(fitCheckId: item.id)),
                      subject: Text(title)) {
                Image(systemName: "paperplane")
                    .foregroundStyle(Theme.ink)
                    .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(InstantPressStyle())
            .accessibilityLabel("Send")
            .accessibilityIdentifier("feed-send-button")
            Spacer(minLength: 0)
            SwipeDeckSavePill(isSaved: isSaved, perform: onSave)
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// "Save" / "Saved" pill backed by bookmarks. Flips at once, rolls back if the call fails.
struct SwipeDeckSavePill: View {
    let isSaved: Bool
    let perform: (Bool) async throws -> Void

    @State private var shown: Bool
    @State private var isBusy = false

    init(isSaved: Bool, perform: @escaping (Bool) async throws -> Void) {
        self.isSaved = isSaved
        self.perform = perform
        _shown = State(initialValue: isSaved)
    }

    var body: some View {
        Button(action: toggle) {
            Label(shown ? "Saved" : "Save", systemImage: shown ? "bookmark.fill" : "bookmark")
                .font(Theme.font(.footnote, weight: .semibold))
                .foregroundStyle(shown ? Theme.accentForeground : Theme.accentDeep)
                .padding(.horizontal, Spacing.sm)
                .frame(minHeight: 32)
                .background(shown ? Theme.accent : Theme.accentTint, in: Capsule())
                .frame(minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(InstantPressStyle())
        .motionSafeAnimation(Theme.quick, value: shown)
        .onChange(of: isSaved) { _, newValue in if !isBusy { shown = newValue } }
        .accessibilityLabel("Save")
        .accessibilityValue(shown ? "Saved" : "Not saved")
        .accessibilityIdentifier("feed-save-button")
    }

    private func toggle() {
        guard !isBusy else { return }
        let desired = !shown
        shown = desired
        isBusy = true
        Haptics.impact(.light)
        Task {
            defer { isBusy = false }
            do { try await perform(desired) } catch { shown = !desired }
        }
    }
}
