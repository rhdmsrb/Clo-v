import Foundation
import Observation
import Supabase

/// Observable, not ObservableObject: views redraw only when a property they read
/// changes, rather than every subscriber (all four tabs stay mounted) on any change.
@MainActor
@Observable
final class AppState {
    /// Invalidates visible lists after successful content mutations.
    private(set) var contentRevision = 0
    private(set) var homeFeedRevision = 0

    /// Local vote updates still invalidate other screens that show engagement.
    func contentDidChange(reloadHomeFeed: Bool = true) {
        if reloadHomeFeed { homeFeedRevision += 1 }
        contentRevision += 1
    }

    var session: Session?
    var profile: Profile?
    var isBootstrapping = true
    private(set) var isLoadingProfile = false
    private(set) var profileLoadError: String?
    #if DEBUG
    private(set) var profileLoadDebugError: String?
    #endif
    /// True after the user opens a password-reset link; RootView shows
    /// NewPasswordView until a new password is saved or they back out.
    var isRecoveringPassword = false
    @ObservationIgnored private var lastSessionCheck: Date?

    /// Set from a `clov://vote/<id>` link (see .onOpenURL in CLOVApp) —
    /// MainTabView presents FitCheckDetailView for it. Not in the
    /// original CLAUDE.md scope; added on request alongside the
    /// per-post share link.
    var deepLinkFitCheckId: UUID?

    // Only a real Supabase session can authorize backend writes.
    var isSignedIn: Bool { session != nil }

    var isOnboarded: Bool { profile?.isOnboarded ?? false }

    var email: String? { session?.user.email }

    /// Last user id seen on a session. In-flight tasks and view bodies can
    /// outlive sign-out by a frame; they keep the old id (the server rejects
    /// the request without a session) instead of crashing the app.
    @ObservationIgnored private var lastKnownUserId: UUID?

    /// Meaningful only while `isSignedIn`. Every screen that reads this is
    /// behind RootView's sign-in gate.
    var userId: UUID {
        session?.user.id ?? lastKnownUserId ?? UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    }

    init() {
        Log.performance.emitEvent("App state initialized")
        #if DEBUG
        if enterSampleModeIfRequested() { return }
        #endif
        Task { await listenForAuthChanges() }
    }

    /// Runs for the app's lifetime — Supabase always emits an
    /// `.initialSession` event first, which is what resolves
    /// `isBootstrapping` on a cold launch; every sign-in/out/token
    /// refresh after that flows through the same place.
    private func listenForAuthChanges() async {
        for await (event, session) in SupabaseManager.client.auth.authStateChanges {
            if event == .passwordRecovery { isRecoveringPassword = true }
            // A token refresh for the user we already have loaded must not
            // touch the profile or the UI.
            if event == .tokenRefreshed, session != nil, session?.user.id == self.session?.user.id {
                self.session = session
                continue
            }
            // Set the loading flag before publishing the authenticated session.
            // RootView must not interpret a temporarily nil profile as incomplete
            // onboarding while this request is in flight.
            isLoadingProfile = session != nil && profile?.id != session?.user.id
            profileLoadError = nil
            self.session = session
            if let session {
                lastKnownUserId = session.user.id
                await refreshProfile()
            } else {
                profile = nil
            }
            isBootstrapping = false
        }
    }

    func refreshProfile() async {
        guard let id = session?.user.id else { return }
        let interval = Log.performance.beginInterval("Profile load", id: Log.performance.makeSignpostID())
        defer { Log.performance.endInterval("Profile load", interval) }
        // Only block the UI with a spinner when there is no profile to show;
        // background refreshes must not tear down the signed-in screens.
        isLoadingProfile = profile?.id != id
        profileLoadError = nil
        #if DEBUG
        profileLoadDebugError = nil
        #endif
        defer {
            if session?.user.id == id { isLoadingProfile = false }
        }
        do {
            let fetched = try await API.fetchProfile(id: id)
            guard session?.user.id == id else { return }
            profile = fetched
        } catch {
            guard session?.user.id == id else { return }
            // A missing session is deliberately not turned into a sign-out:
            // that would hide whether it is a persistence race or an invalid
            // session. The error stays visible and retryable below.
            profileLoadError = "We couldn’t load your profile. Please try again."
            #if DEBUG
            profileLoadDebugError = String(describing: error)
            #endif
            Log.app.error("refreshProfile failed: \(error.localizedDescription)")
        }
    }

    #if DEBUG
    func clearProfileLoadErrorForUITesting() { profileLoadError = nil }
    #endif

    /// Revalidates the persisted session when the app returns to the
    /// foreground. Read `auth.session` so Supabase's session manager owns
    /// refresh coordination; manually rotating refresh tokens here can race
    /// the SDK's own auto-refresh and invalidate a just-issued token.
    func restoreSessionIfNeeded() async {
        guard let current = session else { return }
        #if DEBUG
        if SampleData.isActive { return }
        #endif
        if let lastSessionCheck, Date().timeIntervalSince(lastSessionCheck) < 60 {
            return
        }
        lastSessionCheck = Date()
        do {
            let validSession = try await SupabaseManager.client.auth.session
            guard session?.refreshToken == current.refreshToken else { return }
            guard validSession.user.id == current.user.id else {
                await signOut()
                return
            }
            session = validSession
            await refreshProfile()
        } catch {
            // A stale foreground check must not clear a newer sign-in for
            // the same account after the user logs in while refresh is pending.
            guard session?.refreshToken == current.refreshToken else { return }
            // Offline or cancelled checks say nothing about session validity;
            // keep the stored session so the user isn't logged out on reconnect.
            guard SessionCheckPolicy.shouldSignOut(after: error) else {
                Log.app.error("Session check skipped: \(error.localizedDescription)")
                return
            }
            await signOut()
        }
    }

    func signOut() async {
        // Clear the app state even if the auth service is unavailable. In
        // particular, an expired refresh token must not strand the user on
        // the profile error screen with no way back to the login form.
        // Needs the still-valid session, so it runs before the state is cleared.
        await Self.unregisterDeviceTokenWithTimeout()
        // Searches are private to this person; the next one to sign in starts clean.
        RecentSearchStore().clear(for: userId)
        isRecoveringPassword = false
        session = nil
        profile = nil
        isLoadingProfile = false
        profileLoadError = nil
        #if DEBUG
        profileLoadDebugError = nil
        #endif
        lastSessionCheck = nil
        try? await SupabaseManager.client.auth.signOut(scope: .local)
    }

    private static let deviceTokenUnregisterTimeout: Duration = .seconds(3)

    /// Best-effort push-token removal that cannot hold up logout.
    private static func unregisterDeviceTokenWithTimeout() async {
        await runBounded(timeout: deviceTokenUnregisterTimeout) {
            await API.unregisterDeviceToken()
        }
    }

    /// Immediately returns the UI to the signed-out state after the server
    /// has permanently deleted the account.
    func accountDeleted() {
        session = nil
        profile = nil
        isLoadingProfile = false
        profileLoadError = nil
        lastSessionCheck = nil
        isBootstrapping = false
    }
}
