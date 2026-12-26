import Combine
import Foundation

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var query = ""
    @Published private(set) var results: [Film] = []
    @Published var selectedGenre: String?
    @Published private(set) var isLoading = false
    @Published private(set) var searchFailed = false

    private let filmsRepo: FilmsRepositoryProtocol
    private var debounceTask: Task<Void, Never>?
    private var searchGeneration = 0

    init(container: AppContainer) {
        filmsRepo = container.filmsRepo
    }

    /// Call when `query` or `selectedGenre` changes. Debounces 300ms and cancels any in-flight debounce/search.
    func onSearchControlsChanged() {
        debounceTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        results = []
        searchFailed = false
        isLoading = query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 || selectedGenre != nil
        debounceTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self.executeSearch(generation: generation)
        }
    }

    private func executeSearch(generation: Int) async {
        guard generation == searchGeneration, !Task.isCancelled else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 || selectedGenre != nil else {
            results = []
            isLoading = false
            return
        }

        isLoading = true
        defer { if generation == searchGeneration { isLoading = false } }

        let genre = selectedGenre
        do {
            let found = try await filmsRepo.searchFilms(query: trimmed.count >= 2 ? trimmed : "", genre: genre)
            guard !Task.isCancelled, generation == searchGeneration else { return }
            results = found
        } catch {
            guard !Task.isCancelled, generation == searchGeneration else { return }
            results = []
            searchFailed = true
        }
    }

    func cancelPendingSearch() {
        debounceTask?.cancel()
        debounceTask = nil
        searchGeneration += 1
        isLoading = false
    }
}
