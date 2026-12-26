import Combine
import Foundation

struct ContinueWatchingItem: Identifiable, Equatable {
    let film: Film
    let progress: FilmProgress

    var id: Int { film.id }
}

@MainActor
final class HomeViewModel: ObservableObject {
    @Published private(set) var featured: [Film] = []
    @Published private(set) var trending: [Film] = []
    @Published private(set) var recentlyAdded: [Film] = []
    @Published private(set) var continueWatchingItems: [ContinueWatchingItem] = []
    @Published private(set) var averageRatingByFilmId: [Int: Double] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?

    private let filmsRepo: FilmsRepositoryProtocol
    private let progressRepo: ProgressRepositoryProtocol

    init(container: AppContainer) {
        filmsRepo = container.filmsRepo
        progressRepo = container.progressRepo
    }

    private var generation = 0
    private var viewerID: UUID?

    var releases: [Film] {
        let highlighted = Set(featured.map(\.id))
        let other = recentlyAdded.filter { !highlighted.contains($0.id) }
        return other.isEmpty ? recentlyAdded : other
    }

    var popular: [Film] {
        let visible = Set(featured.map(\.id) + releases.prefix(6).map(\.id))
        return trending.filter { !visible.contains($0.id) }
    }

    func loadAll(viewer: UUID? = nil, forceRefresh: Bool = false) async {
        generation += 1
        let request = generation
        if viewerID != viewer { continueWatchingItems = [] }
        viewerID = viewer
        isLoading = true
        error = nil
        defer { if request == generation { isLoading = false } }
        let repo = filmsRepo
        if forceRefresh { await repo.invalidateCatalogCache() }
        guard request == generation, !Task.isCancelled else { return }
        enum Section { case picks, releases, popular }
        await withTaskGroup(of: (Section, [Film]?).self) { group in
            group.addTask { (.picks, try? await repo.fetchFeatured()) }
            group.addTask { (.releases, try? await repo.fetchApprovedFilms()) }
            group.addTask { (.popular, try? await repo.fetchTrending()) }
            for await (section, result) in group {
                guard request == generation, !Task.isCancelled else { return }
                guard let rows = result else {
                    error = String(localized: "catalog_retry")
                    continue
                }
                switch section {
                case .picks: featured = rows
                case .releases: recentlyAdded = rows.sorted { $0.createdAt > $1.createdAt }
                case .popular: trending = rows
                }
            }
        }
        guard request == generation, !Task.isCancelled else { return }
        isLoading = false
        let known = featured + trending + recentlyAdded
        let ratings = known.compactMap { film in film.averageRating.map { (film.id, $0) } }
        averageRatingByFilmId = Dictionary(ratings, uniquingKeysWith: { first, _ in first })
        if viewer != nil, let rows = try? await progressRepo.fetchContinueWatching() {
            guard request == generation, !Task.isCancelled else { return }
            let items = await resolveContinueWatching(rows, knownFilms: known)
            guard request == generation, !Task.isCancelled else { return }
            continueWatchingItems = items
        }
        guard request == generation, !Task.isCancelled else { return }
        let missing = Set((known + continueWatchingItems.map(\.film)).map(\.id))
            .filter { (averageRatingByFilmId[$0] ?? 0) <= 0 }
        if !missing.isEmpty, let extra = try? await filmsRepo.fetchMissingAverageRatings(forFilmIds: Array(missing)),
           request == generation, !Task.isCancelled {
            averageRatingByFilmId.merge(extra) { _, new in new }
        }
    }

    private func resolveContinueWatching(_ rows: [FilmProgress], knownFilms: [Film]) async -> [ContinueWatchingItem] {
        let active = rows.filter { !$0.isCompleted }
        guard !active.isEmpty else { return [] }

        var filmById: [Int: Film] = [:]
        for film in knownFilms {
            filmById[film.id] = film
        }

        let missingIds = Set(active.map(\.filmId)).subtracting(filmById.keys)
        if !missingIds.isEmpty, let films = try? await filmsRepo.fetchFilms(byIds: Array(missingIds)) {
            for film in films { filmById[film.id] = film }
        }

        return active.compactMap { p in
            guard let film = filmById[p.filmId] else { return nil }
            return ContinueWatchingItem(film: film, progress: p)
        }
    }
}
