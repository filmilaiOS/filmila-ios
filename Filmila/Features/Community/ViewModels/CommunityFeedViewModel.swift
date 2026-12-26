import Combine
import Foundation

@MainActor
final class CommunityFeedViewModel: ObservableObject {
    @Published private(set) var categories: [ForumCategory] = []
    @Published private(set) var posts: [ForumPost] = []
    @Published var selectedCategoryId: Int?
    @Published private(set) var hasLoaded = false
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var requestGeneration = 0
    private let repo: ForumRepositoryProtocol

    init(container: AppContainer) {
        repo = container.forumRepo
    }

    func load() async {
        requestGeneration += 1
        let request = requestGeneration
        isLoading = true
        errorMessage = nil
        defer { if request == requestGeneration { isLoading = false } }

        do {
            async let categoriesTask = repo.fetchCategories()
            async let postsTask = repo.fetchPosts(categoryId: selectedCategoryId)
            let (newCategories, newPosts) = try await (categoriesTask, postsTask)
            try Task.checkCancellation()
            guard request == requestGeneration else { return }
            categories = newCategories
            posts = newPosts
            hasLoaded = true
        } catch {
            guard request == requestGeneration, !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func selectCategory(_ categoryId: Int?) async {
        selectedCategoryId = categoryId
        await reloadPosts()
    }

    func reloadPosts() async {
        requestGeneration += 1
        let request = requestGeneration
        isLoading = true
        errorMessage = nil
        defer { if request == requestGeneration { isLoading = false } }

        do {
            let rows = try await repo.fetchPosts(categoryId: selectedCategoryId)
            try Task.checkCancellation()
            guard request == requestGeneration else { return }
            posts = rows
            hasLoaded = true
        } catch {
            guard request == requestGeneration, !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
