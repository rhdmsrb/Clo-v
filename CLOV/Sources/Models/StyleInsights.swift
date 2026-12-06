import Foundation

/// The period the profile Insights panel covers.
enum InsightsRange: String, CaseIterable, Identifiable {
    case week = "7D"
    case month = "30D"
    case all = "All"

    var id: Self { self }

    /// Days covered, or nil for all time.
    var days: Int? {
        switch self {
        case .week: 7
        case .month: 30
        case .all: nil
        }
    }

    /// Spoken name for the segment, and the caption under the bars.
    var spokenName: String {
        switch self {
        case .week: "Last 7 days"
        case .month: "Last 30 days"
        case .all: "All time"
        }
    }

    /// How the change line names the previous period.
    var comparisonName: String? {
        switch self {
        case .week: "last week"
        case .month: "the 30 days before"
        case .all: nil
        }
    }
}

/// What the Insights panel shows for one range.
struct StyleInsights: Equatable {
    struct Bar: Equatable, Identifiable {
        /// Start of the day (7D, 30D) or week (All) the bar counts.
        let start: Date
        let count: Int
        var id: Date { start }
    }

    struct TopLook: Equatable {
        let fitCheckId: UUID
        let title: String
        let photoURL: String
        /// 1-based position of the most picked photo.
        let photoPosition: Int
        let photoCount: Int
        let sharePercent: Int

        /// e.g. "68% picked the left outfit".
        var pickSummary: String {
            "\(sharePercent)% picked \(outfitName)"
        }

        private var outfitName: String {
            guard photoCount == 2 else { return "outfit \(photoPosition)" }
            return photoPosition == 1 ? "the left outfit" : "the right outfit"
        }

        func withPhotoURL(_ url: String) -> TopLook {
            TopLook(fitCheckId: fitCheckId, title: title, photoURL: url, photoPosition: photoPosition,
                    photoCount: photoCount, sharePercent: sharePercent)
        }
    }

    /// Votes on looks posted for one occasion, and their share of all votes in the range.
    /// A look with several occasions counts toward each, so shares can add up past 100%.
    struct OccasionVotes: Equatable, Identifiable {
        let occasion: String
        let voteCount: Int
        let percent: Int
        var id: String { occasion }
    }

    let range: InsightsRange
    let votesReceived: Int
    /// Percent change against the previous period; nil for All or with no earlier votes.
    let changePercent: Int?
    let bars: [Bar]
    let topLook: TopLook?
    let occasionVotes: [OccasionVotes]
    /// The last seven days, oldest first: whether the user voted that day.
    let votingDays: [Bool]
    let votingStreak: Int
    let votesCast: Int

    func withTopLook(_ look: TopLook?) -> StyleInsights {
        StyleInsights(range: range, votesReceived: votesReceived, changePercent: changePercent, bars: bars,
                      topLook: look, occasionVotes: occasionVotes, votingDays: votingDays,
                      votingStreak: votingStreak, votesCast: votesCast)
    }
}

/// Raw rows the calculator works from.
enum StyleInsightsInput {
    struct ReceivedVote: Equatable {
        let fitCheckId: UUID
        let photoId: UUID
        let createdAt: Date
    }

    struct Post: Equatable {
        let id: UUID
        let caption: String?
        let occasion: String?
    }

    struct Photo: Equatable {
        let id: UUID
        let fitCheckId: UUID
        let position: Int
        let imageUrl: String
    }
}
