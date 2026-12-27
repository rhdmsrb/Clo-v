import SwiftUI

/// Keeps one `ReelVoteModel` per post in the swipe deck. A card that flies off the
/// deck is torn down, but its model must live on so the "Voted · Undo" toast can still
/// retract the vote and the card can come back showing the right state.
@MainActor
final class SwipeDeckVoteStore: ObservableObject {
    private var models: [UUID: ReelVoteModel] = [:]
    private let service: ReelVoteService

    init(service: ReelVoteService = .live) {
        self.service = service
    }

    /// The model for `item`, created on first use.
    func model(for item: FeedItemDTO, viewerId: UUID) -> ReelVoteModel {
        if let existing = models[item.id] { return existing }
        let created = ReelVoteModel(item: item, voterId: viewerId, service: service)
        models[item.id] = created
        return created
    }

    /// Drops every model except the ones in `keep`, e.g. after the feed reloads.
    func retain(only keep: Set<UUID>) {
        models = models.filter { keep.contains($0.key) }
    }
}
