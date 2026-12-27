import Foundation
import Testing
@testable import CLOV

@Suite("Profile Insights calculator")
struct StyleInsightsCalculatorTests {
    private typealias Calc = StyleInsightsCalculator
    private typealias Input = StyleInsightsInput

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        calendar.firstWeekday = 2
        return calendar
    }()
    /// A fixed moment in December 2026.
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private let post = UUID()
    private let left = UUID()
    private let right = UUID()

    private func daysAgo(_ days: Int, hour: Int = 12) -> Date {
        let day = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(byAdding: .hour, value: hour, to: day) ?? day
    }

    private func vote(_ photo: UUID, daysAgo days: Int, post postId: UUID? = nil) -> Input.ReceivedVote {
        .init(fitCheckId: postId ?? post, photoId: photo, createdAt: daysAgo(days))
    }

    private var photos: [Input.Photo] {
        [.init(id: left, fitCheckId: post, position: 1, imageUrl: "left.jpg"),
         .init(id: right, fitCheckId: post, position: 2, imageUrl: "right.jpg")]
    }

    private func make(_ range: InsightsRange = .week, received: [Input.ReceivedVote] = [],
                      posts: [Input.Post]? = nil, photos: [Input.Photo]? = nil,
                      cast: [Date] = []) -> StyleInsights {
        Calc.make(range: range, now: now, calendar: calendar, received: received,
                  posts: posts ?? [.init(id: post, caption: "Date night", occasion: "Casual")],
                  photos: photos ?? self.photos, castDates: cast)
    }

    // MARK: - Votes and change

    @Test("Counts only the votes inside the range")
    func countsVotesInRange() {
        let insights = make(received: [vote(left, daysAgo: 0), vote(left, daysAgo: 6), vote(left, daysAgo: 7)])
        #expect(insights.votesReceived == 2)
    }

    @Test("Compares with the previous period of the same length")
    func changeAgainstPreviousPeriod() {
        let current = (0..<6).map { vote(left, daysAgo: $0) }
        let previous = (7..<12).map { vote(left, daysAgo: $0) }
        #expect(make(received: current + previous).changePercent == 20)
    }

    @Test("Shows no change without earlier votes, and none for All")
    func noChangeWithoutBaseline() {
        #expect(make(received: [vote(left, daysAgo: 1)]).changePercent == nil)
        #expect(make(.all, received: [vote(left, daysAgo: 1), vote(left, daysAgo: 9)]).changePercent == nil)
    }

    @Test("A drop reads as a negative change")
    func negativeChange() {
        let insights = make(received: [vote(left, daysAgo: 1), vote(left, daysAgo: 8), vote(left, daysAgo: 9)])
        #expect(insights.changePercent == -50)
    }

    // MARK: - Bars

    @Test("7D has seven daily bars ending today")
    func weeklyBars() {
        let insights = make(received: [vote(left, daysAgo: 0), vote(left, daysAgo: 0), vote(left, daysAgo: 6)])
        #expect(insights.bars.map(\.count) == [1, 0, 0, 0, 0, 0, 2])
        #expect(insights.bars.last?.start == calendar.startOfDay(for: now))
    }

    @Test("30D has thirty bars and All has twelve weekly bars")
    func barCounts() {
        #expect(make(.month).bars.count == 30)
        let all = make(.all, received: [vote(left, daysAgo: 0), vote(left, daysAgo: 100)])
        #expect(all.bars.count == Calc.allTimeWeekCount)
        #expect(all.bars.last?.count == 1)
        #expect(all.votesReceived == 2)
    }

    // MARK: - Top look

    @Test("The top look is the post with the most votes, with its favourite photo's share")
    func topLook() throws {
        let other = UUID()
        let otherPhoto = UUID()
        let received = [vote(left, daysAgo: 0), vote(left, daysAgo: 1), vote(right, daysAgo: 2),
                        vote(otherPhoto, daysAgo: 0, post: other)]
        let insights = make(received: received,
                            photos: photos + [.init(id: otherPhoto, fitCheckId: other, position: 1, imageUrl: "o.jpg")])
        let look = try #require(insights.topLook)
        #expect(look.fitCheckId == post)
        #expect(look.title == "Date night")
        #expect(look.photoURL == "left.jpg")
        #expect(look.sharePercent == 67)
        #expect(look.pickSummary == "67% picked the left outfit")
    }

    @Test("A tie between photos goes to the earlier one")
    func topLookPhotoTie() {
        let look = make(received: [vote(right, daysAgo: 0), vote(left, daysAgo: 1)]).topLook
        #expect(look?.photoPosition == 1)
        #expect(look?.sharePercent == 50)
    }

    @Test("Names outfits by number when a look has more than two photos")
    func outfitNumberNaming() {
        let look = StyleInsights.TopLook(fitCheckId: post, title: "x", photoURL: "", photoPosition: 3,
                                         photoCount: 4, sharePercent: 40)
        #expect(look.pickSummary == "40% picked outfit 3")
    }

    @Test("Falls back to the occasion, then to Untitled look, for the title")
    func titleFallbacks() {
        #expect(Calc.title(for: .init(id: post, caption: "  ", occasion: "Work, Date")) == "Work")
        #expect(Calc.title(for: .init(id: post, caption: nil, occasion: nil)) == Calc.untitledLook)
    }

    @Test("No votes means no top look")
    func noTopLook() {
        #expect(make().topLook == nil)
    }

    // MARK: - What wins

    @Test("Occasions are ranked by votes, with their share of all votes in the range")
    func occasionVotes() {
        let street = UUID()
        let streetPhoto = UUID()
        let other = UUID()
        let otherPhoto = UUID()
        let received = [vote(left, daysAgo: 0), vote(left, daysAgo: 0), vote(right, daysAgo: 0),
                        vote(streetPhoto, daysAgo: 0, post: street), vote(streetPhoto, daysAgo: 0, post: street),
                        vote(otherPhoto, daysAgo: 0, post: other)]
        let posts: [Input.Post] = [.init(id: post, caption: nil, occasion: "Casual"),
                                   .init(id: street, caption: nil, occasion: "streetwear, casual"),
                                   .init(id: other, caption: nil, occasion: nil)]
        let entries = make(received: received, posts: posts).occasionVotes
        #expect(entries.map(\.occasion) == ["Casual", "streetwear"])
        #expect(entries.map(\.voteCount) == [5, 2])
        #expect(entries.map(\.percent) == [83, 33])
    }

    @Test("Keeps only the three busiest occasions and skips looks without votes")
    func occasionLimit() {
        let names = ["Work", "Date", "Brunch", "Travel"]
        let ids = names.map { _ in UUID() }
        let photoIds = names.map { _ in UUID() }
        let received = ids.indices.flatMap { index in
            (0...index).map { _ in vote(photoIds[index], daysAgo: 0, post: ids[index]) }
        }
        let posts = ids.indices.map { Input.Post(id: ids[$0], caption: nil, occasion: names[$0]) }
            + [.init(id: UUID(), caption: nil, occasion: "Gym")]
        let entries = make(received: received, posts: posts).occasionVotes
        #expect(entries.map(\.occasion) == ["Travel", "Brunch", "Date"])
    }

    @Test("No votes means no occasions")
    func noOccasions() {
        #expect(make().occasionVotes.isEmpty)
    }

    // MARK: - Your voting

    @Test("Dots cover the last seven days and the streak counts back from today")
    func votingDotsAndStreak() {
        let cast = [daysAgo(0), daysAgo(1), daysAgo(2), daysAgo(5), daysAgo(20)]
        let insights = make(cast: cast)
        #expect(insights.votingDays == [false, true, false, false, true, true, true])
        #expect(insights.votingStreak == 3)
        #expect(insights.votesCast == 4)
    }

    @Test("Before today's first vote the streak still counts from yesterday")
    func streakFromYesterday() {
        #expect(Calc.votingStreak([daysAgo(1), daysAgo(2)], now: now, calendar: calendar) == 2)
        #expect(Calc.votingStreak([daysAgo(2)], now: now, calendar: calendar) == 0)
    }

    // MARK: - Query windows

    @Test("Fetch windows reach back one extra period for votes and 60 days for the streak")
    func fetchWindows() {
        let start = Calc.rangeStart(.week, now: now, calendar: calendar)
        #expect(start == calendar.startOfDay(for: daysAgo(6)))
        #expect(Calc.receivedSince(.week, now: now, calendar: calendar) == calendar.startOfDay(for: daysAgo(13)))
        #expect(Calc.castSince(.week, now: now, calendar: calendar) == calendar.startOfDay(for: daysAgo(60)))
        #expect(Calc.receivedSince(.all, now: now, calendar: calendar) == nil)
    }
}
