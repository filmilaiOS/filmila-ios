import SwiftUI

struct CommentCell: View {
    let comment: CommentDisplay
    var canDelete: Bool = false
    var onDelete: (() -> Void)? = nil

    @Environment(\.locale) private var locale

    private var relativeFormatter: RelativeDateTimeFormatter {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.locale = locale
        return f
    }

    private var relativeTimestamp: String {
        let now = Date()
        let timestamp = abs(comment.createdAt.timeIntervalSince(now)) < 5 ? now : comment.createdAt
        return relativeFormatter.localizedString(for: timestamp, relativeTo: now)
    }

    private var initials: String {
        let name = comment.authorDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty {
            let fallback = String(localized: "detail_comment_anonymous")
            return String(fallback.prefix(1)).uppercased()
        }
        let parts = name.split(separator: " ")
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }

    private var displayName: String {
        if let name = comment.authorDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return String(localized: "detail_comment_anonymous")
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Text(initials)
                .font(.filmilaCaptionMd)
                .foregroundStyle(FilmilaColors.textPrimary)
                .frame(width: 40, height: 40)
                .background(FilmilaColors.surfaceBright)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Spacing.sm) {
                    Text(displayName)
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.textPrimary)
                    Text(relativeTimestamp)
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textMuted)
                    Spacer(minLength: 0)
                    if canDelete, let onDelete {
                        Menu {
                            Button(role: .destructive, action: onDelete) {
                                Label(String(localized: "community_delete_comment"), systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.filmilaBodyMedium)
                                .foregroundStyle(FilmilaColors.textSecondary)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(Text(String(localized: "detail_comment_options")))
                    }
                }
                Text(comment.content)
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Spacing.sm)
    }
}

#if DEBUG
#Preview {
    CommentCell(
        comment: CommentDisplay(
            id: UUID(),
            filmId: 1,
            userId: UUID(),
            content: "Beautiful cinematography and pacing.",
            createdAt: Date().addingTimeInterval(-7200),
            authorDisplayName: "Jamal H"
        )
    )
    .padding()
    .background(FilmilaColors.background)
    .preferredColorScheme(.dark)
}
#endif
