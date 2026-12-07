import Foundation
import Testing
@testable import CLOV

struct FeedPostAndExploreLogicTests {
    @Test func titlePrefersPromptThenOccasionThenFallback() {
        #expect(PostCardContent.title(votePrompt: " Which one? ", occasion: "Work") == "Which one?")
        #expect(PostCardContent.title(votePrompt: "  ", occasion: "Work") == "Work")
        #expect(PostCardContent.title(votePrompt: nil, occasion: nil) == PostCardContent.fallbackTitle)
    }

    @Test func photoURLsFollowPositionAndDropInvalid() {
        let photos = [
            FitCheckPhoto(id: UUID(), fitCheckId: nil, imageUrl: "https://x.test/b.jpg", position: 1),
            FitCheckPhoto(id: UUID(), fitCheckId: nil, imageUrl: "https://x.test/a.jpg", position: 0),
            FitCheckPhoto(id: UUID(), fitCheckId: nil, imageUrl: "not a url", position: 2)
        ]
        #expect(PostCardContent.photoURLs(photos).map(\.lastPathComponent) == ["a.jpg", "b.jpg"])
    }

    @Test func defaultFilterIsDefaultAndCountsActive() {
        #expect(ExploreFilter().isDefault)
        #expect(ExploreFilter(occasion: "Work", sort: .mostVoted).activeCount == 2)
    }
}

struct FitCheckDetailTextTests {
    @Test func headlineUsesPromptAndKeepsCaptionAsBody() {
        let headline = FitCheckDetailText.headline(votePrompt: " Which one? ", caption: "Rainy commute", occasion: "Work")
        #expect(headline == .init(title: "Which one?", body: "Rainy commute"))
    }

    @Test func headlineFallsBackToCaptionThenOccasionThenDefault() {
        #expect(FitCheckDetailText.headline(votePrompt: "  ", caption: "Rainy commute", occasion: "Work")
                == .init(title: "Rainy commute", body: nil))
        #expect(FitCheckDetailText.headline(votePrompt: nil, caption: nil, occasion: "Work")
                == .init(title: "Work", body: nil))
        #expect(FitCheckDetailText.headline(votePrompt: nil, caption: " ", occasion: nil)
                == .init(title: PostCardContent.fallbackTitle, body: nil))
    }

    @Test func headlineDropsCaptionThatRepeatsPrompt() {
        #expect(FitCheckDetailText.headline(votePrompt: "Date night", caption: "date night ", occasion: nil)
                == .init(title: "Date night", body: nil))
    }

    @Test func statusSaysClosedOrLiveWithDeadline() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(FitCheckDetailText.status(isClosed: true, expiresAt: now.addingTimeInterval(3600), now: now) == "Closed")
        #expect(FitCheckDetailText.status(isClosed: false, expiresAt: nil, now: now) == "Live")
        #expect(FitCheckDetailText.status(isClosed: false, expiresAt: now.addingTimeInterval(3600), now: now)
                .hasPrefix("Live · ends "))
    }

    @Test func linkShareHidesWhenTheResultShareIsOnScreen() {
        // A voter on a public post gets the result share in the grid, so no second share.
        #expect(!FitCheckDetailText.showsLinkShare(isClosed: false, isCreator: false, hasVoted: true,
                                                   totalVotes: 3, isPublic: true))
        // Before voting there is no result share, so the link share stays.
        #expect(FitCheckDetailText.showsLinkShare(isClosed: false, isCreator: false, hasVoted: false,
                                                  totalVotes: 3, isPublic: true))
        // A voter on a private post can't export the result, so the link share stays.
        #expect(FitCheckDetailText.showsLinkShare(isClosed: false, isCreator: false, hasVoted: true,
                                                  totalVotes: 3, isPublic: false))
        #expect(!FitCheckDetailText.showsLinkShare(isClosed: true, isCreator: true, hasVoted: false,
                                                   totalVotes: 0, isPublic: true))
    }
}
