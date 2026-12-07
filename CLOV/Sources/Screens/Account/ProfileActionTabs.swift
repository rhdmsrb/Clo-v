import SwiftUI

/// Share / Analytics / Wardrobe row under the profile header. Editing the profile
/// lives in Settings → Preferences, so it is not offered here.
struct ProfileActionTabs<ShareContent: View>: View {
    let onAnalytics: () -> Void
    let analyticsExpanded: Bool
    let onWardrobe: () -> Void
    @ViewBuilder let share: () -> ShareContent

    private typealias Metrics = ProfileActionTabMetrics

    var body: some View {
        HStack(spacing: Metrics.spacing) {
            pill { share() }
            pill(isActive: analyticsExpanded) {
                Button(action: onAnalytics) { Text("Analytics") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Analytics")
                    .accessibilityValue(analyticsExpanded ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier("profile.analytics")
            }
            pill {
                Button(action: onWardrobe) { Text("Wardrobe") }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens your wardrobe")
                    .accessibilityIdentifier("profile.wardrobe")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// Every action shares one pill so the row reads as equal buttons.
    /// `isActive` outlines the pill in ink while the panel it opens is showing.
    private func pill<Content: View>(isActive: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(Theme.bodyEmphasis)
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: Theme.minTapSize)
            .frame(height: Metrics.height)
            .background(Theme.muted, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
                .stroke(isActive ? Theme.ink : Theme.controlBorder, lineWidth: isActive ? Metrics.activeBorder : 1))
            .motionSafeAnimation(Theme.quick, value: isActive)
            .contentShape(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
    }
}

private enum ProfileActionTabMetrics {
    static let height: CGFloat = 46
    static let spacing: CGFloat = 12
    static let activeBorder: CGFloat = 1.5
}
