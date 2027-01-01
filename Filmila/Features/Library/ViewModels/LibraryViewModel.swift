import Combine
import Foundation

enum LibraryTab: String, CaseIterable, Identifiable {
    case purchases
    case watchlist
    case favorites

    var id: String { rawValue }
}

@MainActor
final class LibraryViewModel: ObservableObject {
    @Published private(set) var watchlist: [Film] = []
    @Published private(set) var favorites: [Film] = []
    @Published private(set) var purchaseHistory: [FilmPayment] = []
    /// Films for purchased titles (order follows first occurrence in `purchaseHistory`).
    @Published private(set) var purchasedFilms: [Film] = []
    @Published var selectedTab: LibraryTab = .purchases
    @Published private(set) var loading = Set<LibraryTab>()
    @Published private(set) var failed = Set<LibraryTab>()
    private let filmsRepo: LibraryReading
    private var owner: UUID?
    private var generation = 0
    private var watchlistRevision = 0
    private var favoriteRevision = 0

    convenience init(container: AppContainer) {
        self.init(repository: container.filmsRepo)
    }

    init(repository: LibraryReading) {
        filmsRepo = repository
    }

    func load(for viewer: UUID?) async {
        generation += 1
        if owner != viewer {
            owner = viewer
            selectedTab = .purchases
            watchlist = []
            favorites = []
            purchaseHistory = []
            purchasedFilms = []
        }
        loading = []
        failed = []
        guard let viewer else { return }
        let request = generation
        loading = Set(LibraryTab.allCases)
        async let purchases: Void = refresh(.purchases, viewer, request)
        async let saved: Void = refresh(.watchlist, viewer, request)
        async let liked: Void = refresh(.favorites, viewer, request)
        _ = await (purchases, saved, liked)
    }

    func reloadWatchlist(for viewer: UUID?) async {
        guard let viewer, owner == viewer else { return }
        loading.insert(.watchlist)
        failed.remove(.watchlist)
        await refresh(.watchlist, viewer, generation)
    }

    func reloadFavorites(for viewer: UUID?) async {
        guard let viewer, owner == viewer else { return }
        loading.insert(.favorites)
        failed.remove(.favorites)
        await refresh(.favorites, viewer, generation)
    }

    func removeWatchlistFilmLocally(_ id: Int, viewer: UUID?) {
        guard owner == viewer, viewer != nil else { return }
        watchlist.removeAll { $0.id == id }
    }

    private func refresh(_ tab: LibraryTab, _ viewer: UUID, _ request: Int) async {
        guard request == generation, owner == viewer else { return }
        if tab == .watchlist { watchlistRevision += 1 }
        if tab == .favorites { favoriteRevision += 1 }
        let revision = watchlistRevision
        let likedRevision = favoriteRevision
        defer {
            if request == generation, tab != .watchlist || revision == watchlistRevision,
               tab != .favorites || likedRevision == favoriteRevision {
                loading.remove(tab)
            }
        }
        guard !Task.isCancelled else { return }
        do {
            let films: [Film]
            var payments: [FilmPayment] = []
            switch tab {
            case .purchases:
                var legacy: [Film] = []
                do {
                    payments = try await filmsRepo.fetchPurchaseHistory().filter {
                        $0.viewerId == viewer && $0.status == .completed
                    }
                    guard request == generation, !Task.isCancelled else { return }
                    purchaseHistory = payments
                    var seen = Set<Int>()
                    let ids = payments.map(\.filmId).filter { seen.insert($0).inserted }
                    let rows = ids.isEmpty ? [] : try await filmsRepo.fetchFilms(byIds: ids)
                    let indexed = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    legacy = ids.compactMap { indexed[$0] }
                    guard request == generation, !Task.isCancelled else { return }
                    if legacy.count != ids.count { failed.insert(tab) }
                } catch {
                    guard request == generation, !Task.isCancelled else { return }
                    failed.insert(tab)
                }
                // Both libraries are independent; either can still display if the other is unavailable.
                do {
                    let v2 = try await filmsRepo.fetchV2Library()
                    var seen = Set(legacy.map(\.id))
                    films = legacy + v2.filter { seen.insert($0.id).inserted }
                } catch {
                    guard request == generation, !Task.isCancelled else { return }
                    failed.insert(tab)
                    films = legacy
                }
            case .watchlist: films = try await filmsRepo.fetchWatchlist()
            case .favorites: films = try await filmsRepo.fetchFavorites()
            }
            guard request == generation, !Task.isCancelled,
                  tab != .watchlist || revision == watchlistRevision,
                  tab != .favorites || likedRevision == favoriteRevision else { return }
            switch tab {
            case .purchases:
                purchasedFilms = films
            case .watchlist: watchlist = films
            case .favorites: favorites = films
            }
        } catch {
            if request == generation, !Task.isCancelled,
               tab != .watchlist || revision == watchlistRevision,
               tab != .favorites || likedRevision == favoriteRevision { failed.insert(tab) }
        }
    }
}
