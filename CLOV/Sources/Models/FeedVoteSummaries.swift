import Foundation

/// What a feed card knows about its vote summary when it appears, so a page of cards does not
/// each send its own requests.
enum FeedVoteSummaryState: Equatable {
    /// Ready: the card adopts it with no request.
    case loaded(VoteSummary)
    /// The feed's one batch request for the page is in flight; the card waits for it.
    case loading
    /// The feed could not tell (old feed path, ended post, batch unavailable): the card loads it.
    case perCard
}

/// Decides, from a feed row, which posts need no request, which need the page's batch tally,
/// and which still load their own summary. Pure, so it is unit tested.
enum FeedVoteSummaries {
    enum Need: Equatable {
        case known(VoteSummary)
        /// Revealed to this viewer (creator or voter); totals come from the batch tally.
        case tally(myVote: UUID?)
        case perCard
    }

    /// `ownVotesKnown` is true only when the row came from the home feed RPC, which embeds the
    /// viewer's own vote; without it the card must look the vote up itself.
    static func need(for item: FeedItemDTO, viewerId: UUID, ownVotesKnown: Bool, now: Date = Date()) -> Need {
        guard ownVotesKnown else { return .perCard }
        // Ended posts use the closed-results path, which also covers a device clock that runs
        // ahead of the server; rare on the home feed, which lists live posts.
        if let expiresAt = item.expiresAt, expiresAt <= now { return .perCard }
        if item.creatorId == viewerId { return .tally(myVote: nil) }
        if let mine = item.ownVote(voterId: viewerId) { return .tally(myVote: mine) }
        // Live, not the creator, not voted: nothing may be shown, so no request is needed.
        return .known(.hidden(myVote: nil))
    }

    /// The summary for a post the batch answered. A post with no votes has no rows, which for a
    /// creator or voter correctly reads as zero.
    static func summary(rows: [LivePhotoTally]?, myVote: UUID?) -> VoteSummary {
        .from(tally: rows ?? [], myVote: myVote)
    }
}
