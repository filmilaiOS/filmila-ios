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

    private var loadGeneration = 0
    private let postId: Int
    private let repo: ForumRepositoryProtocol

    init(postId: Int, container: AppContainer) {
        self.postId = postId
        repo = container.forumRepo
    }

    func submitComment(_ content: String) async -> Bool {
        guard !isSubmittingComment else { return false }
        isSubmittingComment = true
        commentError = nil
        defer { isSubmittingComment = false }
        do {
            try await repo.createComment(postId: postId, content: content)
            // A successful write must not be retried because a subsequent read failed.
            do { comments = try await repo.fetchComments(postId: postId) }
            catch { commentError = String(localized: "posted_refresh_failed") }
            return true
        } catch {
            commentError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func deleteComment(id: Int) async -> Bool {
        commentError = nil
        do {
            try await repo.deleteComment(id: id)
            comments.removeAll { $0.id == id }
            do { comments = try await repo.fetchComments(postId: postId) }
            catch { commentError = String(localized: "posted_refresh_failed") }
            return true
        } catch {
            commentError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func load() async {
        loadGeneration += 1
        let request = loadGeneration
        isLoading = true
        errorMessage = nil
        defer { if request == loadGeneration { isLoading = false } }

        do {
            async let postTask = repo.fetchPost(id: postId)
            async let commentsTask = repo.fetchComments(postId: postId)
            let (newPost, newComments) = try await (postTask, commentsTask)
            guard request == loadGeneration, !Task.isCancelled else { return }
            post = newPost
            comments = newComments
        } catch {
            guard request == loadGeneration, !Task.isCancelled, !(error is CancellationError) else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
