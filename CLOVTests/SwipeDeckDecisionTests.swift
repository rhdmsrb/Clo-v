import XCTest
@testable import CLOV

final class SwipeDeckDecisionTests: XCTestCase {
    func testShortSlowDragSpringsBack() {
        XCTAssertNil(SwipeDeckDecision.direction(translation: 40, predictedEnd: 60))
    }

    func testLongDragCommitsInItsDirection() {
        XCTAssertEqual(SwipeDeckDecision.direction(translation: 150, predictedEnd: 160), .right)
        XCTAssertEqual(SwipeDeckDecision.direction(translation: -150, predictedEnd: -160), .left)
    }

    func testQuickFlickCommitsEvenWhenShort() {
        XCTAssertEqual(SwipeDeckDecision.direction(translation: 50, predictedEnd: 400), .right)
    }

    func testFlickBackTowardCentreDoesNotCommit() {
        XCTAssertNil(SwipeDeckDecision.direction(translation: 50, predictedEnd: -400))
    }

    func testRightSwipeVotesWhenVotingIsPossible() {
        let outcome = SwipeDeckDecision.outcome(direction: .right, canVote: true, isVotingOpen: true,
                                                hasVoted: false, summaryLoaded: true)
        XCTAssertEqual(outcome, .vote)
    }

    func testLeftSwipeAlwaysAdvances() {
        let outcome = SwipeDeckDecision.outcome(direction: .left, canVote: true, isVotingOpen: true,
                                                hasVoted: false, summaryLoaded: true)
        XCTAssertEqual(outcome, .advance)
    }

    func testRightSwipeWaitsForTheSummaryBeforeVoting() {
        let outcome = SwipeDeckDecision.outcome(direction: .right, canVote: false, isVotingOpen: true,
                                                hasVoted: false, summaryLoaded: false)
        XCTAssertEqual(outcome, .holdBack)
    }

    func testRightSwipeAdvancesOnClosedOrAlreadyVotedPosts() {
        let voted = SwipeDeckDecision.outcome(direction: .right, canVote: false, isVotingOpen: true,
                                              hasVoted: true, summaryLoaded: true)
        let closed = SwipeDeckDecision.outcome(direction: .right, canVote: false, isVotingOpen: false,
                                               hasVoted: false, summaryLoaded: false)
        XCTAssertEqual(voted, .advance)
        XCTAssertEqual(closed, .advance)
    }

    func testTiltIsCappedBothWays() {
        XCTAssertEqual(SwipeDeckDecision.tiltDegrees(translation: 10_000, width: 300), SwipeDeckDecision.maxTiltDegrees)
        XCTAssertEqual(SwipeDeckDecision.tiltDegrees(translation: -10_000, width: 300), -SwipeDeckDecision.maxTiltDegrees)
        XCTAssertEqual(SwipeDeckDecision.tiltDegrees(translation: 0, width: 300), 0)
        XCTAssertEqual(SwipeDeckDecision.tiltDegrees(translation: 50, width: 0), 0)
    }

    func testCommitProgressReachesOneAtTheThreshold() {
        XCTAssertEqual(SwipeDeckDecision.commitProgress(translation: 0), 0)
        XCTAssertEqual(SwipeDeckDecision.commitProgress(translation: -SwipeDeckDecision.distanceThreshold), 1)
        XCTAssertEqual(SwipeDeckDecision.commitProgress(translation: 999), 1)
    }

    func testLoadsMoreNearTheEndOfTheDeck() {
        XCTAssertFalse(SwipeDeckDecision.shouldLoadMore(position: 0, count: 24))
        XCTAssertTrue(SwipeDeckDecision.shouldLoadMore(position: 20, count: 24))
        XCTAssertTrue(SwipeDeckDecision.shouldLoadMore(position: 0, count: 0))
    }

    func testLookTapsStopAtEitherEnd() {
        XCTAssertEqual(SwipeDeckDecision.look(after: 0, step: -1, count: 4), 0)
        XCTAssertEqual(SwipeDeckDecision.look(after: 0, step: 1, count: 4), 1)
        XCTAssertEqual(SwipeDeckDecision.look(after: 3, step: 1, count: 4), 3)
        XCTAssertEqual(SwipeDeckDecision.look(after: 2, step: 1, count: 0), 0)
    }
}

final class FeedLayoutModeTests: XCTestCase {
    func testLaunchOverrideReadsTheRequestedLayout() {
        XCTAssertEqual(FeedLayoutMode.launchOverride(arguments: ["app", "--uiTestFeedLayout=list"]), .list)
        XCTAssertNil(FeedLayoutMode.launchOverride(arguments: ["app", "--uiTestFeedLayout=grid"]))
        XCTAssertNil(FeedLayoutMode.launchOverride(arguments: ["app"]))
    }

    func testFollowingAudienceKeepsOnlyFollowedAuthorsInOrder() {
        let items = SampleData.publicFeed
        let followed = try! XCTUnwrap(items.first?.creatorId)
        let kept = FeedAudience.following.filter(items, followingIDs: [followed])
        XCTAssertEqual(kept.map(\.id), items.filter { $0.creatorId == followed }.map(\.id))
        XCTAssertFalse(kept.isEmpty)
        XCTAssertEqual(FeedAudience.forYou.filter(items, followingIDs: []).map(\.id), items.map(\.id))
    }
}
