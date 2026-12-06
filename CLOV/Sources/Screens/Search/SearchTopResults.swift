import Foundation

/// The tabs shown while typing a search.
enum SearchResultsTab: String, CaseIterable, Identifiable {
    case top, people, tags, looks

    var id: String { rawValue }
    var title: String {
        switch self {
        case .top: "Top"
        case .people: "People"
        case .tags: "Tags"
        case .looks: "Looks"
        }
    }
}

/// One row on the Top tab.
enum SearchTopItem: Identifiable, Equatable {
    case person(AuthorInfoWithId)
    case tag(TagCount)

    var id: String {
        switch self {
        case .person(let person): "person:\(person.id.uuidString)"
        case .tag(let tag): "tag:\(tag.tag)"
        }
    }

    static func == (lhs: SearchTopItem, rhs: SearchTopItem) -> Bool { lhs.id == rhs.id }
}

/// Mixes people and tags for the Top tab: exact matches first (a person whose
/// nickname or CLO·V ID is the search, or the tag itself), then people and tags
/// alternating in their own order, capped at `limit`.
enum SearchTopResults {
    static let limit = 8

    static func mix(term: String, people: [AuthorInfoWithId], tags: [TagCount], limit: Int = limit) -> [SearchTopItem] {
        let wanted = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isExactPerson: (AuthorInfoWithId) -> Bool = {
            $0.nickname?.lowercased() == wanted || $0.accountCode.lowercased() == wanted
        }
        let exact = people.filter(isExactPerson).map(SearchTopItem.person)
            + tags.filter { $0.tag.lowercased() == wanted }.map(SearchTopItem.tag)
        let restPeople = people.filter { !isExactPerson($0) }.map(SearchTopItem.person)
        let restTags = tags.filter { $0.tag.lowercased() != wanted }.map(SearchTopItem.tag)
        let alternating = (0..<max(restPeople.count, restTags.count)).flatMap { index in
            [restPeople[safe: index], restTags[safe: index]].compactMap { $0 }
        }
        return Array((exact + alternating).prefix(limit))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
