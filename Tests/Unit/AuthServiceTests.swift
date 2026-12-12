import XCTest
@testable import Filmila

final class AuthServiceTests: XCTestCase {
    func testFilmLinksAndUnrelatedHosts() {
        XCTAssertEqual(DeepLinkHandler.parseRoute(from: URL(string: "filmila://films/82")!), .filmDetail(filmId: 82))
        XCTAssertEqual(DeepLinkHandler.parseRoute(from: URL(string: "https://www.filmila.com/films/82")!), .filmDetail(filmId: 82))
        XCTAssertNil(DeepLinkHandler.parseRoute(from: URL(string: "https://example.org/films/82")!))
        XCTAssertNil(DeepLinkHandler.parseRoute(from: URL(string: "filmila://films/missing")!))
    }

    func testInvalidRoleThrowsViewerRoleRequired() {
        XCTAssertThrowsError(try AuthViewerRoleValidator.requireAllowedProfileRole("ADMIN")) { error in
            XCTAssertEqual(error as? AuthServiceError, .viewerRoleRequired)
        }
    }

    func testWhitespacePaddedViewerRoleAccepted() throws {
        XCTAssertNoThrow(try AuthViewerRoleValidator.requireAllowedProfileRole("  viewer  "))
    }

    func testFilmmakerRoleAccepted() throws {
        XCTAssertNoThrow(try AuthViewerRoleValidator.requireAllowedProfileRole("FILMMAKER"))
        XCTAssertNoThrow(try AuthViewerRoleValidator.requireAllowedProfileRole("  filmmaker  "))
    }
}
