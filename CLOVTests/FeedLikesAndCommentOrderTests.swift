import Foundation
import Testing
@testable import CLOV

/// Like counts that stack across accounts, the feed post's text lines, and
/// oldest-first comment order.
struct FeedLikesAndCommentOrderTests {
    private func item(likes: Int?) -> FeedItemDTO {
        FeedItemDTO(id: UUID(), creatorId: UUID(), caption: nil, occasion: nil, audience: nil, votePrompt: nil,
                    createdAt: Date(), expiresAt: nil, fitCheckPhotos: [], fitCheckVotes: [],
                    fitCheckComments: [], profiles: nil, isPublic: true, likeCount: likes)
    }

    // MARK: Likes (bug 3a)

    /// The bug: the button re-synced to the feed's stale count once the like succeeded,
    /// so a second account's +1 snapped back to the first account's "1".
    @Test func staleParentCountUndidTheOptimisticLike() throws {
        let afterTap = try #require(OptimisticToggle(isOn: false, count: 1).toggled())
        #expect(afterTap.count == 2)
        let staleSync = afterTap.succeeded().synced(isOn: true, count: 1)
        #expect(staleSync.count == 1)
    }

    /// The fix: the feed writes the new total into its own row, so the re-sync keeps 2.
    @Test func secondAccountsLikeStacksOnTheFirst() throws {
        let likedByA = item(likes: 1)
        let likedByB = PostCardContent.applyingLike(true, wasLiked: false, to: likedByA)
        #expect(likedByB.likeCount == 2)
        let afterTap = try #require(OptimisticToggle(isOn: false, count: 1).toggled())
        #expect(afterTap.succeeded().synced(isOn: true, count: likedByB.likeCount).count == 2)
    }

    @Test func applyingLikeMovesOnlyOnAChangeAndNeverGoesNegative() {
        #expect(PostCardContent.applyingLike(true, wasLiked: false, to: item(likes: nil)).likeCount == 1)
        #expect(PostCardContent.applyingLike(false, wasLiked: true, to: item(likes: 3)).likeCount == 2)
        #expect(PostCardContent.applyingLike(false, wasLiked: true, to: item(likes: 0)).likeCount == 0)
        #expect(PostCardContent.applyingLike(true, wasLiked: true, to: item(likes: 5)).likeCount == 5)
    }

    @Test func likesLineHidesZeroAndPluralises() {
        let us = Locale(identifier: "en_US")
        #expect(PostCardContent.likesText(nil, locale: us) == nil)
        #expect(PostCardContent.likesText(0, locale: us) == nil)
        #expect(PostCardContent.likesText(1, locale: us) == "1 like")
        #expect(PostCardContent.likesText(1_280, locale: us) == "1,280 likes")
    }

    // MARK: Comment order (bug 3b)

    private func comment(_ body: String, minutesAgo: Double, id: UUID = UUID(), photo: UUID? = nil) -> CommentDTO {
        CommentDTO(id: id, body: body, createdAt: Date(timeIntervalSince1970: 1_000_000 - minutesAgo * 60),
                   profiles: nil, photoId: photo)
    }

    @Test func commentsReadOldestFirst() {
        let newestFirst = [comment("c", minutesAgo: 1), comment("b", minutesAgo: 5), comment("a", minutesAgo: 30)]
        #expect(CommentOrder.chronological(newestFirst).map(\.body) == ["a", "b", "c"])
    }

    @Test func sameSecondCommentsBreakTiesById() throws {
        let low = try #require(UUID(uuidString: "00000000-0000-4000-8000-000000000001"))
        let high = try #require(UUID(uuidString: "F0000000-0000-4000-8000-000000000001"))
        let tied = [comment("second", minutesAgo: 2, id: high), comment("first", minutesAgo: 2, id: low)]
        #expect(CommentOrder.chronological(tied).map(\.body) == ["first", "second"])
    }

    @Test func voteScreenMixesPhotoAndGeneralCommentsByTime() {
        let photo = UUID()
        let all = CommentOrder.chronological([
            comment("general new", minutesAgo: 1),
            comment("photo mid", minutesAgo: 10, photo: photo),
            comment("other photo", minutesAgo: 20, photo: UUID()),
            comment("general old", minutesAgo: 30)
        ])
        #expect(PhotoComments.visible(all, photoId: photo).map(\.body) == ["general old", "photo mid", "general new"])
    }
}
