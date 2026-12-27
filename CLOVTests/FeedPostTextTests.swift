import Foundation
import Testing
@testable import CLOV

/// Wording of the text lines under a feed photo (Instagram-style layout).
struct FeedPostTextTests {
    @Test func voteLineLeadNamesTheLookOnScreen() {
        #expect(PostCardContent.voteLineLead(position: 2, isMine: true, isLeading: true, isEnded: false, isCreator: false) == "You voted Look 2")
        #expect(PostCardContent.voteLineLead(position: 3, isMine: false, isLeading: false, isEnded: false, isCreator: false) == "Look 3")
        #expect(PostCardContent.voteLineLead(position: 1, isMine: false, isLeading: true, isEnded: true, isCreator: false) == "Look 1 won")
        #expect(PostCardContent.voteLineLead(position: 4, isMine: false, isLeading: false, isEnded: true, isCreator: false) == "Voting ended · Look 4")
        #expect(PostCardContent.voteLineLead(position: 2, isMine: false, isLeading: false, isEnded: false, isCreator: true) == "Your Fit-Check · Look 2")
    }

    @Test func voteTotalAndCommentLinkWording() {
        #expect(PostCardContent.voteCountText(1) == "1 vote")
        #expect(PostCardContent.voteCountText(31) == "31 votes")
        #expect(PostCardContent.commentsLinkText(0) == nil)
        #expect(PostCardContent.commentsLinkText(1) == "View 1 comment")
        #expect(PostCardContent.commentsLinkText(12) == "View all 12 comments")
    }

    @Test func tagsLinePutsTheOccasionFirst() {
        #expect(PostCardContent.tagsLine(occasion: " Date night ", tags: ["minimal", " ", "monochrome"]) == "Date night · #minimal #monochrome")
        #expect(PostCardContent.tagsLine(occasion: nil, tags: ["minimal"]) == "#minimal")
        #expect(PostCardContent.tagsLine(occasion: "Work", tags: nil) == "Work")
        #expect(PostCardContent.tagsLine(occasion: "  ", tags: []) == nil)
    }

    @Test func subtitleIsThePromptOnly() {
        #expect(PostCardContent.subtitle(votePrompt: " Which one? ") == "Which one?")
        #expect(PostCardContent.subtitle(votePrompt: "   ") == nil)
        #expect(PostCardContent.subtitle(votePrompt: nil) == nil)
    }
}
