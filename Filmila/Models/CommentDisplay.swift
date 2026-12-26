import Foundation
import Supabase

struct CommentDisplay: Identifiable, Equatable, Sendable {
    let id: UUID
    let filmId: Int
    let userId: UUID
    let content: String
    let createdAt: Date
    let authorDisplayName: String?
    let authorAvatarURL: String?
    let authorUsername: String?

    init(id: UUID, filmId: Int, userId: UUID, content: String, createdAt: Date,
         authorDisplayName: String?, authorAvatarURL: String? = nil, authorUsername: String? = nil) {
        self.id = id
        self.filmId = filmId
        self.userId = userId
        self.content = content
        self.createdAt = createdAt
        self.authorDisplayName = authorDisplayName
        self.authorAvatarURL = authorAvatarURL
        self.authorUsername = authorUsername
    }
}

/// Only use public display names and actual public handles; never derive either from email or UUID.
enum CommentIdentity {
    static func displayName(_ candidates: [String?]) -> String? {
        candidates.compactMap { candidate -> String? in
            guard let text = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, !text.contains("@") else { return nil }
            return text
        }.first
    }

    static func publicHandle(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              value.range(of: "^[A-Za-z0-9_]{1,40}$", options: .regularExpression) != nil else { return nil }
        return "@" + value
    }

    static func initials(_ name: String) -> String {
        let parts = name.split { $0.isWhitespace }
        return parts.prefix(2).map { String($0.prefix(1)) }.joined().uppercased()
    }
}

/// Reject a comment mutation if the account that initiated it differs from the SDK session.
enum CommentWriteIdentity {
    static func require(expected: UUID, actual: UUID?) throws {
        guard actual == expected else { throw SessionChanged() }
    }

    struct SessionChanged: LocalizedError {
        var errorDescription: String? { String(localized: "auth_error_request_failed") }
    }
}

// Retrieve the actual authors of visible replies/impressions, not just feed posters.
// Only these public fields are selected, under existing Supabase visibility rules.
struct SocialPublicCommentAuthor: Decodable, Equatable, Sendable {
    let user_id: UUID
    let display_name: String?
    let username: String?
    let avatar_url: String?

    var avatarURL: String? {
        guard let key = avatar_url, key.lowercased().hasPrefix("social/avatars/\(user_id.uuidString.lowercased())/"),
              !key.contains("..") else { return nil }
        var parts = URLComponents(string: "https://social.filmila.com/api/social-image")
        parts?.queryItems = [URLQueryItem(name: "key", value: key)]
        return parts?.url?.absoluteString
    }
}

func fetchSocialCommentAuthors(_ ids: Set<UUID>) async -> [UUID: SocialPublicCommentAuthor] {
    let values = ids.map(\.uuidString)
    var result: [UUID: SocialPublicCommentAuthor] = [:]
    for start in stride(from: 0, to: values.count, by: 100) {
        guard !Task.isCancelled else { return [:] }
        let batch = Array(values[start..<min(start + 100, values.count)])
        let rows: [SocialPublicCommentAuthor]? = try? await SupabaseManager.shared.client
            .from("social_profiles").select("user_id,display_name,username,avatar_url")
            .in("user_id", values: batch).execute().value
        for row in rows ?? [] where ids.contains(row.user_id) {
            result[row.user_id] = row
        }
    }
    return result
}
