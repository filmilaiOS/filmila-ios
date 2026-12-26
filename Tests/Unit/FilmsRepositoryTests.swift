import XCTest
@testable import Filmila

final class FilmsRepositoryTests: XCTestCase {
    func testFilterApprovedOnlyReturnsApprovedStatus() {
        let approved = Film(
            id: 1,
            title: "Ok",
            price: 0,
            status: .approved,
            viewCount: 0,
            createdAt: Date()
        )
        let pending = Film(
            id: 2,
            title: "Hold",
            price: 0,
            status: .pending,
            viewCount: 0,
            createdAt: Date()
        )
        let rejected = Film(
            id: 3,
            title: "No",
            price: 0,
            status: .rejected,
            viewCount: 0,
            createdAt: Date()
        )
        let mixed = [approved, pending, rejected]
        let filtered = FilmsApprovedCatalogPolicy.filterApprovedOnly(mixed)
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered.first?.id, 1)
        XCTAssertTrue(filtered.allSatisfy { $0.status == .approved })
    }
}

private final class LibraryFixture: LibraryReading {
    var payments: [FilmPayment] = []
    var offline = false
    var catalogUnavailable = false
    var watchlistRows: [Film] = []
    var purchaseReads = 0
    var watchlistReads = 0

    func fetchFavorites() async throws -> [Film] { throw URLError(.timedOut) }
    func fetchWatchlist() async throws -> [Film] { watchlistReads += 1; return watchlistRows }
    func fetchPurchaseHistory() async throws -> [FilmPayment] {
        purchaseReads += 1
        if offline { throw URLError(.notConnectedToInternet) }
        return payments
    }
    func fetchFilms(byIds ids: [Int]) async throws -> [Film] {
        if catalogUnavailable { throw URLError(.timedOut) }
        return ids.reversed().map { Film(id: $0, title: "Film", price: 5, status: .approved, viewCount: 0, createdAt: Date()) }
    }
}

extension FilmsRepositoryTests {
    @MainActor
    func testWatchlistRefreshDoesNotReloadPurchasesOrOtherAccounts() async {
        let viewer = UUID()
        let source = LibraryFixture()
        let model = LibraryViewModel(repository: source)
        await model.load(for: viewer)
        let purchaseReads = source.purchaseReads
        let firstWatchlistReads = source.watchlistReads
        source.watchlistRows = [Film(id: 7, title: "Saved", price: 5, status: .approved, createdAt: Date())]
        await model.reloadWatchlist(for: viewer)
        XCTAssertEqual(model.watchlist.map(\.id), [7])
        XCTAssertEqual(source.purchaseReads, purchaseReads)
        XCTAssertEqual(source.watchlistReads, firstWatchlistReads + 1)
        await model.reloadWatchlist(for: UUID())
        XCTAssertEqual(source.watchlistReads, firstWatchlistReads + 1)
        model.removeWatchlistFilmLocally(7, viewer: UUID())
        XCTAssertEqual(model.watchlist.map(\.id), [7])
        model.removeWatchlistFilmLocally(7, viewer: viewer)
        XCTAssertTrue(model.watchlist.isEmpty)
    }

    @MainActor
    func testPurchasesSurvivePartialFailureAndRefreshButNotAccountChange() async {
        let viewer = UUID()
        let source = LibraryFixture()
        func payment(_ id: Int, _ status: PaymentStatus, _ owner: UUID) -> FilmPayment {
            FilmPayment(id: UUID(), filmId: id, viewerId: owner, status: status,
                        paymentMethod: "web", amount: 5, paymentId: "test", createdAt: Date())
        }
        source.payments = [payment(2, .completed, viewer), payment(3, .pending, viewer),
                           payment(2, .completed, viewer), payment(7, .completed, UUID()),
                           payment(1, .completed, viewer)]
        let model = LibraryViewModel(repository: source)
        await model.load(for: viewer)
        XCTAssertEqual(model.failed, [.favorites])
        XCTAssertEqual(model.purchasedFilms.map(\.id), [2, 1])
        source.catalogUnavailable = true
        await model.load(for: viewer)
        XCTAssertEqual(model.purchaseHistory.count, 3)
        XCTAssertEqual(model.purchasedFilms.map(\.id), [2, 1])
        XCTAssertTrue(model.failed.contains(.purchases))
        source.offline = true
        await model.load(for: viewer)
        XCTAssertTrue(model.failed.contains(.purchases))
        XCTAssertEqual(model.purchasedFilms.map(\.id), [2, 1])
        await model.load(for: UUID())
        XCTAssertTrue(model.purchasedFilms.isEmpty)
        XCTAssertTrue(model.purchaseHistory.isEmpty)
        await model.load(for: nil)
        XCTAssertTrue(model.failed.isEmpty)
    }
}

final class PlaybackBoundaryTests: XCTestCase {
    func testPreviewUsesOnlyMatchingPublicTrailerPath() {
        let trailer = PublicTrailer(filmId: 87, path: "87/trailer.mp4")
        XCTAssertEqual(trailer?.url.path, "/storage/v1/object/public/film-trailers/87/trailer.mp4")
        XCTAssertNotNil(PublicTrailer(filmId: 87, path: "87/trailer.webm"))
        for path in ["", "86/trailer.mp4", "87/full.mp4", "../87/trailer.mp4", "https://example.com/87/trailer.mp4"] {
            XCTAssertNil(PublicTrailer(filmId: 87, path: path))
        }
    }

    func testUnknownProviderDoesNotStartNativePlayer() throws {
        for row in ["{}", "invalid", #"{"video_provider":"other"}"#, #"{"video_provider":false}"#] {
            XCTAssertThrowsError(try PlaybackProvider.decode(Data(row.utf8)))
        }
        let legacy = Data(#"{"video_provider":null}"#.utf8)
        XCTAssertThrowsError(try PlaybackProvider.decode(legacy))
        XCTAssertThrowsError(try PlaybackProvider.decode(legacy, legacyPath: "films/bunny/87"))
        XCTAssertEqual(try PlaybackProvider.decode(legacy, legacyPath: "films/86/movie.mp4"), .native)
        XCTAssertEqual(try PlaybackProvider.decode(Data(#"{"video_provider":"bunny"}"#.utf8)), .bunny)
        XCTAssertEqual(try PlaybackProvider.decode(Data(#"{"video_provider":"s3"}"#.utf8)), .native)
    }

    func testSignedEmbedRejectsExpiredOrUntrustedURLs() {
        let now = Date(timeIntervalSince1970: 100)
        let base = "https://player.mediadelivery.net/embed/42/film"
        let signed = base + "?token=sample&expires=101"
        XCTAssertNotNil(PlaybackProvider.validEmbed(signed, now: now))
        XCTAssertNil(PlaybackProvider.validEmbed(base, now: now))
        XCTAssertNil(PlaybackProvider.validEmbed(base + "?token=sample&expires=100", now: now))
        XCTAssertNil(PlaybackProvider.validEmbed(signed.replacingOccurrences(of: "https:", with: "http:"), now: now))
        XCTAssertNil(PlaybackProvider.validEmbed(signed.replacingOccurrences(of: ".net", with: ".net.example"), now: now))
        XCTAssertEqual(PlaybackLogger.redactedURL(URL(string: signed)!), "<redacted>")
    }
}

final class FilmLoginDestinationTests: XCTestCase {
    func testRestoreOnlyOnceWhenDetailDisappeared() {
        var route = FilmLoginDestination()
        route.begin(87)
        XCTAssertEqual(route.finish(signedIn: true, visible: nil, hasOtherDestination: false), 87)
        XCTAssertNil(route.finish(signedIn: true, visible: nil, hasOtherDestination: false))
    }

    func testCancellationVisibleFilmAndOtherNavigationDoNotReopenFilm() {
        var route = FilmLoginDestination()
        route.begin(87)
        XCTAssertNil(route.finish(signedIn: false, visible: nil, hasOtherDestination: false))
        XCTAssertNil(route.finish(signedIn: true, visible: nil, hasOtherDestination: false))
        route.begin(87)
        XCTAssertNil(route.finish(signedIn: true, visible: 87, hasOtherDestination: false))
        route.begin(87)
        XCTAssertNil(route.finish(signedIn: true, visible: nil, hasOtherDestination: true))
    }
}
