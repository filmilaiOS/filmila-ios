import Foundation

struct Profile: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let role: String
    let fullName: String?
    let displayName: String?
    let email: String?
    let avatarUrl: String?
    let apnsToken: String?

    enum CodingKeys: String, CodingKey {
        case id
        case role
        case fullName = "full_name"
        case displayName = "display_name"
        case email
        case avatarUrl = "avatar_url"
        case apnsToken = "apns_token"
    }

    /// The primary profiles.display_name is authoritative; full_name is legacy fallback.
    var resolvedDisplayName: String? {
        for candidate in [displayName, fullName] {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    /// A name safe to offer for public Social use (matches the existing database size limit).
    /// Never manufacture a name from the email, a UUID, or a secondary profile.
    static func publicSocialName(_ raw: String?) -> String? {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name.unicodeScalars.count <= 40,
              !name.contains("@"), UUID(uuidString: name) == nil,
              name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return name
    }

    var normalizedRole: String {
        role.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}
