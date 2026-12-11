import SwiftUI

/// Value pushed via `NavigationLink(value:)` to open `FitCheckDetailView`.
/// A dedicated type rather than a bare `UUID` — `GroupsView` already
/// registers `.navigationDestination(for: UUID.self)` for *group* ids on
/// the Groups tab's NavigationStack, and `GroupDetailView` (pushed from
/// there) also shows fit-check cards. A raw `UUID.self` destination for
/// fit-checks would collide with that registration and open the wrong
/// screen — see `GroupDetailView`'s own `FitCheckRoute` registration.
struct FitCheckRoute: Hashable {
    let id: UUID
    /// The photo to open on; nil opens on the first look.
    var photoIndex: Int? = nil
}

struct FitCheckDetailView: View {
    let fitCheckId: UUID
    @EnvironmentObject private var appState: AppState
    @Environment(\.tabBarClearance) private var tabBarClearance

    @State private var detail: FitCheckDetailDTO?
    @State private var summary: VoteSummary?
    @State private var comments: [CommentDTO] = []
    @State private var isLoading = true
    @State private var hasLoaded = false
    @State private var error: String?
    @State private var showingReportReasons = false
    @State private var showingBlockConfirmation = false
    @State private var safetyMessage: String?

    @State private var wornPhoto: UUID?
    @State private var savingChoice = false
    @State private var choiceError: String?

    private var voteCounts: [UUID: Int] { summary?.counts ?? [:] }
    private var totalVotes: Int { summary?.total ?? 0 }
    private var myVote: UUID? { summary?.myVote }

    private static let pagePadding: CGFloat = 20
    private static let sectionSpacing: CGFloat = 20
    private static let titleSize: CGFloat = 30
    private static let eyebrowTracking: CGFloat = 1.2
    private static let authorAvatarSize: CGFloat = 40
    private static let commentAvatarSize: CGFloat = 32
    private static let statusDotSize: CGFloat = 6
    private static let contentFade = Animation.easeOut(duration: 0.2)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                AsyncStateView(isLoading: isLoading, error: error, topPadding: 60,
                               hasLoaded: hasLoaded, retry: { await load() }, skeleton: .cards) {
                    if let detail { loadedContent(detail) }
                }
                // Crossfade the skeleton into the post instead of popping it in.
                // Opacity only, so it stays under Reduce Motion.
                .animation(Self.contentFade, value: hasLoaded)
            }
            .padding(Self.pagePadding)
        }
        .safeAreaPadding(.bottom, tabBarClearance)
        .background(Theme.background)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Report Fit-Check", systemImage: "flag") {
                        showingReportReasons = true
                    }
                    if detail?.creatorId != appState.userId {
                        Button("Block creator", systemImage: "person.slash", role: .destructive) {
                            showingBlockConfirmation = true
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Theme.ink)
                }
                .tint(Theme.ink)
                .accessibilityLabel("Report or block")
            }
        }
        .confirmationDialog("Why are you reporting this?", isPresented: $showingReportReasons, titleVisibility: .visible) {
            ForEach(ReportReason.all) { reason in
                Button(reason.title) { Task { await report(reason: reason.value) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Block this creator?", isPresented: $showingBlockConfirmation, titleVisibility: .visible) {
            Button("Block creator", role: .destructive) { Task { await blockCreator() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You won't see their content or receive new friend requests from them.")
        }
        .alert("Safety action", isPresented: Binding(get: { safetyMessage != nil }, set: { if !$0 { safetyMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(safetyMessage ?? "")
        }
        .task(id: appState.contentRevision) { await load() }
        .refreshable { await load() }
    }

    // MARK: Sections

    /// Author and status, then the question, then the looks: the photos land on the
    /// first screen. Each fact appears once (status in the author row, the tally on
    /// the tiles, one share).
    @ViewBuilder
    private func loadedContent(_ detail: FitCheckDetailDTO) -> some View {
        let expired = isExpired(detail.expiresAt)
        let isClosed = expired || detail.status == "archived"
        let isCreator = detail.creatorId == appState.userId
        authorRow(detail, isClosed: isClosed, isCreator: isCreator)
        headline(detail)
        if isClosed { wornChoice(detail) }
        if expired && !isCreator {
            VotingEndedView()
        } else {
            votingSection(detail, myVote: expired ? nil : myVote)
        }
        if !expired { commentsSection }
    }

    private func authorRow(_ detail: FitCheckDetailDTO, isClosed: Bool, isCreator: Bool) -> some View {
        HStack(spacing: Spacing.sm) {
            AvatarView(url: detail.profiles?.avatarUrl, nickname: detail.profiles?.nickname, size: Self.authorAvatarSize)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(detail.profiles?.nickname ?? "Someone")
                    .font(Theme.bodyEmphasis)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                statusLine(detail, isClosed: isClosed)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Spacing.s)
            if FitCheckDetailText.showsLinkShare(isClosed: isClosed, isCreator: isCreator, hasVoted: myVote != nil,
                                                 totalVotes: totalVotes, isPublic: detail.isPublic == true) {
                ShareLinkButton(fitCheckId: detail.id, title: "Share Fit-Check", summary: shareSummary)
            }
        }
    }

    private func statusLine(_ detail: FitCheckDetailDTO, isClosed: Bool) -> some View {
        HStack(spacing: Spacing.xs + 2) {
            Circle()
                .fill(isClosed ? Theme.mutedForeground : Theme.win)
                .frame(width: Self.statusDotSize, height: Self.statusDotSize)
                .accessibilityHidden(true)
            Text(FitCheckDetailText.status(isClosed: isClosed, expiresAt: detail.expiresAt))
        }
        .font(Theme.caption)
        .foregroundStyle(Theme.mutedForeground)
    }

    /// The post's own question is the page title; the occasion sits above it.
    private func headline(_ detail: FitCheckDetailDTO) -> some View {
        let text = FitCheckDetailText.headline(votePrompt: detail.votePrompt, caption: detail.caption,
                                               occasion: detail.occasion)
        return VStack(alignment: .leading, spacing: Spacing.xs + 2) {
            if let occasion = detail.occasion?.trimmingCharacters(in: .whitespacesAndNewlines),
               !occasion.isEmpty, occasion != text.title {
                Text(occasion.uppercased())
                    .font(Theme.micro)
                    .tracking(Self.eyebrowTracking)
                    .foregroundStyle(Theme.mutedForeground)
            }
            Text(text.title)
                .font(Theme.editorialFont(size: Self.titleSize, relativeTo: .title))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityAddTraits(.isHeader)
            if let body = text.body {
                Text(body)
                    .font(Theme.body)
                    .foregroundStyle(Theme.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func wornChoice(_ detail: FitCheckDetailDTO) -> some View {
        let photos = detail.fitCheckPhotos.sorted { $0.position < $1.position }
        if let photo = photos.first(where: { $0.id == wornPhoto }),
           let index = photos.firstIndex(where: { $0.id == photo.id }) {
            Text("Actually wore look \(index + 1)").font(Theme.headline)
            RemoteImage(url: photo.imageUrl, label: "Look \(index + 1)", contentMode: .fit)
                .frame(maxHeight: 320)
        }
        if detail.creatorId == appState.userId {
            Menu(wornPhoto == nil ? "Which look did you wear?" : "Change the look you wore") {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    Button("I wore look \(index + 1)") {
                        savingChoice = true
                        Task {
                            defer { savingChoice = false }
                            do {
                                try await API.chooseWornLook(photo.id, for: detail.id)
                                wornPhoto = photo.id
                                choiceError = nil
                            } catch { choiceError = "Couldn’t save your choice. Try again." }
                        }
                    }
                }
            }
            .disabled(savingChoice)
            .accessibilityIdentifier("result.wornChoice")
        }
        if let choiceError { Text(choiceError).font(Theme.caption) }
    }

    /// Sits straight on the page: no card around the looks.
    private func votingSection(_ detail: FitCheckDetailDTO, myVote: UUID?) -> some View {
        VotingPhotoGridView(
            fitCheckId: detail.id,
            creatorId: detail.creatorId,
            status: detail.status,
            photos: detail.fitCheckPhotos,
            voteCounts: voteCounts,
            totalVotes: totalVotes,
            myVote: myVote,
            voterId: appState.userId,
            expiresAt: detail.expiresAt,
            prompt: detail.votePrompt,
            isPublicPost: detail.isPublic == true
        )
    }

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text("Notes from the circle")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if !comments.isEmpty {
                    Text("\(comments.count)")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.mutedForeground)
                }
            }
            if comments.isEmpty {
                Text("No comments yet — vote to leave the first one.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.mutedForeground)
            } else {
                ForEach(comments) { comment in commentRow(comment) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Name small and bold, the note in regular body text: the note is what you read.
    private func commentRow(_ comment: CommentDTO) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            AvatarView(url: comment.profiles?.avatarUrl, nickname: comment.profiles?.nickname,
                       size: Self.commentAvatarSize)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs + 2) {
                    Text(comment.profiles?.nickname ?? "Someone")
                        .font(Theme.font(.footnote, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(comment.createdAt.formatted(.relative(presentation: .named)))
                        .font(Theme.font(.footnote))
                        .foregroundStyle(Theme.mutedForeground)
                }
                .lineLimit(1)
                Text(comment.body)
                    .font(Theme.body)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var shareSummary: String { VoteShareText.make(from: summary) }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            // Nil means the post is gone or not visible to this viewer.
            guard let loadedDetail = try await API.fetchFitCheckDetail(id: fitCheckId) else {
                try Task.checkCancellation()
                detail = nil
                summary = nil
                comments = []
                hasLoaded = true
                return
            }
            async let summaryTask = API.fetchVoteSummary(
                fitCheckId: fitCheckId, voterId: appState.userId,
                creatorId: loadedDetail.creatorId, expiresAt: loadedDetail.expiresAt)
            async let commentsTask = API.fetchComments(fitCheckId: fitCheckId)
            let loaded = try await (summaryTask, commentsTask)
            try Task.checkCancellation()
            if isExpired(loadedDetail.expiresAt) || loadedDetail.status == "archived" {
                wornPhoto = try? await API.wornLook(for: fitCheckId)
            }
            detail = loadedDetail
            summary = loaded.0
            comments = loaded.1
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            Log.app.error("Fit-Check detail load failed: \(String(describing: error))")
            self.error = "Couldn’t load this content. Please try again."
        }
    }

    private func report(reason: String) async {
        do {
            try await API.reportFitCheck(id: fitCheckId, reason: reason)
            safetyMessage = "Thanks. Your report was submitted for review."
        } catch {
            safetyMessage = "We couldn't submit the report. Please try again."
        }
    }

    private func blockCreator() async {
        guard let creatorId = detail?.creatorId else { return }
        do {
            try await API.blockUser(id: creatorId)
            safetyMessage = "Creator blocked. Their content will be removed from your feed after refresh."
        } catch {
            safetyMessage = "We couldn't block this creator. Please try again."
        }
    }
}

/// Wording for the detail screen's header, kept out of the view so it is unit tested.
enum FitCheckDetailText {
    struct Headline: Equatable {
        let title: String
        let body: String?
    }

    /// The vote prompt is the title and the caption the body; without a prompt the
    /// caption becomes the title, then the occasion, then the generic fallback.
    static func headline(votePrompt: String?, caption: String?, occasion: String?) -> Headline {
        let prompt = nonEmpty(votePrompt)
        let captionText = nonEmpty(caption)
        if let prompt {
            let repeats = captionText?.lowercased() == prompt.lowercased()
            return Headline(title: prompt, body: repeats ? nil : captionText)
        }
        if let captionText { return Headline(title: captionText, body: nil) }
        return Headline(title: PostCardContent.title(votePrompt: nil, occasion: occasion), body: nil)
    }

    static func status(isClosed: Bool, expiresAt: Date?, now: Date = .now) -> String {
        if isClosed { return "Closed" }
        guard let expiresAt, expiresAt > now else { return "Live" }
        return "Live · ends \(expiresAt.formatted(.relative(presentation: .named)))"
    }

    /// The link share hides when the grid already offers the result-picture share
    /// (result visible to this viewer, votes in, and theirs to export), so there is one share.
    static func showsLinkShare(isClosed: Bool, isCreator: Bool, hasVoted: Bool,
                               totalVotes: Int, isPublic: Bool) -> Bool {
        guard !isClosed else { return false }
        let resultShareShown = (isCreator || hasVoted) && totalVotes > 0 && (isCreator || isPublic)
        return !resultShareShown
    }

    private static func nonEmpty(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
