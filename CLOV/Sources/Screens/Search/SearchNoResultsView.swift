import SwiftUI

/// Wording and suggestion picking for the Explore empty state, unit tested.
enum SearchNoResults {
    static let maxAlternatives = 5

    static func headline(term: String) -> String {
        "No results for “\(term)”"
    }

    static let message = "Try another word, or browse something close."

    /// Search ideas other than the one that just came back empty, in their original order.
    static func alternatives(for term: String, from ideas: [String]) -> [String] {
        let current = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Array(ideas.filter { $0.lowercased() != current }.prefix(maxAlternatives))
    }
}

/// Shown when a search on Explore finds nothing: a serif headline naming the
/// search, then "Try instead" chips that run a new search.
struct SearchNoResultsView: View {
    let term: String
    let ideas: [String]
    let onSearch: (String) -> Void

    private static let sectionGap: CGFloat = 22
    private static let chipTracking: CGFloat = 1.1

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(SearchNoResults.headline(term: term))
                .font(Theme.font(.title2, weight: .semibold))
                .fontDesign(.serif)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("search.noResults.headline")
            Text(SearchNoResults.message)
                .font(Theme.font(.subheadline))
                .foregroundStyle(Theme.mutedForeground)
            alternatives
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Spacing.l)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search.noResults")
    }

    @ViewBuilder
    private var alternatives: some View {
        let picks = SearchNoResults.alternatives(for: term, from: ideas)
        if !picks.isEmpty {
            Text("TRY INSTEAD")
                .font(Theme.micro).tracking(Self.chipTracking)
                .foregroundStyle(Theme.mutedForeground)
                .padding(.top, Self.sectionGap)
                .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: Spacing.s) {
                ForEach(picks, id: \.self) { idea in
                    Button { onSearch(idea) } label: {
                        Label(idea, systemImage: "magnifyingglass")
                    }
                    .buttonStyle(ChipButtonStyle(isSelected: false, font: Theme.label,
                                                 unselectedFill: Theme.accentTint, horizontalPadding: 14))
                    .accessibilityLabel("Search \(idea)")
                    .accessibilityIdentifier("search.noResults.suggestion_\(idea)")
                }
            }
        }
    }
}

#Preview("Search no results") {
    SearchNoResultsView(term: "wedding guest",
                        ideas: ["Wedding guest", "Date night", "Brunch", "Interview", "Travel fit", "Streetwear"],
                        onSearch: { _ in })
        .padding(20)
}
