import Foundation

/// Client-side playback entitlement checks.
/// Canonical rules (must match server): `filmila-web/docs/PLAYBACK_ACCESS_SPEC.md`
protocol AccessCheckerProtocol: AnyObject {
    func hasAccess(to film: Film) async throws -> Bool
}

final class AccessChecker: AccessCheckerProtocol {
    private let userIdProvider: AuthSessionUserIdProviding
    private let userEmailProvider: AuthSessionEmailProviding
    private let completedPayments: FilmPaymentCompletedQuerying
    private let v2Entitlements: FilmV2EntitlementQuerying

    init(
        userIdProvider: AuthSessionUserIdProviding = SupabaseAuthSessionUserIdProvider(),
        userEmailProvider: AuthSessionEmailProviding = SupabaseAuthSessionEmailProvider(),
        completedPayments: FilmPaymentCompletedQuerying = SupabaseFilmPaymentCompletedQuery(),
        v2Entitlements: FilmV2EntitlementQuerying = SupabaseFilmV2EntitlementQuery()
    ) {
        self.userIdProvider = userIdProvider
        self.userEmailProvider = userEmailProvider
        self.completedPayments = completedPayments
        self.v2Entitlements = v2Entitlements
    }

    func hasAccess(to film: Film) async throws -> Bool {
        if film.isV2 {
            guard let viewerId = try await userIdProvider.currentUserId() else { return false }
            return try await v2Entitlements.hasActiveTicket(filmId: film.id, viewerId: viewerId)
        }
        if film.isFree {
            return true
        }
        if Self.isFilmmakerOwner(film: film, userEmail: try await userEmailProvider.currentUserEmail()) {
            return true
        }
        guard let viewerId = try await userIdProvider.currentUserId() else {
            return false
        }
        return try await completedPayments.hasCompletedPayment(filmId: film.id, viewerId: viewerId)
    }

    /// Grants watch access when the signed-in account matches the film's `filmmaker` email.
    static func isFilmmakerOwner(film: Film, userEmail: String?) -> Bool {
        guard let filmmaker = film.filmmaker?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !filmmaker.isEmpty,
              let email = userEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !email.isEmpty
        else { return false }
        return email == filmmaker
    }
}
