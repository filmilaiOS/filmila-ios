import Combine
import Foundation

@MainActor
final class NotificationsViewModel: ObservableObject {
    @Published private(set) var items: [InboxNotification] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let repo: NotificationsRepositoryProtocol
    private let auth: AuthServiceProtocol
    private var viewer: UUID?
    private var generation = UUID()
    private var reading: Set<UUID> = []

    init(container: AppContainer) {
        repo = container.notificationsRepo
        auth = container.authService
    }

    func load() async {
        let current = auth.session?.user.id
        if current != viewer {
            items = []; reading = []; viewer = current
        }
        let request = UUID()
        generation = request
        guard let current else { isLoading = false; errorMessage = nil; return }
        isLoading = true
        errorMessage = nil
        defer { if generation == request { isLoading = false } }
        do {
            let result = try await repo.fetchNotifications(userId: current)
            guard !Task.isCancelled, generation == request, auth.session?.user.id == current else { return }
            items = result.filter { $0.userId == current }
        } catch {
            guard !Task.isCancelled, generation == request, auth.session?.user.id == current else { return }
            errorMessage = String(localized: "notifications_failed")
        }
    }

    func markRead(_ notification: InboxNotification) async {
        guard let current = viewer, auth.session?.user.id == current,
              notification.userId == current,
              items.contains(where: { $0.id == notification.id && !$0.isRead }),
              !reading.contains(notification.id) else { return }
        reading.insert(notification.id)
        defer { if viewer == current { reading.remove(notification.id) } }
        do {
            try await repo.markRead(notificationId: notification.id, userId: current)
            guard auth.session?.user.id == current, viewer == current else { return }
            if let index = items.firstIndex(where: { $0.id == notification.id }) {
                items[index].isRead = true
            }
        } catch {
            guard auth.session?.user.id == current, viewer == current else { return }
            errorMessage = String(localized: "notifications_update_failed")
        }
    }
}
