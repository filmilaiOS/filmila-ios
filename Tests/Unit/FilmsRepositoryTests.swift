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

    func fetchFavorites() async throws -> [Film] { throw URLError(.timedOut) }
    func fetchWatchlist() async throws -> [Film] { [] }
    func fetchPurchaseHistory() async throws -> [FilmPayment] {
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
