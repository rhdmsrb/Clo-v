import Foundation
import Testing
@testable import CLOV

/// Which feed cards need no vote request, which share the page's batch tally, and which
/// still load their own summary.
struct FeedVoteSummariesTests {
    private let viewer = UUID()
    private let photoA = UUID()
    private let photoB = UUID()
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func item(creator: UUID = UUID(), myVote: UUID? = nil, expiresIn: TimeInterval? = 3_600) -> FeedItemDTO {
        FeedItemDTO(id: UUID(), creatorId: creator, caption: nil, occasion: nil, audience: nil, votePrompt: nil,
                    createdAt: now, expiresAt: expiresIn.map { now.addingTimeInterval($0) },
                    fitCheckPhotos: [], fitCheckVotes: myVote.map { [VoteRef(photoId: $0, voterId: viewer)] } ?? [],
                    fitCheckComments: [], profiles: nil, isPublic: true, voteCount: 12)
    }

    @Test func unvotedLivePostNeedsNoRequestAndRevealsNothing() {
        let need = FeedVoteSummaries.need(for: item(), viewerId: viewer, ownVotesKnown: true, now: now)
        #expect(need == .known(.hidden(myVote: nil)))
        if case .known(let summary) = need {
            #expect(!summary.isRevealed)
            #expect(summary.total == 0)
            #expect(summary.counts.isEmpty)
        }
    }

    @Test func votedAndCreatorPostsShareTheBatchTally() {
        #expect(FeedVoteSummaries.need(for: item(myVote: photoA), viewerId: viewer, ownVotesKnown: true, now: now)
                == .tally(myVote: photoA))
        #expect(FeedVoteSummaries.need(for: item(creator: viewer), viewerId: viewer, ownVotesKnown: true, now: now)
                == .tally(myVote: nil))
    }

    @Test func unknownOwnVotesOrEndedPostsLoadPerCard() {
        #expect(FeedVoteSummaries.need(for: item(), viewerId: viewer, ownVotesKnown: false, now: now) == .perCard)
        #expect(FeedVoteSummaries.need(for: item(myVote: photoA), viewerId: viewer, ownVotesKnown: false, now: now) == .perCard)
        #expect(FeedVoteSummaries.need(for: item(expiresIn: -60), viewerId: viewer, ownVotesKnown: true, now: now) == .perCard)
    }

    @Test func postWithoutExpiryIsTreatedAsLive() {
        #expect(FeedVoteSummaries.need(for: item(expiresIn: nil), viewerId: viewer, ownVotesKnown: true, now: now)
                == .known(.hidden(myVote: nil)))
    }

    @Test func batchRowsBecomeARevealedSummaryWithTheViewersPick() {
        let rows = [LivePhotoTally(photoId: photoA, voteCount: 3, isMine: true),
                    LivePhotoTally(photoId: photoB, voteCount: 1, isMine: false)]
        let summary = FeedVoteSummaries.summary(rows: rows, myVote: photoA)
        #expect(summary.isRevealed)
        #expect(summary.total == 4)
        #expect(summary.counts[photoA] == 3)
        #expect(summary.myVote == photoA)
    }

    /// A creator's post with no votes has no rows in the batch; that is a real zero, not hidden.
    @Test func creatorPostWithNoVotesReadsAsZero() {
        let summary = FeedVoteSummaries.summary(rows: nil, myVote: nil)
        #expect(summary.isRevealed)
        #expect(summary.total == 0)
        #expect(summary.myVote == nil)
    }
}
