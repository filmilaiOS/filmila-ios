import Foundation
import Supabase

protocol ProgressRepositoryProtocol: AnyObject {
    @MainActor func enqueueProgress(filmId: Int, seconds: Int, viewerID: UUID)
    func fetchProgress(filmId: Int) async throws -> FilmProgress?
    func fetchContinueWatching() async throws -> [FilmProgress]
}

final class LiveProgressRepository: ProgressRepositoryProtocol {
    private static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private var client: SupabaseClient { SupabaseManager.shared.client }

    private func currentUserId() async throws -> UUID {
        try await client.auth.session.user.id
    }

    private struct ProgressKey: Hashable {
        let filmId: Int
        let viewerID: UUID
    }

    // One writer for the shared repository. Slow requests are coalesced, not
    // launched concurrently or allowed to overwrite a newer local sample.
    @MainActor private var pending: [ProgressKey: Int] = [:]
    @MainActor private var writer: Task<Void, Never>?

    @MainActor
    func enqueueProgress(filmId: Int, seconds: Int, viewerID: UUID) {
        guard seconds > 0 else { return }
        pending[ProgressKey(filmId: filmId, viewerID: viewerID)] = seconds
        guard writer == nil else { return }
        writer = Task { [weak self] in
            guard let self else { return }
            defer { self.writer = nil }
            while let entry = self.pending.first {
                self.pending.removeValue(forKey: entry.key)
                do {
                    try await self.saveProgress(filmId: entry.key.filmId, seconds: entry.value,
                                                viewerID: entry.key.viewerID)
                } catch {
                    // Retry once for transient failures; a newer position always wins.
                    guard (try? await self.currentUserId()) == entry.key.viewerID,
                          self.pending[entry.key] == nil else { continue }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard self.pending[entry.key] == nil else { continue }
                    try? await self.saveProgress(filmId: entry.key.filmId, seconds: entry.value,
                                                 viewerID: entry.key.viewerID)
                }
            }
        }
    }

    private func saveProgress(filmId: Int, seconds: Int, viewerID: UUID) async throws {
        guard try await currentUserId() == viewerID else { throw CancellationError() }
        let existing = try await fetchProgress(filmId: filmId, viewerID: viewerID)
        guard try await currentUserId() == viewerID else { throw CancellationError() }
        let row = FilmProgressUpsert(
            id: (existing?.id ?? UUID()).uuidString,
            userId: viewerID.uuidString,
            filmId: filmId,
            progressSeconds: seconds,
            completedAt: existing?.completedAt.map { Self.iso8601.string(from: $0) },
            updatedAt: Self.iso8601.string(from: Date())
        )
        try await client.from("film_progress")
            .upsert(row, onConflict: "viewer_id,film_id")
            .execute()
    }

    func fetchProgress(filmId: Int) async throws -> FilmProgress? {
        let userId = try await currentUserId()
        let progress = try await fetchProgress(filmId: filmId, viewerID: userId)
        guard try await currentUserId() == userId else { throw CancellationError() }
        return progress
    }

    private func fetchProgress(filmId: Int, viewerID: UUID) async throws -> FilmProgress? {
        let rows: [FilmProgress] = try await client.from("film_progress")
            .select()
            .eq("viewer_id", value: viewerID.uuidString)
            .eq("film_id", value: filmId)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    func fetchContinueWatching() async throws -> [FilmProgress] {
        let userId = try await currentUserId()
        return try await client.from("film_progress")
            .select()
            .eq("viewer_id", value: userId.uuidString)
            .order("updated_at", ascending: false)
            .limit(10)
            .execute()
            .value
    }

    private struct FilmProgressUpsert: Encodable {
        let id: String
        let userId: String
        let filmId: Int
        let progressSeconds: Int
        let completedAt: String?
        let updatedAt: String

        enum CodingKeys: String, CodingKey {
            case id
            case userId = "viewer_id"
            case filmId = "film_id"
            case progressSeconds = "progress_seconds"
            case completedAt = "completed_at"
            case updatedAt = "updated_at"
        }
    }
}
