import SwiftUI

/// Shared visual treatment for film comments, forum comments, and social replies.
struct CommentAuthorCard<Trailing: View>: View {
    let displayName: String?
    let username: String?
    let avatarURL: String?
    let createdAt: Date?
    let content: String
    let isOwn: Bool
    let onProfile: (() -> Void)?
    let trailing: Trailing

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    init(displayName: String?, username: String? = nil, avatarURL: String? = nil,
         createdAt: Date?, content: String, isOwn: Bool = false, onProfile: (() -> Void)? = nil,
         @ViewBuilder trailing: () -> Trailing) {
        self.displayName = displayName
        self.username = username
        self.avatarURL = avatarURL
        self.createdAt = createdAt
        self.content = content
        self.isOwn = isOwn
        self.onProfile = onProfile
        self.trailing = trailing()
    }

    private var ar: Bool { locale.language.languageCode?.identifier == "ar" }
    private var name: String {
        CommentIdentity.displayName([displayName]) ?? (isOwn ? (ar ? "أنت" : "You") : (ar ? "عضو فلميلا" : "Filmila member"))
    }

    private var timestamp: String? {
        guard let createdAt else { return nil }
        let now = Date()
        if abs(createdAt.timeIntervalSince(now)) < 5 { return ar ? "الآن" : "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: createdAt, relativeTo: now)
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(FilmilaColors.cinemaCyan.opacity(0.11))
            if let avatarURL, let url = URL(string: avatarURL),
               let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil {
                CachedAsyncImage(url: avatarURL, placeholderSymbol: "person.crop.circle.fill")
            } else {
                Text(CommentIdentity.initials(name))
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.cinemaCyan)
            }
        }
        .frame(width: 42, height: 42)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(FilmilaColors.cinemaCyan.opacity(0.22), lineWidth: 1))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var metadata: some View {
        if let handle = CommentIdentity.publicHandle(username) {
            Text(handle)
                .environment(\.layoutDirection, .leftToRight)
                .lineLimit(1)
        }
        if let timestamp {
            Text(timestamp)
                .lineLimit(1)
        }
    }

    private var identity: some View {
        HStack(alignment: .top, spacing: 10) {
            avatar
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if CommentIdentity.publicHandle(username) != nil || timestamp != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { metadata }
                        VStack(alignment: .leading, spacing: 3) { metadata }
                    }
                    .font(.filmilaCaption)
                    .foregroundStyle(FilmilaColors.textMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                if let onProfile {
                    Button(action: onProfile) { identity }
                        .buttonStyle(.plain)
                        .accessibilityHint(ar ? "عرض الحساب" : "View profile")
                } else {
                    identity
                }
                trailing
            }
            Text(content)
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textPrimary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, typeSize.isAccessibilitySize ? 0 : 52)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(FilmilaColors.cardBorder, lineWidth: 1))
    }
}

struct CommentCell: View {
    let comment: CommentDisplay
    var currentProfile: Profile? = nil
    var canDelete: Bool = false
    var onDelete: (() -> Void)? = nil
    @Environment(\.locale) private var locale

    private var ownProfile: Profile? {
        guard canDelete, currentProfile?.id == comment.userId else { return nil }
        return currentProfile
    }

    var body: some View {
        CommentAuthorCard(
            displayName: CommentIdentity.displayName([comment.authorDisplayName, ownProfile?.resolvedDisplayName]),
            username: comment.authorUsername,
            avatarURL: comment.authorUsername != nil ? comment.authorAvatarURL : (comment.authorAvatarURL ?? ownProfile?.avatarUrl),
            createdAt: comment.createdAt,
            content: comment.content,
            isOwn: canDelete
        ) {
            if canDelete, let onDelete {
                Menu {
                    Button(role: .destructive, action: onDelete) {
                        Label(locale.language.languageCode?.identifier == "ar" ? "حذف التعليق" : "Delete comment", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(locale.language.languageCode?.identifier == "ar" ? "خيارات التعليق" : "Comment options")
            }
        }
    }
}

#if DEBUG
#Preview {
    VStack {
        CommentAuthorCard(displayName: "مقرن", username: "megren", createdAt: Date(),
                          content: "فيلم جميل وتصويره رائع.", isOwn: true) { EmptyView() }
        CommentCell(comment: CommentDisplay(id: UUID(), filmId: 1, userId: UUID(),
            content: "Beautiful cinematography and pacing.", createdAt: Date().addingTimeInterval(-7200),
            authorDisplayName: "Jamal H"))
    }
    .padding()
    .background(FilmilaColors.background)
    .preferredColorScheme(.dark)
}
#endif
