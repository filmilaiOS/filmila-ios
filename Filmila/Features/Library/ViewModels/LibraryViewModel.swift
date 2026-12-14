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

    private func refresh(_ tab: LibraryTab, _ viewer: UUID, _ request: Int) async {
        defer { if request == generation { loading.remove(tab) } }
        do {
            let films: [Film]
            var payments: [FilmPayment] = []
            switch tab {
            case .purchases:
                payments = try await filmsRepo.fetchPurchaseHistory().filter {
                    $0.viewerId == viewer && $0.status == .completed
                }
                var seen = Set<Int>()
                let ids = payments.map(\.filmId).filter { seen.insert($0).inserted }
                guard request == generation, !Task.isCancelled else { return }
                purchaseHistory = payments
                let rows = ids.isEmpty ? [] : try await filmsRepo.fetchFilms(byIds: ids)
                let indexed = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                films = ids.compactMap { indexed[$0] }
                guard request == generation, !Task.isCancelled else { return }
                if films.count != ids.count {
                    failed.insert(tab)
                }
            case .watchlist: films = try await filmsRepo.fetchWatchlist()
            case .favorites: films = try await filmsRepo.fetchFavorites()
            }
            guard request == generation, !Task.isCancelled else { return }
            switch tab {
            case .purchases:
                purchasedFilms = films
            case .watchlist: watchlist = films
            case .favorites: favorites = films
            }
        } catch {
            if request == generation, !Task.isCancelled { failed.insert(tab) }
        }
    }
}
