import SwiftUI

/// The body of the Insights card: votes and bars, top look, what wins, and your voting.
struct StyleInsightsSections: View {
    let insights: StyleInsights
    let onOpenLook: (UUID) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let thumbSize = CGSize(width: 48, height: 60)
    private static let dotSize: CGFloat = 10
    private static let winBarHeight: CGFloat = 8
    private static let occasionColumnWidth: CGFloat = 92

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            votesSection
            if let look = insights.topLook { topLookSection(look) }
            if !insights.occasionVotes.isEmpty { winsSection }
            votingSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Votes on your looks

    private var votesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(insights.votesReceived.formatted())
                        .contentTransition(.numericText(value: Double(insights.votesReceived)))
                        .font(Theme.editorialFont(size: 34, relativeTo: .title))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                    Text(votesNoun)
                        .font(Theme.body)
                        .foregroundStyle(Theme.mutedForeground)
                }
                changeLine
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(votesNoun.capitalizedFirst)
            .accessibilityValue(insights.votesReceived.formatted())
            .accessibilityHint(changeSpoken ?? "")
            .accessibilityIdentifier("profile.analytics.votes")

            InsightsBars(bars: insights.bars, range: insights.range)
        }
    }

    private var votesNoun: String {
        insights.votesReceived == 1 ? "vote on your looks" : "votes on your looks"
    }

    @ViewBuilder
    private var changeLine: some View {
        if let percent = insights.changePercent, let period = insights.range.comparisonName {
            HStack(spacing: 4) {
                if percent != 0 {
                    Image(systemName: percent > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                        .font(.caption2)
                }
                Text(percent == 0 ? "Same as \(period)" : "\(abs(percent))% vs \(period)")
                    .font(Theme.label)
            }
            .foregroundStyle(percent > 0 ? Theme.win : percent < 0 ? Theme.danger : Theme.mutedForeground)
        }
    }

    private var changeSpoken: String? {
        guard let percent = insights.changePercent, let period = insights.range.comparisonName else { return nil }
        if percent == 0 { return "Same as \(period)" }
        return "\(percent > 0 ? "Up" : "Down") \(abs(percent))% compared with \(period)"
    }

    // MARK: - Your top look

    private func topLookSection(_ look: StyleInsights.TopLook) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Your top look")
            // A callback, not NavigationLink(destination:): the profile's stack uses
            // navigationDestination, and mixing the two styles misbehaves.
            Button { onOpenLook(look.fitCheckId) } label: {
                topLookRow(look)
            }
            .buttonStyle(CardPressStyle())
            .accessibilityHint("Opens this look")
            .accessibilityIdentifier("profile.analytics.topLook")
        }
    }

    private func topLookRow(_ look: StyleInsights.TopLook) -> some View {
            HStack(spacing: 12) {
                RemoteImage(url: look.photoURL)
                    .frame(width: Self.thumbSize.width, height: Self.thumbSize.height)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("“\(look.title)”")
                        .font(Theme.bodyEmphasis)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                    Text(look.pickSummary)
                        .font(Theme.font(.footnote))
                        .foregroundStyle(Theme.mutedForeground)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.mutedForeground)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }

    // MARK: - What wins for you

    private var winsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("What wins for you")
            ForEach(insights.occasionVotes) { entry in
                occasionRow(entry)
            }
        }
        .accessibilityIdentifier("profile.analytics.wins")
    }

    @ViewBuilder
    private func occasionRow(_ entry: StyleInsights.OccasionVotes) -> some View {
        let fraction = Double(entry.percent) / 100
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        occasionName(entry.occasion)
                        Spacer(minLength: 8)
                        voteCountText(entry.voteCount)
                    }
                    WinBar(fraction: fraction, height: Self.winBarHeight)
                }
            } else {
                HStack(spacing: 10) {
                    occasionName(entry.occasion)
                        .frame(width: Self.occasionColumnWidth, alignment: .leading)
                    WinBar(fraction: fraction, height: Self.winBarHeight)
                    voteCountText(entry.voteCount)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.occasion)
        .accessibilityValue("\(entry.voteCount) \(entry.voteCount == 1 ? "vote" : "votes"), \(entry.percent)% of your votes")
    }

    private func occasionName(_ name: String) -> some View {
        Text(name)
            .font(Theme.font(.subheadline))
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
    }

    private func voteCountText(_ count: Int) -> some View {
        Text(count.formatted())
            .contentTransition(.numericText(value: Double(count)))
            .font(Theme.label)
            .monospacedDigit()
            .foregroundStyle(Theme.ink)
            .frame(minWidth: 38, alignment: .trailing)
    }

    // MARK: - Your voting

    private var votingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Your voting")
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            layout {
                HStack(spacing: 6) {
                    ForEach(insights.votingDays.indices, id: \.self) { index in
                        votingDot(isFilled: insights.votingDays[index])
                    }
                }
                Text(votingSummary)
                    .font(Theme.font(.footnote))
                    .foregroundStyle(Theme.mutedForeground)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Your voting")
            .accessibilityValue(votingSpoken)
            .accessibilityIdentifier("profile.analytics.voting")
        }
    }

    private func votingDot(isFilled: Bool) -> some View {
        Circle()
            .fill(isFilled ? Theme.accent : Color.clear)
            .overlay(Circle().strokeBorder(isFilled ? Color.clear : Theme.controlBorder, lineWidth: 1.5))
            .frame(width: Self.dotSize, height: Self.dotSize)
    }

    private var streakText: String {
        insights.votingStreak == 0 ? "No streak yet" : "\(insights.votingStreak)-day streak"
    }

    private var castText: String {
        "\(insights.votesCast.formatted()) \(insights.votesCast == 1 ? "vote" : "votes") cast"
    }

    private var votingSummary: String { "\(streakText) · \(castText)" }

    private var votingSpoken: String {
        let days = insights.votingDays.filter { $0 }.count
        return "Voted on \(days) of the last \(insights.votingDays.count) days. \(streakText). \(castText)."
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(Theme.label)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A rounded bar filled to `fraction`.
private struct WinBar: View {
    let fraction: Double
    let height: CGFloat

    var body: some View {
        Capsule()
            .fill(Theme.muted)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                }
            }
            .frame(height: height)
            .accessibilityHidden(true)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
