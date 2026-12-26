import Foundation
import Supabase

protocol NotificationsRepositoryProtocol: AnyObject {
    func fetchNotifications(userId: UUID) async throws -> [InboxNotification]
    func markRead(notificationId: UUID, userId: UUID) async throws
}

final class LiveNotificationsRepository: NotificationsRepositoryProtocol {
    private var client: SupabaseClient { SupabaseManager.shared.client }

    private func currentUserId() async throws -> UUID {
        try await client.auth.session.user.id
    }

    func fetchNotifications(userId: UUID) async throws -> [InboxNotification] {
        guard try await currentUserId() == userId else { throw CancellationError() }
        let rows: [InboxNotification] = try await client.from("notifications")
            .select()
            .eq("user_id", value: userId.uuidString)
            .order("created_at", ascending: false)
            .execute()
            .value
        guard client.auth.currentSession?.user.id == userId else { throw CancellationError() }
        return rows
    }

    func markRead(notificationId: UUID, userId: UUID) async throws {
        guard try await currentUserId() == userId else { throw CancellationError() }
        guard client.auth.currentSession?.user.id == userId else { throw CancellationError() }
        struct Updated: Decodable { let id: UUID; let user_id: UUID }
        let rows: [Updated] = try await client.from("notifications")
            .update(["is_read": AnyJSON.bool(true)])
            .eq("id", value: notificationId.uuidString)
            .eq("user_id", value: userId.uuidString)
            .select("id,user_id")
            .execute().value
        guard client.auth.currentSession?.user.id == userId else { throw CancellationError() }
        guard rows.count == 1, rows.first?.id == notificationId, rows.first?.user_id == userId else {
            throw CancellationError()
        }
    }
}
