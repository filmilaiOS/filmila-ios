import Combine
import Foundation

@MainActor
final class CategoryPostsViewModel: ObservableObject {
    let category: ForumCategory

    @Published private(set) var posts: [ForumPost] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var requestGeneration = 0
    private let repo: ForumRepositoryProtocol

    init(category: ForumCategory, container: AppContainer) {
        self.category = category
        repo = container.forumRepo
    }

    func load() async {
        requestGeneration += 1
        let request = requestGeneration
        isLoading = true
        errorMessage = nil
        defer { if request == requestGeneration { isLoading = false } }

        do {
            let rows = try await repo.fetchPosts(categoryId: category.id)
            guard request == requestGeneration, !Task.isCancelled else { return }
            posts = rows
        } catch {
            guard request == requestGeneration, !Task.isCancelled, !(error is CancellationError) else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
