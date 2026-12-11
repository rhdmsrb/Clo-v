import SwiftUI

/// How Home shows posts: the swipe-to-vote card deck (default) or the scrolling list.
/// Stored under `layoutStorageKey`. UI tests pick one with `--uiTestFeedLayout=list`; it is
/// written into the setting at launch (a `-feed.layout` argument would pin the value and
/// stop the toggle working).
enum FeedLayoutMode: String {
    case deck, list

    static let layoutStorageKey = "feed.layout"
    private static let launchOverridePrefix = "--uiTestFeedLayout="

    /// The layout a UI test asked for at launch, if any.
    static func launchOverride(arguments: [String] = ProcessInfo.processInfo.arguments) -> FeedLayoutMode? {
        arguments.lazy
            .filter { $0.hasPrefix(launchOverridePrefix) }
            .compactMap { FeedLayoutMode(rawValue: String($0.dropFirst(launchOverridePrefix.count))) }
            .first
    }

    var toggled: FeedLayoutMode { self == .deck ? .list : .deck }
}

/// Which posts the deck deals: everyone's, or only people the viewer follows.
enum FeedAudience: String, CaseIterable, Identifiable {
    case forYou, following

    var id: String { rawValue }

    var title: String {
        switch self {
        case .forYou: "For you"
        case .following: "Following"
        }
    }

    /// Posts for this audience, keeping the feed's ranking order.
    func filter(_ items: [FeedItemDTO], followingIDs: Set<UUID>) -> [FeedItemDTO] {
        switch self {
        case .forYou: items
        case .following: items.filter { followingIDs.contains($0.creatorId) }
        }
    }
}

/// The button that switches Home between the card deck and the list.
struct FeedLayoutToggle: View {
    @Binding var layout: FeedLayoutMode

    var body: some View {
        Button {
            Haptics.selection()
            layout = layout.toggled
        } label: {
            Image(systemName: layout == .deck ? "list.bullet" : "rectangle.stack")
                .font(Theme.bodyEmphasis)
                .foregroundStyle(Theme.ink)
                .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(InstantPressStyle())
        .accessibilityLabel(layout == .deck ? "Show as list" : "Show as cards")
        .accessibilityIdentifier("feed.layout-toggle")
    }
}

/// Top of the deck: the wordmark with the layout toggle, then For you / Following tabs
/// with an underline under the selected one.
struct SwipeDeckHeader: View {
    @Binding var audience: FeedAudience
    @Binding var layout: FeedLayoutMode

    @Namespace private var underline
    @ScaledMetric(relativeTo: .title) private var wordmarkSize: CGFloat = 24
    private static let underlineHeight: CGFloat = 2

    var body: some View {
        VStack(spacing: Spacing.xs) {
            ZStack {
                (Text("CLO") + Text("·").foregroundStyle(Theme.accent) + Text("V"))
                    .font(.system(size: wordmarkSize, weight: .black, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .accessibilityLabel("CLO V")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("feed.logo")
                HStack {
                    Spacer()
                    FeedLayoutToggle(layout: $layout)
                }
            }
            HStack(spacing: Spacing.l) {
                ForEach(FeedAudience.allCases) { option in
                    tab(option)
                }
                Spacer(minLength: 0)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func tab(_ option: FeedAudience) -> some View {
        let isSelected = audience == option
        return Button {
            guard !isSelected else { return }
            Haptics.selection()
            withAnimation(Theme.snap) { audience = option }
        } label: {
            VStack(spacing: Spacing.xs) {
                Text(option.title)
                    .font(Theme.font(.subheadline, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.ink : Theme.mutedForeground)
                ZStack {
                    Color.clear.frame(height: Self.underlineHeight)
                    if isSelected {
                        Capsule()
                            .fill(Theme.ink)
                            .frame(height: Self.underlineHeight)
                            .matchedGeometryEffect(id: "underline", in: underline)
                    }
                }
            }
            .fixedSize()
            .frame(minHeight: Theme.minTapSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(InstantPressStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("feed.audience.\(option.rawValue)")
    }
}
