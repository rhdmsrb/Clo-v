import Foundation

/// The order every comment list uses: oldest at the top, newest at the bottom.
enum CommentOrder {
    /// Oldest first. Comments posted in the same instant fall back to their id, matching the
    /// server's `created_at, id` ordering, so the list never reshuffles between loads.
    static func chronological(_ comments: [CommentDTO]) -> [CommentDTO] {
        comments.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}

/// Which comments the vote screen shows for the photo in the centre of the fan.
enum PhotoComments {
    /// The photo's own comments and the general ones left on the whole Fit-Check, kept in
    /// the order given (oldest first from the API), so the thread reads in time order.
    static func visible(_ comments: [CommentDTO], photoId: UUID?) -> [CommentDTO] {
        comments.filter { comment in
            comment.photoId == nil || (photoId != nil && comment.photoId == photoId)
        }
    }

    /// Number of comments tied to exactly this photo (general ones are not counted).
    static func count(_ comments: [CommentDTO], photoId: UUID) -> Int {
        comments.filter { $0.photoId == photoId }.count
    }
}
