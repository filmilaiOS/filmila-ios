import SwiftUI
import Supabase

struct PostDetailView: View {
    @Environment(\.locale) private var locale
    @ObservedObject private var language = AppLanguageController.shared
    @StateObject private var vm: PostDetailViewModel
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthService
    @State private var commentDraft = ""
    @FocusState private var isCommentFocused: Bool
    @State private var commentToDelete: Int?
    @State private var deleteError: String?
    @State private var avatars: [UUID: String] = [:]
    @State private var newestFirst = false
    @State private var sentRevision = 0
    @State private var scrolledRevision = 0

    private var readingArticle: Bool { vm.viewerID == auth.session?.user.id && vm.post?.isFilmClub == false }
    private var pageBackground: Color { readingArticle ? FilmilaColors.readingPaper : FilmilaColors.background }
    private var pageInk: Color { readingArticle ? FilmilaColors.readingInk : FilmilaColors.textPrimary }
    private var pageMuted: Color { readingArticle ? FilmilaColors.readingMuted : FilmilaColors.textSecondary }

    private func tr(_ ar: String, _ en: String) -> String { locale.identifier.hasPrefix("ar") ? ar : en }

    init(postId: Int, container: AppContainer) {
        _vm = StateObject(wrappedValue: PostDetailViewModel(postId: postId, container: container))
    }

    var body: some View {
        Group {
            if vm.viewerID == auth.session?.user.id, let post = vm.post {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            if post.isFilmClub {
                                clubCard(post, proxy: proxy).padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: 680)
                            } else {
                            VStack(alignment: .leading, spacing: 16) {
                                HStack(alignment: .top) {
                                    postHeader(post, proxy: proxy)
                                    Spacer(minLength: 0)
                                    ForumSafetyMenu(postId: post.id, commentId: nil, authorId: post.authorId) {
                                        dismiss()
                                    }
                                    .background(FilmilaColors.surfaceElevated, in: Circle())
                                }
                                Text(post.title)
                                    .font(.filmilaDisplayMd)
                                    .foregroundStyle(FilmilaColors.textInverse)
                                    .accessibilityAddTraits(.isHeader)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                postBody(post)
                                if let image = post.imageUrl, !image.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    CachedAsyncImage(url: image, contentMode: .fit)
                                        .frame(width: post.isFilmClub ? 200 : nil, height: post.isFilmClub ? 300 : 220)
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
                                .foregroundStyle(FilmilaColors.textInverse.opacity(0.72))
                            }
                            .padding(22)
                            .frame(maxWidth: 680)
                            .background(FilmilaColors.readingPaper)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 8)
                            }

                            commentsSection
                                .padding(.horizontal, 12)
                                .padding(.top, 10)
                                .padding(.bottom, 12)
                                .frame(maxWidth: 680)
                                .frame(maxWidth: .infinity)
                                .background(pageBackground)
                                .id("comments")
                            Color.clear.frame(height: 1).id("forum-comments-end")
                                .accessibilityHidden(true)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: isCommentFocused) { focused in
                        if focused { proxy.scrollTo(newestFirst ? "comments" : "forum-comments-end", anchor: newestFirst ? .top : .bottom) }
                    }
                    .task(id: sentRevision) {
                        guard sentRevision > scrolledRevision else { return }
                        scrolledRevision = sentRevision
                        do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
                        guard !isCommentFocused else { return }
                        proxy.scrollTo(newestFirst ? "comments" : "forum-comments-end", anchor: newestFirst ? .top : .bottom)
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        commentComposer
                            .padding(.horizontal, 16)
                            .padding(.vertical, 5)
                            .background(readingArticle ? FilmilaColors.readingPaper : FilmilaColors.surfaceElevated)
                            .overlay(alignment: .top) { Rectangle().fill(readingArticle ? FilmilaColors.readingBorder : FilmilaColors.cardBorder).frame(height: 1) }
                    }
                }
            } else if vm.isLoading {
                ProgressView()
                    .tint(FilmilaColors.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: Spacing.md) {
                    Button(language.localized("home_retry")) { Task { await vm.load(viewer: auth.session?.user.id) } }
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
        .background(pageBackground.ignoresSafeArea())
        .toolbarBackground(pageBackground, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(readingArticle ? .light : .dark, for: .navigationBar)
        .task(id: vm.comments.compactMap(\.authorId) + [vm.post?.authorId].compactMap { $0 }) { await loadAvatars() }
        .navigationTitle(vm.post?.isFilmClub == true ? Text("community_film_club_title") : Text("community_discussion_title"))
        .toolbar {
            if vm.post?.isFilmClub == true {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 3) {
                        Label(tr("نادي الأفلام", "Film Club"), systemImage: "film").font(.headline)
                        Text(tr("نقاشات، تحليلات، وآراء حول أهم الأفلام", "Film discussions, analysis and opinions"))
                            .font(.caption2).foregroundStyle(FilmilaColors.textSecondary)
                    }
                }
            }
        }
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: auth.session?.user.id) { _ in
            commentDraft = ""
            isCommentFocused = false
            avatars = [:]
            commentToDelete = nil
            deleteError = nil
        }
        .task(id: auth.session?.user.id) {
            await vm.load(viewer: auth.session?.user.id)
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
                    let viewer = auth.session?.user.id
                    if !(await vm.deleteComment(id: id, viewer: viewer)), viewer == auth.session?.user.id {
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

    private func loadAvatars() async {
        let ids = Set(vm.comments.compactMap(\.authorId) + [vm.post?.authorId].compactMap { $0 })
        guard !ids.isEmpty else { avatars = [:]; return }
        let viewer = auth.session?.user.id
        struct Avatar: Decodable { let id: UUID; let avatar_url: String? }
        do {
            let rows: [Avatar] = try await SupabaseManager.shared.client.from("profiles")
                .select("id,avatar_url").in("id", values: ids.map { $0.uuidString }).execute().value
            guard !Task.isCancelled, viewer == auth.session?.user.id else { return }
            avatars = Dictionary(rows.compactMap { row in row.avatar_url.map { (row.id, $0) } }, uniquingKeysWith: { first, _ in first })
        } catch { /* Avatar lookup must not prevent reading comments. */ }
    }

    private func clubCard(_ post: ForumPost, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = post.imageUrl, !image.isEmpty {
                GeometryReader { geometry in
                    ZStack {
                        CachedAsyncImage(url: image, contentMode: .fill)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped().blur(radius: 22)
                            .overlay(Color.black.opacity(0.38))
                        CachedAsyncImage(url: image, contentMode: .fit)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }.clipped()
                }.aspectRatio(1.35, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 7) {
                let parts = post.title.components(separatedBy: " (")
                Text(parts.count == 2 ? parts[0] : post.title)
                    .font(.filmilaFilmTitle(parts.count == 2 ? parts[0] : post.title))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if parts.count == 2 {
                    Text(parts[1].hasSuffix(")") ? String(parts[1].dropLast()) : parts[1])
                        .font(.subheadline).foregroundStyle(FilmilaColors.accent)
                }
                postBody(post)
                HStack(spacing: 10) {
                    ForumDiscussionAvatar(url: post.socialIdentity != nil ? post.socialIdentity?.avatarURL : post.authorId.flatMap { avatars[$0] }, name: post.displayAuthorName)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(post.displayAuthorName).font(.subheadline.bold())
                        if let handle = CommentIdentity.publicHandle(post.socialIdentity?.username) {
                            Text(handle).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        if let date = post.createdAt {
                            Text(CommunityDateFormatting.relativeDate(date, locale: locale)).font(.caption).foregroundStyle(FilmilaColors.textSecondary)
                        }
                    }
                    Spacer()
                    ForumSafetyMenu(postId: post.id, commentId: nil, authorId: post.authorId) { dismiss() }
                }
                Divider()
                HStack(spacing: 20) {
                    Button { withAnimation { proxy.scrollTo("comments", anchor: .top) } } label: {
                        Label(String(vm.comments.count), systemImage: "bubble.left")
                    }.frame(minHeight: 44)
                    if post.displayLikeCount > 0 { Label(String(post.displayLikeCount), systemImage: "heart") }
                    Spacer()
                    ShareLink(item: post.title + "\n" + (post.content ?? "")) {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                    }
                }.font(.subheadline).foregroundStyle(FilmilaColors.textSecondary).buttonStyle(.plain)
            }.padding(.horizontal, 12).padding(.bottom, 4)
        }
        .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(FilmilaColors.textMuted.opacity(0.18)) }
    }

    private func postHeader(_ post: ForumPost, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if !post.isFilmClub {
                Text(CommunityCategory.name(post.displayCategoryName, locale: locale))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(FilmilaColors.primaryActionFill)
            }

            HStack(spacing: Spacing.sm) {
                if let avatarURL = post.socialIdentity?.avatarURL {
                    CachedAsyncImage(url: avatarURL).frame(width: 28, height: 28).clipShape(Circle())
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(FilmilaColors.textInverse.opacity(0.60))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(post.displayAuthorName)
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textInverse.opacity(0.72))
                    if let handle = CommentIdentity.publicHandle(post.socialIdentity?.username) {
                        Text(handle).font(.filmilaCaption)
                            .foregroundStyle(FilmilaColors.textInverse.opacity(0.72))
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }

                if let createdAt = post.createdAt {
                    Text("·")
                        .foregroundStyle(FilmilaColors.textInverse.opacity(0.60))
                    Text(CommunityDateFormatting.mediumDate(createdAt))
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textInverse.opacity(0.72))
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
                .foregroundStyle(FilmilaColors.primaryActionFill)
            }
            .font(.filmilaCaptionMd)
            .foregroundStyle(FilmilaColors.textInverse.opacity(0.60))
        }
        .padding(.top, Spacing.md)
    }

    private func postBody(_ post: ForumPost) -> some View {
        let content = post.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let paragraphs = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        return VStack(alignment: .leading, spacing: post.isFilmClub ? 8 : 20) {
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
        .font(post.isFilmClub ? .subheadline : .body)
        .lineSpacing(post.isFilmClub ? 3 : 6)
        .foregroundStyle(post.isFilmClub ? FilmilaColors.textPrimary : FilmilaColors.textInverse)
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
                HStack(alignment: .bottom, spacing: 10) {
                    TextField(vm.post?.isFilmClub == true ? tr("شارك برأيك في الفيلم...", "Share your thoughts...") : language.localized("community_write_comment"), text: $commentDraft, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.subheadline)
                        .foregroundStyle(pageInk)
                        .environment(\.colorScheme, readingArticle ? .light : .dark)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(readingArticle ? Color.white : FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 20))
                        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(readingArticle ? FilmilaColors.readingBorder : FilmilaColors.cardBorder) }
                        .focused($isCommentFocused)
                        .disabled(vm.isSubmittingComment)
                    Button {
                        Task {
                            let text = commentDraft
                            let viewer = auth.session?.user.id
                            let submitted = await vm.submitComment(text, viewer: viewer)
                            if submitted, viewer == auth.session?.user.id, commentDraft == text {
                                commentDraft = ""
                                isCommentFocused = false
                                sentRevision += 1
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
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background((readingArticle ? FilmilaColors.readingInk : FilmilaColors.primaryActionFill).opacity(commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.isSubmittingComment || commentDraft.count > 2000 ? 0.35 : 1), in: Circle())
                    .disabled(vm.isSubmittingComment || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || commentDraft.count > 2000)
                }
                if commentDraft.count > 1800 {
                    Text("\(commentDraft.count)/2000").font(.caption)
                        .foregroundStyle(commentDraft.count > 2000 ? (readingArticle ? FilmilaColors.primaryActionFill : FilmilaColors.destructive) : pageMuted)
                }
                if let error = vm.commentError {
                    Text(error)
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.destructive)
                    if vm.commentsNeedRefresh {
                        Button(language.localized("home_retry")) { Task { await vm.retryCommentRefresh() } }
                            .disabled(vm.isSubmittingComment)
                            .frame(minHeight: 44)
                    }
                }
            } else {
                Text(String(localized: "community_sign_in_to_comment"))
                    .font(.filmilaBody)
                    .foregroundStyle(pageMuted)
            }
        }
    }

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .foregroundStyle(readingArticle ? FilmilaColors.primaryActionFill : FilmilaColors.accentBright)
                Text(tr("الردود والنقاشات", "Replies and discussion")).foregroundStyle(pageInk)
                Text("\(vm.comments.count)").foregroundStyle(pageMuted)
                Spacer()
                Menu { Button(tr("الأحدث", "Newest")) { newestFirst = true }; Button(tr("الأقدم", "Oldest")) { newestFirst = false } } label: { Label(newestFirst ? tr("الأحدث", "Newest") : tr("الأقدم", "Oldest"), systemImage: "chevron.down").font(.caption).frame(minHeight: 44) }
            }
            .font(.headline)
            .foregroundStyle(pageInk)
            .overlay(alignment: .bottomLeading) { Rectangle().fill(FilmilaColors.accent).frame(width: 120, height: 2) }

            Divider()

            if vm.comments.isEmpty {
                Text(tr("كن أول من يشارك برأيه", "Be the first to share your thoughts"))
                    .font(.filmilaBody)
                    .foregroundStyle(pageMuted)
            } else {
                ForEach(newestFirst ? Array(vm.comments.reversed()) : vm.comments) { comment in
                    ForumCommentRow(comment: comment, currentUserId: auth.session?.user.id, currentProfile: auth.profile, avatar: comment.authorId.flatMap { avatars[$0] }) { commentToDelete = comment.id }
                }
            }
        }
    }
}

private struct ForumCommentRow: View {
    @Environment(\.locale) private var locale
    let comment: ForumComment
    let currentUserId: UUID?
    let currentProfile: Profile?
    let avatar: String?
    let onDelete: () -> Void

    private var isOwn: Bool { currentUserId != nil && comment.authorId == currentUserId }
    private var ownProfile: Profile? {
        isOwn && currentProfile?.id == currentUserId ? currentProfile : nil
    }

    var body: some View {
        CommentAuthorCard(
            displayName: CommentIdentity.displayName([comment.socialIdentity?.display_name, ownProfile?.resolvedDisplayName, comment.authorDisplayName]),
            username: comment.socialIdentity?.username,
            avatarURL: comment.socialIdentity != nil ? comment.socialIdentity?.avatarURL : (ownProfile?.avatarUrl ?? avatar),
            createdAt: comment.createdAt,
            content: comment.content,
            isOwn: isOwn
        ) {
            if isOwn {
                Menu {
                    Button(role: .destructive, action: onDelete) {
                        Label(locale.language.languageCode?.identifier == "ar" ? "حذف التعليق" : "Delete comment", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 44, height: 44)
                        .foregroundStyle(FilmilaColors.textSecondary)
                }
                .accessibilityLabel(locale.language.languageCode?.identifier == "ar" ? "خيارات التعليق" : "Comment options")
            } else {
                ForumSafetyMenu(postId: nil, commentId: comment.id, authorId: comment.authorId)
            }
        }
    }
}

private struct ForumDiscussionAvatar: View {
    let url: String?
    let name: String
    var body: some View {
        Group {
            if let url, !url.isEmpty {
                CachedAsyncImage(url: url, contentMode: .fill)
            } else {
                ZStack {
                    Circle().fill(FilmilaColors.accent.opacity(0.15))
                    Text(String(name.prefix(1))).font(.subheadline.bold()).foregroundStyle(FilmilaColors.accent)
                }
            }
        }.frame(width: 34, height: 34).clipShape(Circle()).accessibilityHidden(true)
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

    static func relativeDate(_ date: Date, locale: Locale = .current) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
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
