import SwiftUI

/// Friendly empty / error state: an optional gradient-tint circle with an animated SF Symbol,
/// display title, muted body and an optional capsule call to action.
/// Pass `icon: nil` for a text-only state, or an `illustration` to draw one in place of the icon.
struct EmptyStateView: View {
    /// Drawn artwork that replaces the SF Symbol circle.
    enum Illustration {
        /// Blank, fanned photo cards: "a post goes here".
        case photoStack
    }

    var icon: String? = nil
    var illustration: Illustration? = nil
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var isActionDisabled = false
    var tint: Color = Theme.accentDeep
    var action: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounceTrigger = 0

    private static let circleSize: CGFloat = 96
    private static let maxButtonWidth: CGFloat = 280

    var body: some View {
        VStack(spacing: 14) {
            if illustration == .photoStack {
                PhotoStackIllustration()
            } else if let icon {
                iconCircle(icon)
            }
            Text(title)
                .font(Theme.editorialFont(size: 28, relativeTo: .title2))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .accessibilityAddTraits(.isHeader)
            if let message, !message.isEmpty {
                Text(message)
                    .font(Theme.body)
                    .foregroundStyle(Theme.mutedForeground)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle(isDisabled: isActionDisabled))
                    .frame(maxWidth: Self.maxButtonWidth)
                    .disabled(isActionDisabled)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .task {
            guard icon != nil, !reduceMotion else { return }
            bounceTrigger += 1
        }
    }

    private func iconCircle(_ icon: String) -> some View {
        ZStack {
            Circle().fill(LinearGradient(
                colors: [Theme.accentTint, Theme.muted],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            Image(systemName: icon)
                .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, options: .nonRepeating, value: bounceTrigger)
        }
        .frame(width: Self.circleSize, height: Self.circleSize)
        .accessibilityHidden(true)
    }
}

/// Three blank 4:5 photo cards fanned out, with a thin plus on the front one.
/// The back cards fan out once on appear, unless Reduce Motion is on.
private struct PhotoStackIllustration: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isFanned = false

    private static let cardWidth: CGFloat = 64
    private static let cardHeight: CGFloat = 80
    private static let cornerRadius: CGFloat = 10
    private static let fanAngle: Double = 9
    private static let fanOffset: CGFloat = 16
    private static let plusLength: CGFloat = 18
    private static let plusThickness: CGFloat = 2
    private static let frameSize = CGSize(width: 120, height: 100)

    var body: some View {
        ZStack {
            card(fill: Theme.muted)
                .rotationEffect(.degrees(isFanned ? -Self.fanAngle : 0))
                .offset(x: isFanned ? -Self.fanOffset : 0)
            card(fill: Theme.muted)
                .rotationEffect(.degrees(isFanned ? Self.fanAngle : 0))
                .offset(x: isFanned ? Self.fanOffset : 0)
            card(fill: Theme.card)
                .overlay { plus }
        }
        .frame(width: Self.frameSize.width, height: Self.frameSize.height)
        .accessibilityHidden(true)
        .task {
            guard !reduceMotion else { isFanned = true; return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { isFanned = true }
        }
    }

    private func card(fill: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        return shape.fill(fill)
            .overlay(shape.strokeBorder(Theme.controlBorder, lineWidth: 1))
            .frame(width: Self.cardWidth, height: Self.cardHeight)
            .shadow(color: Theme.cardShadow, radius: 4, y: 2)
    }

    private var plus: some View {
        ZStack {
            Capsule().frame(width: Self.plusLength, height: Self.plusThickness)
            Capsule().frame(width: Self.plusThickness, height: Self.plusLength)
        }
        .foregroundStyle(Theme.mutedForeground)
    }
}

#Preview("Photo stack") {
    EmptyStateView(illustration: .photoStack, title: "No Fit-Checks yet",
                   message: "Follow people to fill your feed.", actionTitle: "Find friends") {}
        .padding()
        .background(Theme.background)
}

#Preview {
    EmptyStateView(icon: "tshirt", title: "No fits yet", message: "Post your first look.", actionTitle: "Post a fit") {}
        .padding()
        .background(Theme.background)
}
