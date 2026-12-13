import Combine
import Foundation
import Supabase

func isTransientNetworkFailure(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if error is URLError { return true }
    let ns = error as NSError
    if ns.domain == NSURLErrorDomain { return true }
    if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
        return isTransientNetworkFailure(underlying)
    }
    return false
}

enum AuthServiceError: LocalizedError, Equatable {
    case viewerRoleRequired
    case profileNotFound
    case notSignedIn
    case accountDeletionUnavailable

    var errorDescription: String? {
        switch self {
        case .viewerRoleRequired:
            return String(localized: "auth_error_viewer_only")
        case .profileNotFound:
            return String(localized: "auth_error_profile_not_found")
        case .notSignedIn:
            return String(localized: "profile_delete_account_not_signed_in")
        case .accountDeletionUnavailable:
            return String(localized: "profile_delete_account_unavailable")
        }
    }
}

enum AuthViewerRoleValidator {
    static func matchesAccount(candidate: UUID, profile: UUID, current: UUID?) -> Bool {
        candidate == profile && profile == current
    }

    /// Throws `AuthServiceError.viewerRoleRequired` when the profile role is not allowed for this app.
    static func requireAllowedProfileRole(_ rawRole: String) throws {
        let normalized = rawRole.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalized == "VIEWER" || normalized == "FILMMAKER" else {
            throw AuthServiceError.viewerRoleRequired
        }
    }
}

protocol AuthServiceProtocol: AnyObject {
    func login(email: String, password: String) async throws
    func register(email: String, password: String, fullName: String) async throws
    func restoreSession() async
    func signOut() async throws
    var session: Session? { get }
    var profile: Profile? { get }
    /// Convenience for UI (e.g. profile header).
    var userEmail: String? { get }
    var isLoading: Bool { get }
    var currentToken: String? { get }
    /// Reloads `profile` from Supabase when a session exists (e.g. profile sheet opened).
    func refreshProfile() async
    /// Requests server-side account deletion, then clears the local session.
    func deleteAccount() async throws
}

final class AuthService: AuthServiceProtocol, ObservableObject {
    @Published private(set) var session: Session?
    @Published private(set) var profile: Profile?
    @Published private(set) var isLoading: Bool = true
    @Published private(set) var needsRestoreRetry = false
    @MainActor private var restoreGeneration = 0
    @MainActor private var restoring = false

    private let supabaseManager: SupabaseManager

#if DEBUG
    /// Overrides `userEmail` for SwiftUI previews when no `Session` is constructed.
    private var previewUserEmailOverride: String?
#endif

    init(supabaseManager: SupabaseManager = .shared) {
        self.supabaseManager = supabaseManager
    }

    var currentToken: String? {
        session?.accessToken
    }

    /// Updates the published session after a Supabase SDK refresh triggered outside AuthService (e.g. APIClient).
    @MainActor
    func syncPublishedSession(_ session: Session) {
        guard self.session?.user.id == session.user.id else { return }
#if DEBUG
        print("[FilmilaAuth] session synced from external refresh (APIClient) userId=\(session.user.id.uuidString)")
#endif
        self.session = session
    }

    var userEmail: String? {
#if DEBUG
        if let previewUserEmailOverride { return previewUserEmailOverride }
#endif
        return session?.user.email
    }

#if DEBUG
    /// Applies a signed-in snapshot without touching Supabase (previews only).
    func applyPreviewSignedInState(userEmail: String, profile: Profile) {
        previewUserEmailOverride = userEmail
        self.session = nil
        self.profile = profile
        self.isLoading = false
    }

    func clearPreviewOverrides() {
        previewUserEmailOverride = nil
    }
#endif

    func login(email: String, password: String) async throws {
#if DEBUG
        await MainActor.run { self.previewUserEmailOverride = nil }
#endif
        let request = await startAuthentication()
        let newSession = try await supabaseManager.client.auth.signIn(email: email, password: password)
        do {
            try await publishValidated(newSession, request: request)
#if DEBUG
            let publishedSession = await MainActor.run { self.session }
            let role = await MainActor.run { self.profile?.role ?? "(no profile yet)" }
            print("[FilmilaAuth] login succeeded — userId=\(newSession.user.id.uuidString) publishedSession=\(publishedSession != nil ? "set" : "nil") profile.role=\(role)")
#endif
        } catch {
            await MainActor.run {
                guard request == self.restoreGeneration else { return }
                self.clearPublishedAuthState(reason: "login loadProfile failed")
            }
            throw error
        }
    }

    func register(email: String, password: String, fullName: String) async throws {
#if DEBUG
        await MainActor.run { self.previewUserEmailOverride = nil }
#endif
        let request = await startAuthentication()
        let response = try await supabaseManager.client.auth.signUp(
            email: email,
            password: password,
            data: ["full_name": AnyJSON.string(fullName)]
        )
        if let newSession = response.session {
            do {
                try await publishValidated(newSession, request: request)
            } catch {
                await MainActor.run {
                    guard request == self.restoreGeneration else { return }
                    self.clearPublishedAuthState(reason: "register loadProfile failed")
                }
                throw error
            }
        } else {
            await MainActor.run {
                guard request == self.restoreGeneration else { return }
                self.clearPublishedAuthState(reason: "register pending email verification (no session)")
            }
        }
    }

    @MainActor
    private func invalidateRestore() {
        restoreGeneration += 1
        needsRestoreRetry = false
    }

    @MainActor
    private func startAuthentication() -> Int {
        invalidateRestore()
        return restoreGeneration
    }

    @MainActor
    private func publishValidated(_ candidate: Session, request: Int) async throws {
        guard request == restoreGeneration else { throw CancellationError() }
        let loaded = try await loadProfile(userId: candidate.user.id)
        guard request == restoreGeneration,
              let current = supabaseManager.client.auth.currentSession,
              AuthViewerRoleValidator.matchesAccount(candidate: candidate.user.id, profile: loaded.id,
                                                      current: current.user.id) else { throw CancellationError() }
        profile = loaded
        session = current
    }

    @MainActor
    func restoreSession() async {
        guard !restoring else { return }
        restoring = true
        invalidateRestore()
        let request = restoreGeneration
        // Release the splash if the SDK is stalled during a notification cold launch.
        // Do not publish an unvalidated session or cancel the underlying SDK request.
        let watchdog = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
            guard let self, self.restoreGeneration == request, self.isLoading else { return }
            self.needsRestoreRetry = true
            self.isLoading = false
            print("[FilmilaAuth] startup watchdog released splash")
        }
        defer {
            watchdog.cancel()
            restoring = false
            if request == restoreGeneration { isLoading = false }
        }
        do {
            let current = try await supabaseManager.client.auth.session
            guard request == restoreGeneration else { return }
            if session?.user.id != current.user.id {
                clearPublishedAuthState(reason: "account transition")
            }
            try await publishValidated(current, request: request)
            if request == restoreGeneration { needsRestoreRetry = false }
        } catch {
            guard request == restoreGeneration else { return }
            if isTransientNetworkFailure(error) {
                needsRestoreRetry = true
            } else {
                needsRestoreRetry = false
                clearPublishedAuthState(reason: "session unavailable")
            }
        }
    }

    func signOut() async throws {
        await invalidateRestore()
#if DEBUG
        await MainActor.run { self.previewUserEmailOverride = nil }
#endif
        try await supabaseManager.client.auth.signOut()
        await MainActor.run {
            clearPublishedAuthState(reason: "signOut() user initiated")
        }
    }

    func deleteAccount() async throws {
        let hasSession = await MainActor.run { session != nil }
        guard hasSession else {
            throw AuthServiceError.notSignedIn
        }
        do {
            let request = try Endpoint.deleteAccount.urlRequest()
            try await APIClient.shared.performAuthorized(request)
        } catch let error as NetworkError {
            switch error {
            case .unauthorized:
                throw AuthServiceError.notSignedIn
            case .notFound:
                throw AuthServiceError.accountDeletionUnavailable
            case let .httpError(code) where code == 501 || code == 405:
                throw AuthServiceError.accountDeletionUnavailable
            default:
                throw error
            }
        }
#if DEBUG
        await MainActor.run { self.previewUserEmailOverride = nil }
#endif
        try? await supabaseManager.client.auth.signOut()
        await MainActor.run {
            clearPublishedAuthState(reason: "deleteAccount() completed")
        }
    }

    func refreshProfile() async {
        let userId = await MainActor.run { session?.user.id }
        guard let userId else { return }
        do {
            let refreshed = try await loadProfile(userId: userId)
            await MainActor.run {
                if self.session?.user.id == userId { self.profile = refreshed }
            }
        } catch {
#if DEBUG
            print("[FilmilaAuth] refreshProfile failed (session kept): \(error)")
#endif
        }
    }

    @MainActor
    private func clearPublishedAuthState(reason: String, file: StaticString = #fileID, line: UInt = #line) {
#if DEBUG
        print("[FilmilaAuth] session cleared by: \(reason) (\(file):\(line))")
#endif
        session = nil
        profile = nil
    }

    private func loadProfile(userId: UUID) async throws -> Profile {
        let loaded: Profile
        do {
            loaded = try await supabaseManager.client
                .from("profiles")
                .select()
                .eq("id", value: userId.uuidString)
                .single()
                .execute()
                .value
        } catch {
            if isTransientNetworkFailure(error) { throw error }
            throw AuthServiceError.profileNotFound
        }

#if DEBUG
        print("[FilmilaAuth] loadProfile raw role from Supabase (before role guard): \(String(reflecting: loaded.role))")
#endif

        do {
            try AuthViewerRoleValidator.requireAllowedProfileRole(loaded.role)
        } catch {
            guard supabaseManager.client.auth.currentSession?.user.id == userId else { throw CancellationError() }
            try? await supabaseManager.client.auth.signOut()
            await MainActor.run {
                self.clearPublishedAuthState(reason: "loadProfile disallowed role")
            }
            throw error
        }

        return loaded
    }
}
