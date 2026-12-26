import Foundation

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
