import Foundation
import Supabase

struct ForumBlockedUser: Identifiable {
    let id: UUID
    let displayName: String
}

enum ForumSafetyError: LocalizedError {
    case signInRequired
    case cannotBlockSelf

    var errorDescription: String? {
        switch self {
        case .signInRequired: return String(localized: "safety_sign_in_required")
        case .cannotBlockSelf: return String(localized: "safety_cannot_block_self")
        }
    }
}

/// Uses the same RLS-protected moderation tables as Filmila Hub on the web.
final class ForumSafetyService {
    static let shared = ForumSafetyService()
    private var client: SupabaseClient { SupabaseManager.shared.client }

    private func userId() async throws -> UUID {
        do { return try await client.auth.session.user.id }
        catch { throw ForumSafetyError.signInRequired }
    }

    private func requireCurrent(_ expected: UUID) throws {
        guard client.auth.currentSession?.user.id == expected else { throw ForumSafetyError.signInRequired }
    }

    private func blockedIds(for viewer: UUID, table: String) async throws -> Set<UUID> {
        try requireCurrent(viewer)
        struct Row: Decodable { let blocked_id: UUID }
        let rows: [Row] = try await client.from(table)
            .select("blocked_id")
            .eq("blocker_id", value: viewer.uuidString)
            .execute().value
        try requireCurrent(viewer)
        return Set(rows.map(\.blocked_id))
    }

    func blockedIds() async throws -> Set<UUID> {
        let viewer = try await userId()
        return try await blockedIds(for: viewer, table: "forum_user_blocks")
    }

    /// Both moderation sources belong to the same account. Fail closed on session changes.
    func hiddenAuthors() async throws -> Set<UUID> {
        guard let viewer = client.auth.currentSession?.user.id else { return [] }
        async let forum = blockedIds(for: viewer, table: "forum_user_blocks")
        async let social = blockedIds(for: viewer, table: "social_user_blocks")
        let (forumIDs, socialIDs) = try await (forum, social)
        try requireCurrent(viewer)
        return forumIDs.union(socialIDs)
    }

    func blockedUsers() async throws -> [ForumBlockedUser] {
        let viewer = try await userId()
        async let forum = blockedIds(for: viewer, table: "forum_user_blocks")
        async let social = blockedIds(for: viewer, table: "social_user_blocks")
        let (forumIDs, socialIDs) = try await (forum, social)
        try requireCurrent(viewer)
        let ids = forumIDs.union(socialIDs)
        guard !ids.isEmpty else { return [] }

        // Keep inaccessible records visible. Resolve social names only from the public
        // social profile, so a legacy alias does not expose the underlying primary name.
        var names: [UUID: String] = [:]
        struct ProfileRow: Decodable { let id: UUID; let display_name: String? }
        struct SocialRow: Decodable { let user_id: UUID; let display_name: String? }
        if !forumIDs.isEmpty {
            do {
                let rows: [ProfileRow] = try await client.from("profiles")
                    .select("id,display_name").in("id", values: forumIDs.map(\.uuidString)).execute().value
                for row in rows {
                    if let name = row.display_name, !name.isEmpty { names[row.id] = name }
                }
            } catch { /* retain the blocked IDs even without names */ }
        }
        try requireCurrent(viewer)
        if !socialIDs.isEmpty {
            do {
                let rows: [SocialRow] = try await client.from("social_profiles")
                    .select("user_id,display_name").in("user_id", values: socialIDs.map(\.uuidString)).execute().value
                for row in rows {
                    if let name = row.display_name, !name.isEmpty { names[row.user_id] = name }
                }
            } catch { /* retain the blocked IDs even without names */ }
        }
        try requireCurrent(viewer)
        return ids.sorted { $0.uuidString < $1.uuidString }.map {
            ForumBlockedUser(id: $0, displayName: names[$0] ?? String(localized: "safety_unknown_user"))
        }
    }

    func block(_ authorId: UUID) async throws {
        let user = try await userId()
        guard user != authorId else { throw ForumSafetyError.cannotBlockSelf }
        struct Row: Encodable { let blocker_id: UUID; let blocked_id: UUID }
        do {
            try await client.from("forum_user_blocks")
                .insert(Row(blocker_id: user, blocked_id: authorId)).execute()
        } catch {
            // Duplicate blocks are already successful; do not suppress other errors.
            if !String(describing: error).contains("23505") { throw error }
        }
    }

    /// Explicit "unblock everywhere" action. If either request fails, the UI reloads
    /// the remaining records rather than claiming the entire action succeeded.
    func unblock(_ authorId: UUID, expectedViewer: UUID) async throws {
        let user = try await userId()
        guard user == expectedViewer else { throw ForumSafetyError.signInRequired }
        for table in ["forum_user_blocks", "social_user_blocks"] {
            try requireCurrent(user)
            try await client.from(table)
                .delete()
                .eq("blocker_id", value: user.uuidString)
                .eq("blocked_id", value: authorId.uuidString)
                .execute()
        }
        try requireCurrent(user)
    }

    func report(postId: Int? = nil, commentId: Int? = nil, reason: String) async throws {
        let user = try await userId()
        struct Report: Encodable {
            let reporter_id: UUID
            let post_id: Int?
            let comment_id: Int?
            let reason: String
        }
        try await client.from("forum_reports").insert(
            Report(reporter_id: user, post_id: postId, comment_id: commentId, reason: reason)
        ).execute()
    }
}
