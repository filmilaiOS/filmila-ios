import SwiftUI

struct CommunityPostCard: View {
    let post: ForumPost
    let badgeColor: Color

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    private var hasImage: Bool {
        guard let imageUrl = post.imageUrl?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !imageUrl.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Group {
                    if let avatarURL = post.socialIdentity?.avatarURL {
                        CachedAsyncImage(url: avatarURL).clipShape(Circle())
                    } else {
                        Circle().fill(badgeColor.opacity(0.14))
                            .overlay { Text(String(post.displayAuthorName.prefix(2))).font(.caption.bold()).foregroundStyle(badgeColor) }
                    }
                }.frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(post.displayAuthorName).font(.subheadline.weight(.semibold)).foregroundStyle(FilmilaColors.textPrimary)
                    if let handle = CommentIdentity.publicHandle(post.socialIdentity?.username) {
                        Text(handle).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    if let date = post.createdAt {
                        Text(date, style: .relative).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                    }
                }
                Spacer(minLength: 44)
            }
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(post.title).font(.headline).foregroundStyle(FilmilaColors.textPrimary).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if let content = post.content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(content).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary).lineSpacing(4).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if hasImage {
                    Color.clear.aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay { CachedAsyncImage(url: post.imageUrl, contentMode: .fill) }
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text(CommunityCategory.name(post.displayCategoryName, locale: locale)).font(.caption.weight(.medium))
                    .foregroundStyle(badgeColor).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(badgeColor.opacity(0.12), in: Capsule())
                Spacer(minLength: 0)
                if post.displayLikeCount > 0 {
                    Label("\(post.displayLikeCount)", systemImage: "heart")
                        .foregroundStyle(FilmilaColors.textSecondary)
                }
                if post.displayCommentCount > 0 {
                    Label("\(post.displayCommentCount)", systemImage: "bubble.left")
                        .foregroundStyle(FilmilaColors.textSecondary)
                }
                Label(locale.language.languageCode?.identifier == "ar" ? "اقرأ وانضم للنقاش" : "Read & discuss", systemImage: "arrow.forward")
                    .foregroundStyle(FilmilaColors.accent)
            }.font(.caption.weight(.medium))
        }
        .multilineTextAlignment(.leading)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(FilmilaColors.cardBorder))
    }
}

enum CommunityCategory {
    static func name(_ name: String, locale: Locale) -> String {
        guard locale.language.languageCode?.identifier == "ar" else { return name }
        return ["General": "نقاش عام", "Filmmaking": "صناعة الأفلام", "Film Ideas": "أفكار الأفلام", "Screenwriting": "كتابة السيناريو", "Film Analysis": "تحليل الأفلام", "Acting & Casting": "التمثيل", "Announcements": "الإعلانات", "Collaborations": "التعاون", "Reviews": "المراجعات"][name] ?? name
    }
}
