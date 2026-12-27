import Foundation

/// A tag or occasion with how many visible looks carry it.
struct TagCount: Decodable, Hashable, Identifiable {
    let tag: String
    let lookCount: Int

    var id: String { tag }
}

/// Search treats occasions and style tags as one vocabulary. Tags are stored in
/// lowercase; this restores the display spelling for the known ones.
enum SearchVocabulary {
    /// The occasions and style tags the create flow offers, in that order.
    static let known: [String] = CreateWizardModel.occasionOptions + CreateWizardModel.tagVocabulary

    /// "smart casual" -> "Smart casual"; tags people typed themselves stay as stored.
    static func displayName(for tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        return known.first { $0.caseInsensitiveCompare(trimmed) == .orderedSame } ?? trimmed
    }

    /// Chips to show when trending counts aren't available.
    static var fallbackTrending: [TagCount] {
        known.map { TagCount(tag: $0.lowercased(), lookCount: 0) }
    }
}
