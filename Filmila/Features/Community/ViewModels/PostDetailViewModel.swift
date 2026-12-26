import Combine
import Foundation

@MainActor
final class PostDetailViewModel: ObservableObject {
    @Published private(set) var post: ForumPost?
    @Published private(set) var comments: [ForumComment] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var isSubmittingComment = false
    @Published private(set) var commentError: String?
    @Published private(set) var commentsNeedRefresh = false
    @Published private(set) var viewerID: UUID?

    private var loadGeneration = 0
    private var viewerGeneration = 0
    private var commentsRevision = 0
    private let postId: Int
    private let repo: ForumRepositoryProtocol

    init(postId: Int, container: AppContainer) {
        self.postId = postId
        repo = container.forumRepo
    }

    init(postId: Int, repository: ForumRepositoryProtocol) {
        self.postId = postId
        repo = repository
    }

    func submitComment(_ content: String, viewer: UUID?) async -> Bool {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let viewer, viewer == viewerID, !isSubmittingComment,
              !clean.isEmpty, content.count <= 2000 else { return false }
        let account = viewerGeneration
        isSubmittingComment = true
        commentError = nil
        commentsRevision += 1
        defer { isSubmittingComment = false }
        do {
            try await repo.createComment(postId: postId, content: clean, viewer: viewer)
        } catch {
            if account == viewerGeneration {
                commentError = (error as? LocalizedError)?.errorDescription ?? String(localized: "comment_failed")
            }
            return false
        }
        // A successful write is not a failed send just because refreshing fails.
        if account == viewerGeneration { await refreshComments(account: account) }
        return true
    }

    func deleteComment(id: Int, viewer: UUID?) async -> Bool {
        guard let viewer, viewer == viewerID, !isSubmittingComment,
              comments.contains(where: { $0.id == id && $0.authorId == viewer }) else { return false }
        let account = viewerGeneration
        isSubmittingComment = true
        commentError = nil
        commentsRevision += 1
        defer { isSubmittingComment = false }
        do {
            try await repo.deleteComment(id: id, viewer: viewer)
        } catch {
            if account == viewerGeneration {
                commentError = (error as? LocalizedError)?.errorDescription ?? String(localized: "auth_error_request_failed")
            }
            return false
        }
        if account == viewerGeneration {
            comments.removeAll { $0.id == id }
            await refreshComments(account: account)
        }
        return true
    }

    func retryCommentRefresh() async {
        guard !isSubmittingComment else { return }
        await refreshComments(account: viewerGeneration)
    }

    private func refreshComments(account: Int) async {
        commentsRevision += 1
        let revision = commentsRevision
        do {
            let rows = try await repo.fetchComments(postId: postId)
            guard account == viewerGeneration, revision == commentsRevision, !Task.isCancelled else { return }
            comments = rows
            commentsNeedRefresh = false
            commentError = nil
        } catch {
            guard account == viewerGeneration, revision == commentsRevision else { return }
            commentsNeedRefresh = true
            commentError = String(localized: "posted_refresh_failed")
        }
    }

    func load(viewer: UUID?) async {
        if viewerID != viewer {
            viewerGeneration += 1
            commentsRevision += 1
            viewerID = viewer
            post = nil
            comments = []
            commentsNeedRefresh = false
            commentError = nil
        }
        loadGeneration += 1
        let request = loadGeneration
        let revision = commentsRevision
        isLoading = true
        errorMessage = nil
        defer { if request == loadGeneration { isLoading = false } }

        do {
            async let postTask = repo.fetchPost(id: postId)
            async let commentsTask = repo.fetchComments(postId: postId)
            let (newPost, newComments) = try await (postTask, commentsTask)
            guard request == loadGeneration, !Task.isCancelled else { return }
            post = newPost
            if revision == commentsRevision {
                comments = newComments
                commentsNeedRefresh = false
            }
        } catch {
            guard request == loadGeneration, !Task.isCancelled, !(error is CancellationError) else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
