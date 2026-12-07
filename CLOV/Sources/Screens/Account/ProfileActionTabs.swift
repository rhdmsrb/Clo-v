import SwiftUI

/// Share / Analytics / Wardrobe row under the profile header. Editing the profile
/// lives in Settings → Preferences, so it is not offered here.
struct ProfileActionTabs: View {
    let shareText: String
    let onAnalytics: () -> Void
    let analyticsExpanded: Bool
    let onWardrobe: () -> Void

    var body: some View {
        HStack(spacing: ProfilePillStyle.spacing) {
            ShareLink(item: shareText) { Text("Share") }
                .buttonStyle(ProfilePillStyle())
                .accessibilityLabel("Share profile")
                .accessibilityIdentifier("profile.share")
            Button(action: onAnalytics) { analyticsLabel }
                .buttonStyle(ProfilePillStyle(isSelected: analyticsExpanded))
                .accessibilityLabel("Analytics")
                .accessibilityValue(analyticsExpanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("profile.analytics")
            Button("Wardrobe", action: onWardrobe)
                .buttonStyle(ProfilePillStyle())
                .accessibilityHint("Opens your wardrobe")
                .accessibilityIdentifier("profile.wardrobe")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// The chevron says the button opens something in place, and which way it is now.
    private var analyticsLabel: some View {
        HStack(spacing: 4) {
            Text("Analytics")
            Image(systemName: "chevron.down")
                .font(.caption.weight(.bold))
                .rotationEffect(.degrees(analyticsExpanded ? 180 : 0))
                .motionSafeAnimation(Theme.snap, value: analyticsExpanded)
                .accessibilityHidden(true)
        }
    }
}

/// One pill for every action in the row. The frame, fill and hit shape live inside the
/// style, so the whole pill is tappable, not just its text.
private struct ProfilePillStyle: ButtonStyle {
    var isSelected = false

    static let spacing: CGFloat = 12
    private static let height: CGFloat = 46
    private static let pressedScale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)
        configuration.label
            .font(Theme.bodyEmphasis)
            .foregroundStyle(isSelected ? Theme.accentDeep : Theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: Theme.minTapSize)
            .frame(height: Self.height)
            .background(isSelected ? Theme.accentTint : Theme.muted, in: shape)
            .overlay(shape.stroke(isSelected ? Theme.accentDeep.opacity(0.4) : Theme.controlBorder, lineWidth: 1))
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? Self.pressedScale : 1)
            .motionSafeAnimation(Theme.quick, value: configuration.isPressed)
            .motionSafeAnimation(Theme.snap, value: isSelected)
    }
}
