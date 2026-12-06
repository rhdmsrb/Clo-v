import SwiftUI

/// Small vote bars under the Insights headline: one per day (7D, 30D) or week (All).
/// The newest bar is drawn in the full accent colour.
struct InsightsBars: View {
    let bars: [StyleInsights.Bar]
    let range: InsightsRange

    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 44
    private static let minBarHeight: CGFloat = 3
    private static let olderBarOpacity = 0.55
    private static let barRadius: CGFloat = 2
    private static let narrowSpacing: CGFloat = 2
    private static let wideSpacing: CGFloat = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: bars.count > 12 ? Self.narrowSpacing : Self.wideSpacing) {
                ForEach(bars) { bar in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: Self.barRadius, style: .continuous)
                            .fill(bar.id == bars.last?.id ? Theme.accent : Theme.accent.opacity(Self.olderBarOpacity))
                            .frame(height: height(for: bar.count))
                            .frame(maxHeight: chartHeight, alignment: .bottom)
                        if range == .week {
                            Text(bar.start.formatted(.dateTime.weekday(.narrow)))
                                .font(Theme.micro)
                                .foregroundStyle(Theme.mutedForeground)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if range != .week {
                Text(caption)
                    .font(Theme.micro)
                    .foregroundStyle(Theme.mutedForeground)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(range == .all ? "Votes per week" : "Votes per day")
        .accessibilityValue(spokenValue)
        .accessibilityIdentifier("profile.analytics.bars")
    }

    private var maxCount: Int { bars.map(\.count).max() ?? 0 }

    private func height(for count: Int) -> CGFloat {
        guard maxCount > 0 else { return Self.minBarHeight }
        return max(Self.minBarHeight, chartHeight * CGFloat(count) / CGFloat(maxCount))
    }

    private var caption: String {
        range == .all ? "Last \(bars.count) weeks" : range.spokenName
    }

    private var spokenValue: String {
        guard maxCount > 0 else { return "No votes yet" }
        if range == .week {
            return bars.map { "\($0.start.formatted(.dateTime.weekday(.wide))) \($0.count)" }
                .joined(separator: ", ")
        }
        guard let busiest = bars.max(by: { $0.count < $1.count }) else { return "" }
        let date = busiest.start.formatted(.dateTime.month(.abbreviated).day())
        return range == .all
            ? "\(caption). Busiest: week of \(date), \(busiest.count) votes"
            : "\(caption). Busiest: \(date), \(busiest.count) votes"
    }
}
