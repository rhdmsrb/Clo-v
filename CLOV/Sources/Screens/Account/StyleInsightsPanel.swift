import SwiftUI

/// The Insights card the Analytics button opens on the Profile: votes on your looks,
/// your top look, what wins for you and your own voting, for 7 days, 30 days or all time.
@MainActor
struct StyleInsightsPanel: View {
    let onOpenLook: (UUID) -> Void
    @EnvironmentObject private var appState: AppState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var range: InsightsRange = .week
    /// Kept per range, so switching back shows the last result at once while it refreshes.
    @State private var loaded: [InsightsRange: StyleInsights] = [:]
    @State private var isLoading = true
    @State private var error: String?
    /// The range whose data was last on screen, shown (dimmed) while a new range loads
    /// so the card keeps its size instead of collapsing to a spinner.
    @State private var lastShownRange: InsightsRange?

    private static let pickerWidth: CGFloat = 168
    private static let staleOpacity: Double = 0.5

    private var displayed: StyleInsights? { loaded[range] ?? lastShownRange.flatMap { loaded[$0] } }
    private var isShowingStale: Bool { loaded[range] == nil && displayed != nil }

    private struct LoadKey: Equatable {
        let revision: Int
        let range: InsightsRange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(16)
            AsyncStateView(isLoading: isLoading, error: error, topPadding: 0,
                           hasLoaded: displayed != nil, retry: { await load(range) }) {
                if let insights = displayed {
                    StyleInsightsSections(insights: insights, onOpenLook: onOpenLook)
                        .padding([.horizontal, .bottom], 16)
                        .opacity(isShowingStale ? Self.staleOpacity : 1)
                        // Numbers roll and bars morph between ranges.
                        .motionSafeAnimation(Theme.snap, value: insights.range)
                }
            }
            .padding(.bottom, displayed == nil ? 16 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .strokeBorder(Theme.line.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .padding(.top, 4)
        .revisionTask(LoadKey(revision: appState.contentRevision, range: range)) { await load(range) }
    }

    private var header: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            Text("Insights")
                .font(Theme.displayFont)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            rangePicker
        }
    }

    private var rangePicker: some View {
        Picker("Period", selection: $range) {
            ForEach(InsightsRange.allCases) { option in
                Text(option.rawValue)
                    .accessibilityLabel(option.spokenName)
                    .tag(option)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : Self.pickerWidth)
        .accessibilityIdentifier("profile.analytics.range")
        .onChange(of: range) { Haptics.selection() }
    }

    private func load(_ requested: InsightsRange) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let insights = try await API.fetchStyleInsights(userId: appState.userId, range: requested)
            loaded = loaded.merging([requested: insights]) { _, new in new }
            lastShownRange = requested
        } catch is CancellationError {
            return
        } catch {
            Log.app.error("Loading insights failed: \(error.localizedDescription)")
            self.error = "Couldn’t load your insights. Please try again."
        }
    }
}
