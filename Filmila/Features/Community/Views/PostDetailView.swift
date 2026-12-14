import SwiftUI

struct PostDetailView: View {
    @Environment(\.locale) private var locale
    @StateObject private var vm: PostDetailViewModel
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthService
    @State private var commentDraft = ""
    @FocusState private var isCommentFocused: Bool
    @State private var commentToDelete: Int?
    @State private var deleteError: String?

    init(postId: Int, container: AppContainer) {
        _vm = StateObject(wrappedValue: PostDetailViewModel(postId: postId, container: container))
    }

    var body: some View {
        Group {
            if let post = vm.post {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 16) {
                                HStack(alignment: .top) {
                                    postHeader(post, proxy: proxy)
                                    Spacer(minLength: 0)
                                    ForumSafetyMenu(postId: post.id, commentId: nil, authorId: post.authorId) {
                                        dismiss()
                                    }
                                }
                                Text(post.title)
                                    .font(.title2.bold())
                                    .accessibilityAddTraits(.isHeader)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                postBody(post)
                                if let image = post.imageUrl, !image.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    CachedAsyncImage(url: image, contentMode: .fit)
                                        .frame(maxHeight: 320)
                                        .frame(maxWidth: .infinity)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                HStack(spacing: 18) {
                                    if post.displayLikeCount > 0 { Label("\(post.displayLikeCount)", systemImage: "heart") }
                                    Button { proxy.scrollTo("comments", anchor: .top) } label: {
                                        Label("\(vm.comments.count)", systemImage: "bubble.left")
                                    }
                                    Spacer()
                                }
                                .font(.subheadline)
                                .foregroundStyle(FilmilaColors.textSecondary)
                            }
                            .padding(.horizontal, 22)
                            .padding(.bottom, 20)
                            .frame(maxWidth: 680)

                            commentsSection
                                .padding(.horizontal, 22)
                                .padding(.top, 24)
                                .padding(.bottom, 16)
                                .frame(maxWidth: 680)
                                .frame(maxWidth: .infinity)
                                .background(FilmilaColors.surfaceElevated)
                                .overlay(alignment: .top) { Divider() }
                                .id("comments")
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        commentComposer
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(FilmilaColors.surfaceElevated)
                            .overlay(alignment: .top) { Divider() }
                    }
                }
            } else if vm.isLoading {
                ProgressView()
                    .tint(FilmilaColors.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: Spacing.md) {
                    Button(String(localized: "home_retry")) { Task { await vm.load() } }
                        .frame(minHeight: 44)
                    Image(systemName: "doc.text")
                        .font(.filmilaIconEmptyState)
                        .foregroundStyle(FilmilaColors.textMuted.opacity(0.3))
                    Text(vm.errorMessage ?? String(localized: "community_post_unavailable"))
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, Spacing.lg)
            }
        }
        .background(FilmilaColors.surface.ignoresSafeArea())
        .navigationTitle(vm.post?.isFilmClub == true ? Text("community_film_club_title") : Text("community_discussion_title"))
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await vm.load()
        }
        .confirmationDialog(
            String(localized: "community_delete_comment_confirm"),
            isPresented: Binding(
                get: { commentToDelete != nil },
                set: { if !$0 { commentToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(String(localized: "community_delete_comment"), role: .destructive) {
                guard let id = commentToDelete else { return }
                commentToDelete = nil
                Task {
                    if !(await vm.deleteComment(id: id)) {
                        deleteError = vm.commentError
                    }
                }
            }
            Button(String(localized: "community_cancel"), role: .cancel) {
                commentToDelete = nil
            }
        }
        .alert(String(localized: "safety_title"), isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button(String(localized: "profile_ok"), role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func postHeader(_ post: ForumPost, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if !post.isFilmClub {
                Text(CommunityCategory.name(post.displayCategoryName, locale: locale))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(FilmilaColors.accentBright)
            }

            HStack(spacing: Spacing.sm) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.title2)
                    .foregroundStyle(FilmilaColors.textMuted)
                    .accessibilityHidden(true)
                Text(post.displayAuthorName)
                    .font(.filmilaCaption)
                    .foregroundStyle(FilmilaColors.textSecondary)

                if let createdAt = post.createdAt {
                    Text("·")
                        .foregroundStyle(FilmilaColors.textMuted)
                    Text(CommunityDateFormatting.mediumDate(createdAt))
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)
                }
            }

            HStack(spacing: Spacing.md) {
                if post.displayLikeCount > 0 { Label("\(post.displayLikeCount)", systemImage: "heart") }
                Button {
                    proxy.scrollTo("comments", anchor: .top)
                } label: {
                    HStack(spacing: 6) {
                        Label("community_comments_heading", systemImage: "bubble.left.and.bubble.right")
                        Text("\(vm.comments.count)")
                    }
                    .frame(minHeight: 44)
                }
                .foregroundStyle(FilmilaColors.accentBright)
            }
            .font(.filmilaCaptionMd)
            .foregroundStyle(FilmilaColors.textMuted)
        }
        .padding(.top, Spacing.md)
    }

    private func postBody(_ post: ForumPost) -> some View {
        let content = post.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let paragraphs = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        return VStack(alignment: .leading, spacing: 20) {
            if content.isEmpty {
                Text("community_post_no_content")
            } else {
                ForEach(paragraphs.indices, id: \.self) { index in
                    let paragraph = paragraphs[index].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !paragraph.isEmpty {
                        paragraphText(paragraph)
                    }
                }
            }
        }
        .font(.body)
        .lineSpacing(6)
        .foregroundStyle(FilmilaColors.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder private func paragraphText(_ paragraph: String) -> some View {
        let lines = paragraph.split(separator: "\n", maxSplits: 1)
        if lines.count == 2, lines[0].count < 90,
           lines[0].range(of: #"^\p{Nd}{1,3}[.)-]\s+"#, options: .regularExpression) != nil {
            VStack(alignment: .leading, spacing: 8) {
                Text(String(lines[0])).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Text(String(lines[1]))
            }
        } else {
            Text(paragraph)
        }
    }

    private var commentComposer: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if auth.session != nil {
                Text(String(localized: "community_write_comment"))
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.textPrimary)
                TextEditor(text: $commentDraft)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 44, maxHeight: 88)
                    .padding(8)
                    .background(FilmilaColors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .focused($isCommentFocused)
                    .accessibilityLabel(String(localized: "community_write_comment"))
                    .disabled(vm.isSubmittingComment)
                HStack {
                    Text("\(commentDraft.count)/2000")
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textMuted)
                    Spacer()
                    Button {
                        Task {
                            let submitted = await vm.submitComment(commentDraft)
                            if submitted {
                                commentDraft = ""
                                isCommentFocused = false
                            }
                        }
                    } label: {
                        if vm.isSubmittingComment {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .accessibilityLabel(Text("community_send_comment"))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(FilmilaColors.accent)
                    .disabled(vm.isSubmittingComment || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || commentDraft.count > 2000)
                }
                if let error = vm.commentError {
                    Text(error)
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.destructive)
                }
            } else {
                Text(String(localized: "community_sign_in_to_comment"))
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
            }
        }
        .padding(.top, Spacing.md)
    }

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .foregroundStyle(FilmilaColors.accentBright)
                Text("community_comments_heading")
                Text("\(vm.comments.count)").foregroundStyle(FilmilaColors.textSecondary)
            }
            .font(.title3.bold())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Divider()

            if vm.comments.isEmpty {
                Text(String(localized: "community_comments_empty"))
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
            } else {
                ForEach(vm.comments) { comment in
                    ForumCommentRow(comment: comment, currentUserId: auth.session?.user.id) { commentToDelete = comment.id }
                }
            }
        }
    }
}

private struct ForumCommentRow: View {
    let comment: ForumComment
    let currentUserId: UUID?
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.title2)
                    .foregroundStyle(FilmilaColors.textMuted)
                    .accessibilityHidden(true)
                Text(comment.displayAuthorName)
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.textPrimary)

                if let createdAt = comment.createdAt {
                    Text(CommunityDateFormatting.relativeDate(createdAt))
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textMuted)
                }
                Spacer(minLength: 0)
                if let currentUserId, comment.authorId == currentUserId {
                    Menu {
                        Button(role: .destructive, action: onDelete) {
                            Label(String(localized: "community_delete_comment"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 44, height: 44)
                            .foregroundStyle(FilmilaColors.textSecondary)
                    }
                } else {
                    ForumSafetyMenu(postId: nil, commentId: comment.id, authorId: comment.authorId)
                }
            }
            Text(comment.content)
                .font(.body)
                .lineSpacing(4)
                .foregroundStyle(FilmilaColors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.md)
        .overlay(alignment: .bottom) { Divider() }
    }
}

private enum CommunityDateFormatting {
    private static let mediumFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    static func mediumDate(_ date: Date) -> String {
        mediumFormatter.string(from: date)
    }

    static func relativeDate(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        PostDetailView(postId: 1, container: PreviewContainer())
    }
    .environment(\.container, PreviewContainer())
    .preferredColorScheme(.dark)
}
#endif
