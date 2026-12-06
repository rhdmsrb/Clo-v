import Foundation

/// A person picked from search results, kept so Recent can show and reopen them.
struct RecentPerson: Equatable, Hashable, Codable {
    let id: UUID
    let nickname: String?
    let accountCode: String
    let avatarUrl: String?

    init(id: UUID, nickname: String?, accountCode: String, avatarUrl: String?) {
        self.id = id
        self.nickname = nickname
        self.accountCode = accountCode
        self.avatarUrl = avatarUrl
    }

    init(_ person: AuthorInfoWithId) {
        self.init(id: person.id, nickname: person.nickname, accountCode: person.accountCode, avatarUrl: person.avatarUrl)
    }

    var asAuthor: AuthorInfoWithId {
        AuthorInfoWithId(id: id, nickname: nickname, accountCode: accountCode, avatarUrl: avatarUrl)
    }
}

/// The user's last few searches, words and people, newest first. A value type:
/// every change returns a new list, so it is trivial to test and safe to hold in `@State`.
struct RecentSearches: Equatable, Codable {
    enum Entry: Equatable, Hashable, Codable, Identifiable {
        case term(String)
        case person(RecentPerson)

        var id: String {
            switch self {
            case .term(let term): "term:\(term.lowercased())"
            case .person(let person): "person:\(person.id.uuidString)"
            }
        }
    }

    static let limit = 10
    private static let minimumLength = 2

    private(set) var entries: [Entry]

    /// Just the search words, in order.
    var terms: [String] {
        entries.compactMap { if case .term(let term) = $0 { term } else { nil } }
    }

    init(entries: [Entry] = []) {
        self.entries = Array(entries.prefix(Self.limit))
    }

    /// Puts `raw` first, dropping an earlier copy (ignoring case). Blank or
    /// one-character terms are ignored.
    func adding(_ raw: String) -> RecentSearches {
        let term = SearchTerm.sanitized(raw)
        guard term.count >= Self.minimumLength else { return self }
        return adding(.term(term))
    }

    /// Puts `person` first, dropping an earlier entry for the same account.
    func adding(person: RecentPerson) -> RecentSearches {
        adding(.person(person))
    }

    func removing(_ raw: String) -> RecentSearches {
        removing(.term(raw))
    }

    func removing(_ entry: Entry) -> RecentSearches {
        RecentSearches(entries: entries.filter { $0.id != entry.id })
    }

    func cleared() -> RecentSearches { RecentSearches() }

    private func adding(_ entry: Entry) -> RecentSearches {
        RecentSearches(entries: [entry] + entries.filter { $0.id != entry.id })
    }

    // MARK: - Codable (reads the older words-only format too)

    private enum CodingKeys: String, CodingKey { case entries, terms }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let entries = try container.decodeIfPresent([Entry].self, forKey: .entries) {
            self.init(entries: entries)
        } else {
            let terms = try container.decodeIfPresent([String].self, forKey: .terms) ?? []
            self.init(entries: terms.map(Entry.term))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entries, forKey: .entries)
    }
}

/// Persists `RecentSearches` per signed-in user, so a shared device never
/// shows one person's searches to another. Cleared on sign-out.
struct RecentSearchStore {
    var defaults: UserDefaults = .standard

    func key(for userId: UUID) -> String { "clov.recentSearches.v1.\(userId.uuidString)" }

    func load(for userId: UUID) -> RecentSearches {
        guard let data = defaults.data(forKey: key(for: userId)) else { return RecentSearches() }
        do {
            return try JSONDecoder().decode(RecentSearches.self, from: data)
        } catch {
            Log.app.error("Reading recent searches failed: \(error.localizedDescription)")
            return RecentSearches()
        }
    }

    func save(_ searches: RecentSearches, for userId: UUID) {
        do {
            defaults.set(try JSONEncoder().encode(searches), forKey: key(for: userId))
        } catch {
            Log.app.error("Saving recent searches failed: \(error.localizedDescription)")
        }
    }

    func clear(for userId: UUID) {
        defaults.removeObject(forKey: key(for: userId))
    }
}
