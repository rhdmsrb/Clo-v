import SwiftUI

/// The row above a feed photo, with no card behind it: avatar, name (plus Follow), the vote
/// prompt under the name, the time left, and the "…" menu (share, report, block, follow).
struct HomeFitCardHeader: View {
    let item: FeedItemDTO
    let posterName: String
    let viewerId: UUID
    let isFollowing: Bool
    let onToggleFollow: ((Bool) -> Void)?

    @ScaledMetric(relativeTo: .subheadline) private var avatarSize: CGFloat = 32
    private static let maxAvatarSize: CGFloat = 44

    var body: some View {
        HStack(spacing: Spacing.s) {
            AvatarView(url: item.profiles?.avatarUrl, nickname: item.profiles?.nickname,
                       size: min(avatarSize, Self.maxAvatarSize))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                nameLine
                if let subtitle = PostCardContent.subtitle(votePrompt: item.votePrompt) {
                    Text(subtitle)
                        .font(Theme.font(.footnote))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("fitcard-title")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CountdownBadge(expiresAt: item.expiresAt, style: .inline)
            FitCheckMoreMenu(fitCheckId: item.id, creatorId: item.creatorId, posterName: posterName,
                             viewerId: viewerId, isFollowing: isFollowing, onToggleFollow: onToggleFollow)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var nameLine: some View {
        HStack(spacing: Spacing.xs) {
            Text(posterName)
                .font(Theme.font(.subheadline, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            if let onToggleFollow, !isFollowing {
                Text("·").font(Theme.font(.subheadline)).foregroundStyle(Theme.mutedForeground)
                    .accessibilityHidden(true)
                Button("Follow") { onToggleFollow(true) }
                    .font(Theme.font(.subheadline, weight: .semibold))
                    .foregroundStyle(Theme.accentDeep)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Follow \(posterName)")
                    .accessibilityIdentifier("feed-follow-button")
            }
        }
    }
}

/// The row under a feed photo, Instagram style: Like, Comment and Send on the left, the page
/// dots centred, Save on the right. Icons only; the like total is its own line below.
struct HomeFitCardActionRow: View {
    let item: FeedItemDTO
    let title: String
    let isLiked: Bool
    let isBookmarked: Bool
    let photoCount: Int
    let photoIndex: Int
    let onLike: (Bool) async throws -> Void
    let onComment: () -> Void
    let onBookmark: (Bool) async throws -> Void

    var body: some View {
        HStack(spacing: 0) {
            LikeButton(isLiked: isLiked, count: nil, accessibilityIdentifier: "feed-like-button", perform: onLike)
            Button(action: onComment) {
                Image(systemName: "bubble.right")
                    .foregroundStyle(Theme.ink)
                    .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(InstantPressStyle())
            .accessibilityLabel("Comments")
            .accessibilityValue(item.commentCount == 0 ? "" : "\(item.commentCount)")
            .accessibilityIdentifier("feed-comment-button")
            ShareLink(item: PostCardContent.shareText(title: title, url: ShareURL.make(fitCheckId: item.id)),
                      subject: Text(title)) {
                Image(systemName: "paperplane")
                    .foregroundStyle(Theme.ink)
                    .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(InstantPressStyle())
            .accessibilityLabel("Send")
            .accessibilityIdentifier("feed-send-button")
            Spacer(minLength: Spacing.s)
            BookmarkButton(isBookmarked: isBookmarked, accessibilityIdentifier: "feed-bookmark-button",
                           perform: onBookmark)
        }
        .font(Theme.font(.title3))
        // Centred on the row, not between the icon groups, as on Instagram.
        .overlay { InlinePageDots(count: photoCount, index: photoIndex) }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
