import SwiftUI

/// Results while a search is typed: Top / People / Tags / Looks tabs. People and
/// tags load here (debounced, and a slow older answer never replaces a newer one);
/// the looks grid comes from the parent, which owns its paging.
struct SearchResultsView<Looks: View>: View {
    let term: String
    let userId: UUID
    @Binding var tab: SearchResultsTab
    let onSelectPerson: (AuthorInfoWithId) -> Void
    let onSelectTag: (TagCount) -> Void
    /// Opens a look from the Popular right now grid under empty People or Tags results.
    let onOpenLook: (FeedItemDTO) -> Void
    @ViewBuilder let looks: () -> Looks

    @State private var people: [AuthorInfoWithId] = []
    @State private var tags: [TagCount] = []
    /// The term `people` and `tags` belong to.
    @State private var loadedTerm: String?
    @State private var error: String?


    private var isLoading: Bool { loadedTerm != term && error == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            tabBar
            content
        }
        .task(id: term) { await loadPeopleAndTags() }
    }

    // MARK: - Tabs

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(SearchResultsTab.allCases) { option in
                Button { tab = option } label: {
                    VStack(spacing: Spacing.xs) {
                        Text(option.title)
                            .font(tab == option ? Theme.bodyEmphasis : Theme.body)
                            .foregroundStyle(tab == option ? Theme.ink : Theme.mutedForeground)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Rectangle()
                            .fill(tab == option ? Theme.ink : Color.clear)
                            .frame(height: 1.5)
                    }
                    .frame(maxWidth: .infinity, minHeight: Theme.minTapSize)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == option ? [.isSelected] : [])
                .accessibilityIdentifier("search.tab.\(option.rawValue)")
            }
        }
        .overlay(alignment: .bottom) { Divider() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .top:
            rows(SearchTopResults.mix(term: term, people: people, tags: tags), emptyText: nil)
            looks()
        case .people:
            rows(people.map(SearchTopItem.person), emptyText: "No people match “\(term)”.")
            if isEmptyAfterLoading(people) { PopularRightNowSection(onOpen: onOpenLook) }
        case .tags:
            rows(tags.map(SearchTopItem.tag), emptyText: "No tags match “\(term)”.")
            if isEmptyAfterLoading(tags) { PopularRightNowSection(onOpen: onOpenLook) }
        case .looks:
            looks()
        }
    }

    private func isEmptyAfterLoading<T>(_ items: [T]) -> Bool {
        items.isEmpty && !isLoading && error == nil
    }

    // MARK: - Rows

    @ViewBuilder
    private func rows(_ items: [SearchTopItem], emptyText: String?) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let error {
                errorRow(error)
            } else if isLoading && items.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, Spacing.m)
                    .accessibilityLabel("Searching")
            } else if items.isEmpty, let emptyText {
                Text(emptyText)
                    .font(Theme.body)
                    .foregroundStyle(Theme.mutedForeground)
                    .padding(.vertical, Spacing.m)
                    .accessibilityIdentifier("search.results.empty")
            }
            ForEach(items) { item in row(item) }
        }
        .padding(.horizontal, SearchResultsLayout.pagePadding)
    }

    @ViewBuilder
    private func row(_ item: SearchTopItem) -> some View {
        switch item {
        case .person(let person):
            Button { onSelectPerson(person) } label: {
                HStack(spacing: Spacing.m) {
                    AvatarView(url: person.avatarUrl, nickname: person.nickname, size: SearchResultsLayout.rowIconSize)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.nickname ?? person.accountCode)
                            .font(Theme.bodyEmphasis).foregroundStyle(Theme.ink).lineLimit(1)
                        Text("@\(person.accountCode)")
                            .font(Theme.font(.footnote)).foregroundStyle(Theme.mutedForeground).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens their profile")
            .accessibilityIdentifier("search.person_\(person.accountCode)")
        case .tag(let tag):
            Button { onSelectTag(tag) } label: {
                HStack(spacing: Spacing.m) {
                    Image(systemName: "number")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.ink)
                        .frame(width: SearchResultsLayout.rowIconSize, height: SearchResultsLayout.rowIconSize)
                        .overlay(Circle().stroke(Theme.controlBorder, lineWidth: 1))
                        .accessibilityHidden(true)
                    Text(TagCountText.label(for: tag))
                        .font(Theme.body).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(TagCountText.label(for: tag))
            .accessibilityHint("Shows looks with this tag")
            .accessibilityIdentifier("search.tag_\(tag.tag)")
        }
    }

    private func errorRow(_ message: String) -> some View {
        HStack(spacing: 10) {
            Text(message).font(Theme.body).foregroundStyle(Theme.mutedForeground)
            Spacer(minLength: 0)
            Button("Retry") { Task { await loadPeopleAndTags(debounced: false) } }
                .font(Theme.body.weight(.semibold))
                .frame(minHeight: Theme.minTapSize)
        }
    }

    // MARK: - Loading

    @MainActor
    private func loadPeopleAndTags(debounced: Bool = true) async {
        let requested = term
        error = nil
        guard !requested.isEmpty else { return }
        if debounced {
            try? await Task.sleep(for: SearchResultsLayout.debounce)
            guard !Task.isCancelled else { return }
        }
        do {
            async let foundPeople = API.searchPeople(query: requested, excluding: userId)
            async let foundTags = API.searchTags(query: requested)
            let (newPeople, newTags) = try await (foundPeople, foundTags)
            // A newer term started while this one was in flight: drop the old answer.
            guard requested == term, !Task.isCancelled else { return }
            people = newPeople
            tags = newTags
            loadedTerm = requested
        } catch is CancellationError {
            return
        } catch {
            guard requested == term else { return }
            Log.app.error("Search people/tags failed: \(error.localizedDescription)")
            self.error = "Couldn’t load people and tags."
        }
    }
}

/// Constants for `SearchResultsView` (a generic type can't hold static stored properties).
private enum SearchResultsLayout {
    static let debounce: Duration = .milliseconds(300)
    static let pagePadding: CGFloat = 16
    static let rowIconSize: CGFloat = 44
}

/// "Work · 128 looks"; just the name when the count isn't known.
enum TagCountText {
    static func label(for tag: TagCount) -> String {
        let name = SearchVocabulary.displayName(for: tag.tag)
        switch tag.lookCount {
        case 0: return name
        case 1: return "\(name) · 1 look"
        default: return "\(name) · \(tag.lookCount) looks"
        }
    }
}
