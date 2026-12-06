import SwiftUI

/// What Search shows while the field is active and empty: the user's recent
/// searches (people and words, each removable, plus Clear all) and trending tags.
struct SearchFocusedPanel: View {
    let recents: RecentSearches
    let trending: [TagCount]
    let onSelectTerm: (String) -> Void
    let onSelectPerson: (RecentPerson) -> Void
    let onSelectTag: (String) -> Void
    let onRemove: (RecentSearches.Entry) -> Void
    let onClearAll: () -> Void

    private static let rowIconSize: CGFloat = 44
    private static let headerTracking: CGFloat = 1.1

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            if !recents.entries.isEmpty { recentSection }
            if !trending.isEmpty { trendingSection }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search.focusedPanel")
    }

    // MARK: - Recent

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                sectionTitle("Recent")
                Spacer()
                Button("Clear all", action: onClearAll)
                    .font(Theme.label)
                    .foregroundStyle(Theme.accentDeep)
                    .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Clear all recent searches")
                    .accessibilityIdentifier("search.clearRecents")
            }
            ForEach(recents.entries) { entry in
                recentRow(entry)
            }
        }
    }

    private func recentRow(_ entry: RecentSearches.Entry) -> some View {
        HStack(spacing: Spacing.m) {
            Button { select(entry) } label: {
                HStack(spacing: Spacing.m) {
                    leadingIcon(entry)
                    rowText(entry)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("recent_\(identifierName(entry))")
            Button { onRemove(entry) } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.mutedForeground)
                    .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(title(entry)) from recent searches")
            .accessibilityIdentifier("recent.remove_\(identifierName(entry))")
        }
    }

    @ViewBuilder
    private func leadingIcon(_ entry: RecentSearches.Entry) -> some View {
        switch entry {
        case .term:
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.ink)
                .frame(width: Self.rowIconSize, height: Self.rowIconSize)
                .background(Theme.muted, in: Circle())
                .accessibilityHidden(true)
        case .person(let person):
            AvatarView(url: person.avatarUrl, nickname: person.nickname, size: Self.rowIconSize)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func rowText(_ entry: RecentSearches.Entry) -> some View {
        switch entry {
        case .term(let term):
            Text(term)
                .font(Theme.body)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
        case .person(let person):
            VStack(alignment: .leading, spacing: 2) {
                Text(person.nickname ?? person.accountCode)
                    .font(Theme.bodyEmphasis)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text("@\(person.accountCode)")
                    .font(Theme.font(.footnote))
                    .foregroundStyle(Theme.mutedForeground)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Trending

    private var trendingSection: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            sectionTitle("Trending now")
            FlowLayout(spacing: Spacing.s) {
                ForEach(trending) { item in
                    let name = SearchVocabulary.displayName(for: item.tag)
                    Button { onSelectTag(item.tag) } label: {
                        Text(name)
                    }
                    .buttonStyle(ChipButtonStyle(isSelected: false, font: Theme.label, horizontalPadding: 14))
                    .accessibilityLabel(name)
                    .accessibilityHint("Searches looks tagged \(name)")
                    .accessibilityIdentifier("trending_\(item.tag)")
                }
            }
        }
    }

    // MARK: - Helpers

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(Theme.bodyEmphasis)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func select(_ entry: RecentSearches.Entry) {
        switch entry {
        case .term(let term): onSelectTerm(term)
        case .person(let person): onSelectPerson(person)
        }
    }

    private func title(_ entry: RecentSearches.Entry) -> String {
        switch entry {
        case .term(let term): term
        case .person(let person): person.nickname ?? person.accountCode
        }
    }

    private func identifierName(_ entry: RecentSearches.Entry) -> String {
        switch entry {
        case .term(let term): term
        case .person(let person): person.accountCode
        }
    }
}
