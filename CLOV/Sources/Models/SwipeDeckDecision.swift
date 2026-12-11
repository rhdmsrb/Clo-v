import CoreGraphics

/// Which way a card in the swipe-to-vote deck left the screen.
enum SwipeDeckDirection: Equatable {
    case left, right
}

/// What a finished swipe does to the post on top of the deck.
enum SwipeDeckOutcome: Equatable {
    /// Swipe right on a post the viewer can vote on: vote for the look on screen.
    case vote
    /// Move on without voting (a left swipe, or any swipe once voting is not possible).
    case advance
    /// Voting is open but the vote summary has not loaded yet: spring back and wait.
    case holdBack
}

/// Pure rules for the swipe-to-vote deck, kept out of the view so they can be unit tested.
enum SwipeDeckDecision {
    /// How far (in points) a card must be dragged before letting go commits the swipe.
    static let distanceThreshold: CGFloat = 110
    /// A quick flick commits even when short, judged by where the drag was heading.
    static let predictedDistanceThreshold: CGFloat = 260
    /// The furthest a dragged card tilts, in degrees.
    static let maxTiltDegrees: Double = 12
    /// Load the next page once this few posts are left behind the top card.
    static let loadMoreRemaining = 4
    /// Cards drawn at once: the top card and the ones peeking behind it.
    static let visibleDepth = 3

    /// The direction a released drag commits to, or nil to spring the card back.
    static func direction(translation: CGFloat, predictedEnd: CGFloat) -> SwipeDeckDirection? {
        let committed = abs(translation) >= distanceThreshold
            || (abs(predictedEnd) >= predictedDistanceThreshold && predictedEnd.sign == translation.sign && translation != 0)
        guard committed else { return nil }
        return translation > 0 ? .right : .left
    }

    /// What a swipe in `direction` does, given the vote state of the post.
    static func outcome(direction: SwipeDeckDirection, canVote: Bool, isVotingOpen: Bool,
                        hasVoted: Bool, summaryLoaded: Bool) -> SwipeDeckOutcome {
        guard direction == .right else { return .advance }
        if canVote { return .vote }
        if isVotingOpen && !hasVoted && !summaryLoaded { return .holdBack }
        return .advance
    }

    /// The card's tilt while dragged, proportional to the drag and capped either way.
    static func tiltDegrees(translation: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        let ratio = Double(translation / width)
        return min(max(ratio * maxTiltDegrees * 2, -maxTiltDegrees), maxTiltDegrees)
    }

    /// 0...1: how close a drag is to committing, used to light up the option it points at.
    static func commitProgress(translation: CGFloat) -> Double {
        min(Double(abs(translation) / distanceThreshold), 1)
    }

    /// Whether the deck should fetch the next page with the top card at `position`.
    static func shouldLoadMore(position: Int, count: Int) -> Bool {
        count - position <= loadMoreRemaining
    }

    /// The look shown after tapping the left (`step` -1) or right (+1) side of the photo.
    /// Stops at either end instead of wrapping, like story pages.
    static func look(after index: Int, step: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index + step, 0), count - 1)
    }
}
