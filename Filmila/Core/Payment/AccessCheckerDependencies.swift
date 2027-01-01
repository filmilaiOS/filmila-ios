import Foundation
import Supabase

// MARK: - Session + payment queries (injectable for tests)

protocol AuthSessionUserIdProviding: Sendable {
    func currentUserId() async throws -> UUID?
}

protocol AuthSessionEmailProviding: Sendable {
    func currentUserEmail() async throws -> String?
}

protocol FilmPaymentCompletedQuerying: Sendable {
    func hasCompletedPayment(filmId: Int, viewerId: UUID) async throws -> Bool
}

final class SupabaseAuthSessionUserIdProvider: AuthSessionUserIdProviding, @unchecked Sendable {
    private var client: SupabaseClient { SupabaseManager.shared.client }

    func currentUserId() async throws -> UUID? {
        do { return try await client.auth.session.user.id }
        catch AuthError.sessionMissing {
            let signedIn = await MainActor.run { LiveAppContainer.shared?.sharedAuthService.session != nil }
            if signedIn { throw AuthError.sessionMissing }
            return nil
        }
    }
}

final class SupabaseAuthSessionEmailProvider: AuthSessionEmailProviding, @unchecked Sendable {
    private var client: SupabaseClient { SupabaseManager.shared.client }

    func currentUserEmail() async throws -> String? {
        do { return try await client.auth.session.user.email }
        catch AuthError.sessionMissing {
            let signedIn = await MainActor.run { LiveAppContainer.shared?.sharedAuthService.session != nil }
            if signedIn { throw AuthError.sessionMissing }
            return nil
        }
    }
}

private struct FilmPaymentIdRow: Decodable {
    let id: UUID
}

final class SupabaseFilmPaymentCompletedQuery: FilmPaymentCompletedQuerying, @unchecked Sendable {
    private var client: SupabaseClient { SupabaseManager.shared.client }

    func hasCompletedPayment(filmId: Int, viewerId: UUID) async throws -> Bool {
        let rows: [FilmPaymentIdRow] = try await client
            .from("film_payments")
            .select("id")
            .eq("film_id", value: filmId)
            .eq("viewer_id", value: viewerId.uuidString)
            .eq("status", value: "completed")
            .limit(1)
            .execute()
            .value
        return !rows.isEmpty
    }
}

protocol FilmV2EntitlementQuerying: Sendable {
    func hasActiveTicket(filmId: Int, viewerId: UUID) async throws -> Bool
}

final class SupabaseFilmV2EntitlementQuery: FilmV2EntitlementQuerying, @unchecked Sendable {
    func hasActiveTicket(filmId: Int, viewerId: UUID) async throws -> Bool {
        let client = SupabaseManager.shared.client
        let session = try await client.auth.session
        guard session.user.id == viewerId else { return false }
        let status: String = try await client.rpc("filmila_v2_entitlement_status",
                                                   params: ["p_film": filmId]).execute().value
        guard client.auth.currentSession?.user.id == viewerId else { throw CancellationError() }
        return status == "ACTIVE"
    }
}
