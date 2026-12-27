import SwiftUI

enum ProfileFollowList: String, Identifiable {
    case followers = "Followers"
    case following = "Following"

    var id: String { rawValue }
}

@MainActor
struct ProfileFollowListView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let userId: UUID
    @State private var selectedList: ProfileFollowList
    @State private var followers: [AuthorInfoWithId] = []
    @State private var following: [AuthorInfoWithId] = []
    @State private var followingIDs: Set<UUID> = []
    @State private var friendIDs: Set<UUID> = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var updatingIDs: Set<UUID> = []
    /// A failed follow or unfollow. Shown as an alert so the list stays on screen.
    @State private var actionError: String?

    init(userId: UUID, initialList: ProfileFollowList) {
        self.userId = userId
        _selectedList = State(initialValue: initialList)
    }

    private var people: [AuthorInfoWithId] {
        selectedList == .followers ? followers : following
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("People", selection: $selectedList) {
                    ForEach([ProfileFollowList.followers, .following]) { list in
                        Text(list.rawValue).tag(list)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

                if isLoading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    EmptyStateView(icon: "exclamationmark.triangle", title: "Couldn’t load people",
                                   message: error, actionTitle: "Try again", tint: Theme.danger) {
                        Task { await load() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if people.isEmpty {
                    EmptyStateView(icon: "person.2",
                                   title: selectedList == .followers ? "No followers yet" : "Not following anyone",
                                   message: selectedList == .followers ? "When people follow you, they’ll show up here."
                                       : "Follow people to see their fits in your feed.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(people) { person in
                        personRow(person)
                            .listRowBackground(Theme.background)
                            .listRowSeparator(.hidden)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                swipeFollowAction(for: person)
                            }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.background)
            .navigationTitle(selectedList.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Theme.accentDeep)
                }
            }
            .task { await load() }
            .refreshable { await load() }
            .alert("Couldn’t update", isPresented: Binding(
                get: { actionError != nil },
                set: { if !$0 { actionError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actionError ?? "")
            }
        }
    }

    private func personRow(_ person: AuthorInfoWithId) -> some View {
        HStack(spacing: 12) {
            AvatarView(url: person.avatarUrl, nickname: person.nickname, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(person.nickname ?? "Style lover")
                    .font(Theme.bodyEmphasis)
                    .foregroundStyle(Theme.ink)
                Text(person.accountCode)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.mutedForeground)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            followButton(for: person)
        }
        .padding(.vertical, 4)
    }

    /// Same action as the row's button, one swipe away.
    @ViewBuilder
    private func swipeFollowAction(for person: AuthorInfoWithId) -> some View {
        let isFollowing = followingIDs.contains(person.id)
        Button {
            Task { await setFollowing(!isFollowing, person: person) }
        } label: {
            Label(isFollowing ? "Unfollow" : "Follow", systemImage: isFollowing ? "person.badge.minus" : "person.badge.plus")
        }
        .tint(isFollowing ? Theme.mutedForeground : Theme.accentDeep)
        .disabled(updatingIDs.contains(person.id))
    }

    @ViewBuilder
    private func followButton(for person: AuthorInfoWithId) -> some View {
        if friendIDs.contains(person.id) {
            Label("Friends", systemImage: "person.2.fill")
                .font(Theme.label)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 16)
                .frame(minHeight: Theme.minTapSize)
                .background(Capsule(style: .continuous).fill(Theme.muted)
                    .overlay(Capsule(style: .continuous).stroke(Theme.controlBorder, lineWidth: 1)))
                .accessibilityLabel("Friends with \(person.nickname ?? "user")")
        } else {
            followToggle(for: person)
        }
    }

    @ViewBuilder
    private func followToggle(for person: AuthorInfoWithId) -> some View {
        let isFollowing = followingIDs.contains(person.id)
        Button {
            Task { await setFollowing(!isFollowing, person: person) }
        } label: {
            HStack(spacing: 5) {
                if isFollowing {
                    Image(systemName: "checkmark").font(.caption.weight(.bold)).accessibilityHidden(true)
                }
                Text(isFollowing ? "Following" : "Follow")
                    .font(Theme.label)
            }
            .foregroundStyle(isFollowing ? Theme.ink : Color.white)
            .padding(.horizontal, 16)
            .frame(minHeight: Theme.minTapSize)
            .background {
                if isFollowing {
                    Capsule(style: .continuous).fill(Theme.muted)
                        .overlay(Capsule(style: .continuous).stroke(Theme.controlBorder, lineWidth: 1))
                } else {
                    Capsule(style: .continuous).fill(Theme.heroGradient)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        // No `.disabled` while the request runs: `setFollowing` already ignores repeat taps,
        // and dimming would make the just-flipped pill look unsure.
        .buttonStyle(InstantPressStyle())
        .motionSafeAnimation(Theme.snap, value: isFollowing)
        .accessibilityLabel(isFollowing ? "Following \(person.nickname ?? "user")" : "Follow \(person.nickname ?? "user")")
        .accessibilityHint(isFollowing ? "Double tap to unfollow" : "Double tap to follow")
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        async let followerTask = API.fetchFollowerIDs(userId: userId)
        async let followingTask = API.fetchFollowingIDs(userId: userId)
        async let friendsTask = API.fetchFriendIDs(userId: userId)
        do {
            // Friendships are mutual, so friends appear in both lists.
            let fetchedFriends = try await friendsTask
            let fetchedFollowers = try await followerTask.union(fetchedFriends)
            let fetchedFollowing = try await followingTask.union(fetchedFriends)
            friendIDs = fetchedFriends
            async let followerProfilesTask = API.fetchProfiles(ids: Array(fetchedFollowers))
            async let followingProfilesTask = API.fetchProfiles(ids: Array(fetchedFollowing))
            let fetchedFollowerProfiles = try await followerProfilesTask
            let fetchedFollowingProfiles = try await followingProfilesTask
            followers = fetchedFollowerProfiles.sorted { ($0.nickname ?? "").localizedCaseInsensitiveCompare($1.nickname ?? "") == .orderedAscending }
            following = fetchedFollowingProfiles.sorted { ($0.nickname ?? "").localizedCaseInsensitiveCompare($1.nickname ?? "") == .orderedAscending }
            followingIDs = fetchedFollowing
        } catch is CancellationError {
            return
        } catch {
            self.error = "Couldn’t load your people. Pull to refresh and try again."
        }
    }

    /// The button flips at once and rolls back if the server refuses. The Following list
    /// itself changes only once the server agrees, so a row never vanishes and comes back.
    private func setFollowing(_ shouldFollow: Bool, person: AuthorInfoWithId) async {
        guard !updatingIDs.contains(person.id) else { return }
        updatingIDs.insert(person.id)
        defer { updatingIDs.remove(person.id) }
        followingIDs = applying(shouldFollow, person.id, to: followingIDs)
        Haptics.selection()
        do {
            try await API.setFollowing(shouldFollow, followerId: userId, followingId: person.id)
            following = shouldFollow
                ? (following.contains { $0.id == person.id } ? following : following + [person])
                : following.filter { $0.id != person.id }
            appState.contentDidChange()
        } catch {
            followingIDs = applying(!shouldFollow, person.id, to: followingIDs)
            Haptics.error()
            actionError = shouldFollow
                ? "Couldn’t follow \(person.nickname ?? "this person"). Please try again."
                : "Couldn’t unfollow \(person.nickname ?? "this person"). Please try again."
        }
    }

    private func applying(_ follow: Bool, _ id: UUID, to ids: Set<UUID>) -> Set<UUID> {
        follow ? ids.union([id]) : ids.subtracting([id])
    }
}
