import Foundation

/// Turns raw vote and post rows into `StyleInsights`. Pure, so it can be tested without a server.
enum StyleInsightsCalculator {
    typealias Input = StyleInsightsInput

    /// Days of dots in "Your voting", whatever the range.
    static let votingDayCount = 7
    /// Weekly bars shown for All.
    static let allTimeWeekCount = 12
    static let maxOccasions = 3
    /// How far back the voting streak looks when the range is shorter.
    static let streakHistoryDays = 60
    static let untitledLook = "Untitled look"

    // MARK: - Query windows

    /// First instant the range counts, or nil for all time.
    static func rangeStart(_ range: InsightsRange, now: Date, calendar: Calendar) -> Date? {
        guard let days = range.days else { return nil }
        return calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now))
    }

    /// Earliest received vote needed: the start of the previous period, for the change line.
    static func receivedSince(_ range: InsightsRange, now: Date, calendar: Calendar) -> Date? {
        guard let days = range.days, let start = rangeStart(range, now: now, calendar: calendar) else { return nil }
        return calendar.date(byAdding: .day, value: -days, to: start)
    }

    /// Earliest cast vote needed: enough history for the streak.
    static func castSince(_ range: InsightsRange, now: Date, calendar: Calendar) -> Date? {
        guard let start = rangeStart(range, now: now, calendar: calendar) else { return nil }
        let history = calendar.date(byAdding: .day, value: -streakHistoryDays, to: calendar.startOfDay(for: now)) ?? start
        return min(start, history)
    }

    // MARK: - Report

    static func make(range: InsightsRange, now: Date = .now, calendar: Calendar = .current,
                     received: [Input.ReceivedVote], posts: [Input.Post], photos: [Input.Photo],
                     castDates: [Date]) -> StyleInsights {
        let start = rangeStart(range, now: now, calendar: calendar)
        let isInRange: (Date) -> Bool = { date in start.map { date >= $0 } ?? true }
        let inRange = received.filter { isInRange($0.createdAt) }
        return StyleInsights(
            range: range,
            votesReceived: inRange.count,
            changePercent: changePercent(current: inRange.count, received: received, range: range,
                                         start: start, calendar: calendar),
            bars: bars(for: inRange.map(\.createdAt), range: range, now: now, calendar: calendar),
            topLook: topLook(votes: inRange, posts: posts, photos: photos),
            occasionVotes: occasionVotes(votes: inRange, posts: posts),
            votingDays: votingDays(castDates, now: now, calendar: calendar),
            votingStreak: votingStreak(castDates, now: now, calendar: calendar),
            votesCast: castDates.filter(isInRange).count
        )
    }

    static func changePercent(current: Int, received: [Input.ReceivedVote], range: InsightsRange,
                              start: Date?, calendar: Calendar) -> Int? {
        guard let days = range.days, let start,
              let priorStart = calendar.date(byAdding: .day, value: -days, to: start) else { return nil }
        let prior = received.filter { $0.createdAt >= priorStart && $0.createdAt < start }.count
        guard prior > 0 else { return nil }
        return Int((Double(current - prior) / Double(prior) * 100).rounded())
    }

    /// Daily bars for 7D and 30D, weekly bars for All; oldest first.
    static func bars(for dates: [Date], range: InsightsRange, now: Date, calendar: Calendar) -> [StyleInsights.Bar] {
        let today = calendar.startOfDay(for: now)
        if let days = range.days {
            let counts = Dictionary(grouping: dates, by: calendar.startOfDay(for:)).mapValues(\.count)
            return (0..<days).reversed()
                .compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
                .map { StyleInsights.Bar(start: $0, count: counts[$0] ?? 0) }
        }
        let weekStart: (Date) -> Date = { calendar.dateInterval(of: .weekOfYear, for: $0)?.start ?? $0 }
        let counts = Dictionary(grouping: dates, by: weekStart).mapValues(\.count)
        let thisWeek = weekStart(now)
        return (0..<allTimeWeekCount).reversed()
            .compactMap { calendar.date(byAdding: .weekOfYear, value: -$0, to: thisWeek) }
            .map { StyleInsights.Bar(start: $0, count: counts[$0] ?? 0) }
    }

    // MARK: - Looks

    /// The post with the most votes in the range (the newer vote breaks a tie) and its most picked photo.
    static func topLook(votes: [Input.ReceivedVote], posts: [Input.Post], photos: [Input.Photo]) -> StyleInsights.TopLook? {
        let byPost = Dictionary(grouping: votes, by: \.fitCheckId)
        let best = byPost.max { lhs, rhs in
            guard lhs.value.count == rhs.value.count else { return lhs.value.count < rhs.value.count }
            return latest(lhs.value) < latest(rhs.value)
        }
        guard let (postId, postVotes) = best else { return nil }
        let postPhotos = photos.filter { $0.fitCheckId == postId }
        guard let (winner, winnerVotes) = mostPicked(postVotes, photos: postPhotos) else { return nil }
        return StyleInsights.TopLook(
            fitCheckId: postId,
            title: title(for: posts.first { $0.id == postId }),
            photoURL: winner.imageUrl,
            photoPosition: winner.position,
            photoCount: postPhotos.count,
            sharePercent: percent(winnerVotes, of: postVotes.count)
        )
    }

    /// The photo with the most votes; the earlier position wins a tie. Nil if its photo is gone.
    private static func mostPicked(_ votes: [Input.ReceivedVote], photos: [Input.Photo]) -> (Input.Photo, Int)? {
        let counts = Dictionary(grouping: votes, by: \.photoId).mapValues(\.count)
        let ranked = photos.compactMap { photo in counts[photo.id].map { (photo, $0) } }
        return ranked.max { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.position > rhs.0.position : lhs.1 < rhs.1
        }
    }

    static func title(for post: Input.Post?) -> String {
        if let caption = post?.caption?.trimmingCharacters(in: .whitespacesAndNewlines), !caption.isEmpty {
            return caption
        }
        return occasions(in: post?.occasion).first ?? untitledLook
    }

    /// A post can carry several occasions in one text ("Work, Date").
    static func occasions(in text: String?) -> [String] {
        (text ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// The occasions whose looks drew the most votes in the range, busiest first.
    static func occasionVotes(votes: [Input.ReceivedVote], posts: [Input.Post]) -> [StyleInsights.OccasionVotes] {
        guard !votes.isEmpty else { return [] }
        let perPost = Dictionary(grouping: votes, by: \.fitCheckId).mapValues(\.count)
        let tallies: [(occasion: String, count: Int)] = posts.flatMap { post -> [(String, Int)] in
            guard let count = perPost[post.id], count > 0 else { return [] }
            return occasions(in: post.occasion).map { ($0, count) }
        }
        return Dictionary(grouping: tallies) { $0.occasion.lowercased() }.values
            .compactMap { group -> StyleInsights.OccasionVotes? in
                guard let name = group.first?.occasion else { return nil }
                let count = group.reduce(0) { $0 + $1.count }
                return StyleInsights.OccasionVotes(occasion: name, voteCount: count,
                                                   percent: percent(count, of: votes.count))
            }
            .sorted { $0.voteCount == $1.voteCount ? $0.occasion < $1.occasion : $0.voteCount > $1.voteCount }
            .prefix(maxOccasions)
            .map { $0 }
    }

    // MARK: - Your voting

    static func votingDays(_ dates: [Date], now: Date, calendar: Calendar) -> [Bool] {
        let voted = Set(dates.map(calendar.startOfDay(for:)))
        let today = calendar.startOfDay(for: now)
        return (0..<votingDayCount).reversed()
            .compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .map(voted.contains)
    }

    /// Days in a row with a vote, counting back from today, or from yesterday before today's first vote.
    static func votingStreak(_ dates: [Date], now: Date, calendar: Calendar) -> Int {
        let voted = Set(dates.map(calendar.startOfDay(for:)))
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let first = voted.contains(today) ? today : yesterday
        let days = sequence(first: first) { calendar.date(byAdding: .day, value: -1, to: $0) }
        return days.prefix { voted.contains($0) }.reduce(0) { count, _ in count + 1 }
    }

    // MARK: - Helpers

    static func percent(_ part: Int, of whole: Int) -> Int {
        guard whole > 0 else { return 0 }
        return Int((Double(part) / Double(whole) * 100).rounded())
    }

    private static func latest(_ votes: [Input.ReceivedVote]) -> Date {
        votes.map(\.createdAt).max() ?? .distantPast
    }
}
