import SwiftUI

/// Edge-to-edge three-column photo grid with 2pt gaps and a 2×2 tile every few rows
/// (see `ExploreMosaic`). Each tile shows the post's first photo, with a stacked-photos
/// badge when the post has more than one.
struct ExploreMosaicGrid: View {
    let items: [FeedItemDTO]
    /// True once nothing more will load, so a final, incomplete block is shown too.
    let isComplete: Bool
    let onOpen: (FeedItemDTO) -> Void
    let onTileAppear: (FeedItemDTO) -> Void

    static let gap: CGFloat = 2
    /// Tile height over width: outfit photos are tall, so tiles are 4:5 portrait.
    static let tileAspect: CGFloat = 5 / 4

    @State private var width: CGFloat = 0

    private var smallSize: CGSize {
        let side = max(0, (width - Self.gap * CGFloat(ExploreMosaic.columns - 1)) / CGFloat(ExploreMosaic.columns))
        return CGSize(width: side, height: (side * Self.tileAspect).rounded())
    }

    private var largeSize: CGSize {
        CGSize(width: smallSize.width * 2 + Self.gap, height: smallSize.height * 2 + Self.gap)
    }

    var body: some View {
        LazyVStack(spacing: Self.gap) {
            if width > 0 {
                ForEach(ExploreMosaic.blocks(count: items.count, includePartial: isComplete)) { block in
                    blockView(block)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @ViewBuilder
    private func blockView(_ block: ExploreMosaic.Block) -> some View {
        switch block {
        case .row(let range):
            HStack(spacing: Self.gap) {
                ForEach(range, id: \.self) { tile(at: $0, size: smallSize) }
                Spacer(minLength: 0)
            }
        case .feature(let large, let small, let largeLeading):
            HStack(spacing: Self.gap) {
                if largeLeading { tile(at: large, size: largeSize) }
                VStack(spacing: Self.gap) {
                    ForEach(small, id: \.self) { tile(at: $0, size: smallSize) }
                }
                if !largeLeading { tile(at: large, size: largeSize) }
            }
        }
    }

    @ViewBuilder
    private func tile(at index: Int, size: CGSize) -> some View {
        if items.indices.contains(index) {
            let item = items[index]
            Button { onOpen(item) } label: {
                ExploreTile(item: item, isLarge: size.width > smallSize.width)
                    .frame(width: size.width, height: size.height)
            }
            .buttonStyle(InstantPressStyle())
            .onAppear { onTileAppear(item) }
        }
    }
}

/// One Explore tile: the first photo, cropped to fill, with a multi-photo badge.
private struct ExploreTile: View {
    let item: FeedItemDTO
    let isLarge: Bool

    private static let badgeInset: CGFloat = 6

    private var photoCount: Int { item.fitCheckPhotos.count }

    var body: some View {
        Theme.muted
            .overlay { photo }
            .overlay(alignment: .topTrailing) {
                if photoCount > 1 { multiPhotoBadge }
            }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PostCardContent.title(votePrompt: item.votePrompt, occasion: item.occasion))
            .accessibilityValue(accessibilityValue)
            .accessibilityHint("Opens the Fit-Check to vote")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("explore-tile")
    }

    @ViewBuilder
    private var photo: some View {
        if let url = PostCardContent.photoURLs(item.fitCheckPhotos).first {
            CachedImage(url: url, size: isLarge ? .standard : .thumbnail) { phase in
                switch phase {
                case .success(let image): image.resizable().aspectRatio(contentMode: .fill)
                case .loading: Theme.muted
                case .failure: Image(systemName: "photo").foregroundStyle(Theme.mutedForeground)
                }
            }
        }
    }

    private var multiPhotoBadge: some View {
        Image(systemName: "square.fill.on.square.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
            .padding(Self.badgeInset)
            .accessibilityHidden(true)
    }

    private var accessibilityValue: String {
        let author = "by \(item.profiles?.nickname ?? "someone")"
        return photoCount > 1 ? "\(author), \(photoCount) photos" : author
    }
}
