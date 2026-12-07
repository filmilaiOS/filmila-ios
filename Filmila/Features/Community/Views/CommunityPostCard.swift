import SwiftUI

struct CommunityPostCard: View {
    let post: ForumPost
    let badgeColor: Color

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    private var hasImage: Bool {
        guard let imageUrl = post.imageUrl?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !imageUrl.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle().fill(badgeColor.opacity(0.14))
                    .overlay { Text(String(post.displayAuthorName.prefix(2))).font(.caption.bold()).foregroundStyle(badgeColor) }
                    .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(post.displayAuthorName).font(.subheadline.weight(.semibold)).foregroundStyle(FilmilaColors.textPrimary)
                    if let date = post.createdAt {
                        Text(date, style: .relative).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                    }
                }
                Spacer(minLength: 44)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(post.title).font(.headline).foregroundStyle(FilmilaColors.textPrimary).lineLimit(3)
                    if let content = post.content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(content).font(.subheadline).foregroundStyle(FilmilaColors.textSecondary).lineLimit(4)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if hasImage {
                    CachedAsyncImage(url: post.imageUrl)
                        .frame(width: 100, height: 86).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            HStack(spacing: 14) {
                Text(post.displayCategoryName).font(.caption.weight(.medium))
                    .foregroundStyle(badgeColor).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(badgeColor.opacity(0.14), in: Capsule())
                Spacer(minLength: 0)
                if post.displayLikeCount > 0 { Label("\(post.displayLikeCount)", systemImage: "heart") }
                if post.displayCommentCount > 0 { Label("\(post.displayCommentCount)", systemImage: "bubble.right") }
                else { Image(systemName: "bubble.right") }
            }.font(.caption).foregroundStyle(FilmilaColors.textSecondary)
        }
        .multilineTextAlignment(.leading)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(FilmilaColors.cardBorder))
    }
}
