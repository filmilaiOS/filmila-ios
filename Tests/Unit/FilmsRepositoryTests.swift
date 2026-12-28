import XCTest
@testable import Filmila

final class FilmsRepositoryTests: XCTestCase {
    func testCatalogAverageIsDisplayableWithoutVoterCount() {
        XCTAssertTrue(Film.hasDisplayableAverageRating(4.5))
        XCTAssertTrue(Film.hasDisplayableAverageRating(1))
        XCTAssertTrue(Film.hasDisplayableAverageRating(5))
        for invalid in [0.0, -1.0, 5.1, .nan, .infinity] {
            XCTAssertFalse(Film.hasDisplayableAverageRating(invalid))
        }
    }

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

private actor CatalogReadFixture {
    private(set) var calls = 0

    func load() async throws -> [Film] {
        calls += 1
        let id = calls
        try await Task.sleep(nanoseconds: 30_000_000)
        return [Film(id: id, title: "Catalog fixture", price: 0, status: .approved, createdAt: Date())]
    }
}

extension FilmsRepositoryTests {
    func testCatalogCoalescesConcurrentReadsAndReusesFreshResult() async throws {
        let cache = FilmCatalogReadCache()
        let source = CatalogReadFixture()
        let key = FilmCatalogReadCache.Key(viewer: nil, kind: .approved)
        async let first = cache.read(key) { try await source.load() }
        async let second = cache.read(key) { try await source.load() }
        let (a, b) = try await (first, second)
        XCTAssertEqual(a, b)
        let cached = try await cache.read(key) { try await source.load() }
        XCTAssertEqual(cached, a)
        let calls = await source.calls
        XCTAssertEqual(calls, 1)
    }

    func testCatalogSeparatesAccountsAndKindsAndInvalidatesOnRefresh() async throws {
        let cache = FilmCatalogReadCache()
        let source = CatalogReadFixture()
        let viewer = UUID()
        let approved = FilmCatalogReadCache.Key(viewer: viewer, kind: .approved)
        let first = try await cache.read(approved) { try await source.load() }
        let guest = try await cache.read(.init(viewer: nil, kind: .approved)) { try await source.load() }
        let trending = try await cache.read(.init(viewer: viewer, kind: .trending)) { try await source.load() }
        XCTAssertNotEqual(first, guest)
        XCTAssertNotEqual(first, trending)
        await cache.invalidate()
        let refreshed = try await cache.read(approved) { try await source.load() }
        XCTAssertNotEqual(first, refreshed)
        let calls = await source.calls
        XCTAssertEqual(calls, 4)
    }

    func testEngagementBatchGroupsPerPostAndPreservesEmptyPostsAndReplyCap() {
        let a = UUID(), b = UUID(), empty = UUID(), liker = UUID(), another = UUID()
        let likes = [SocialEngagementBatch.Row(post_id: a, user_id: liker),
                     SocialEngagementBatch.Row(post_id: b, user_id: another)]
        let authors = (0..<102).map { _ in UUID() }
        let replies = authors.map { SocialEngagementBatch.Row(post_id: a, user_id: $0) }
        let snapshots = SocialEngagementBatch.assemble(ids: [a, b, empty], likes: likes, replies: replies,
                                                       expectedLikes: 2, expectedReplies: 102)
        XCTAssertEqual(snapshots?[a]?.likeUsers, [liker])
        XCTAssertEqual(snapshots?[a]?.replyUsers, Array(authors.prefix(100)))
        XCTAssertEqual(snapshots?[b]?.likeUsers, [another])
        XCTAssertEqual(snapshots?[empty]?.likeUsers, [])
        XCTAssertEqual(snapshots?[empty]?.replyUsers, [])
    }

    func testEngagementBatchRejectsUnknownCountsAndTruncatedRows() {
        let post = UUID(), author = UUID()
        let row = SocialEngagementBatch.Row(post_id: post, user_id: author)
        XCTAssertNil(SocialEngagementBatch.assemble(ids: [post], likes: [row], replies: [],
                                                   expectedLikes: 2, expectedReplies: 0))
        XCTAssertNil(SocialEngagementBatch.assemble(ids: [post], likes: [row], replies: [],
                                                   expectedLikes: nil, expectedReplies: 0))
        XCTAssertNil(SocialEngagementBatch.assemble(ids: [UUID()], likes: [row], replies: [],
                                                   expectedLikes: 1, expectedReplies: 0))
    }
}

final class NativePlaybackResumeTests: XCTestCase {
    func testValidResumePosition() {
        XCTAssertEqual(NativePlaybackResume.seekSeconds(saved: 32, duration: 100), 32)
        XCTAssertEqual(NativePlaybackResume.seekSeconds(saved: 32, duration: .nan), 32)
    }

    func testInvalidOrEndOfFilmPositions() {
        XCTAssertNil(NativePlaybackResume.seekSeconds(saved: 0, duration: 100))
        XCTAssertNil(NativePlaybackResume.seekSeconds(saved: 10, duration: 100))
        XCTAssertNil(NativePlaybackResume.seekSeconds(saved: 100, duration: 100))
        XCTAssertNil(NativePlaybackResume.seekSeconds(saved: 101, duration: 100))
        XCTAssertNil(NativePlaybackResume.seekSeconds(saved: 32, duration: 0))
    }
}

final class LibraryGridMetricsTests: XCTestCase {
    func testCompactPhoneAndRegularPhoneFitWithinContainer() {
        for width in [CGFloat(280), 320, 390, 430] {
            let metrics = LibraryGridMetrics(availableWidth: width, accessibility: false)
            let total = CGFloat(metrics.columns) * metrics.posterWidth +
                CGFloat(metrics.columns - 1) * Spacing.md + Spacing.lg * 2
            XCTAssertLessThanOrEqual(total, width + 0.01)
        }
    }

    func testAccessibilityUsesSingleColumn() {
        let metrics = LibraryGridMetrics(availableWidth: 390, accessibility: true)
        XCTAssertEqual(metrics.columns, 1)
        XCTAssertGreaterThan(metrics.posterWidth, 0)
    }

    func testLargeWindowCapsContentWidth() {
        let metrics = LibraryGridMetrics(availableWidth: 1100, accessibility: false)
        XCTAssertEqual(metrics.columns, 3)
        XCTAssertLessThanOrEqual(CGFloat(metrics.columns) * metrics.posterWidth +
            CGFloat(metrics.columns - 1) * Spacing.md + Spacing.lg * 2, 650.01)
    }
}

extension PlaybackBoundaryTests {
    func testPrivateObjectKeysRequireSigningRatherThanBecomingNetworkURLs() {
        for path in ["films/86/movie.mp4", "films/bunny/87", "/films/86/movie.mp4", "folder.with.dot/movie.mp4"] {
            XCTAssertNil(PlaybackURLNormalizer.url(from: path))
            let film = Film(id: 86, title: "Private fixture", videoUrl: path, price: 13,
                            status: .approved, createdAt: Date())
            XCTAssertNil(film.directPlaybackURL)
        }
    }

    func testPlaybackURLRequiresHTTPSAndRejectsUserInfo() {
        for raw in ["http://cdn.example.com/film.mp4", "file:///tmp/film.mp4",
                    "javascript:alert(1)", "https://user:pass@cdn.example.com/film.mp4",
                    "https://films/86/movie.mp4", "https://localhost/film.mp4"] {
            XCTAssertNil(PlaybackURLNormalizer.url(from: raw))
        }
        XCTAssertNotNil(PlaybackURLNormalizer.url(from: "https://cdn.example.com/film.m3u8"))
        XCTAssertNotNil(PlaybackURLNormalizer.url(from: "//cdn.example.com/film.m3u8"))
    }

    func testCatalogSignedURLsAreRefreshedButSigningResponseRemainsUsable() {
        for raw in ["https://bucket.s3.amazonaws.com/movie.mp4",
                    "https://cdn.example.com/movie.mp4?Expires=10&Signature=example&Key-Pair-Id=test",
                    "https://bucket.s3.amazonaws.com/movie.mp4?X-Amz-Signature=test"] {
            guard let url = PlaybackURLNormalizer.url(from: raw) else {
                XCTFail("Valid HTTPS signing response rejected")
                continue
            }
            XCTAssertTrue(PlaybackURLNormalizer.requiresPlaybackSigning(url))
            let film = Film(id: 87, title: "Signed fixture", videoUrl: raw, price: 13,
                            status: .approved, createdAt: Date())
            XCTAssertNil(film.directPlaybackURL)
        }
        let publicFilm = Film(id: 99, title: "Public fixture", hlsUrl: "https://cdn.example.com/public.m3u8",
                              price: 0, status: .approved, createdAt: Date())
        XCTAssertEqual(publicFilm.directPlaybackURL?.host, "cdn.example.com")
        let paidFilm = Film(id: 98, title: "Paid fixture", hlsUrl: "https://cdn.example.com/paid.m3u8",
                            price: 13, status: .approved, createdAt: Date())
        XCTAssertNil(paidFilm.directPlaybackURL)
    }
}

#if FILMILA_ISOLATED_TEST_HOST
final class IsolatedHostTests: XCTestCase {
    func testTestBuildCannotUseProductionEndpoints() {
        XCTAssertEqual(Env.supabaseURL.host, "filmila-ci.invalid")
        XCTAssertEqual(Env.apiBaseURL.host, "filmila-ci.invalid")
        XCTAssertEqual(Env.supabaseAnonKey, "filmila-test-no-credentials")
    }
}
#endif

// Forum fixtures never access production or write to Supabase.
private final class ForumCommentFixture: ForumRepositoryProtocol {
    var comments: [ForumComment] = []
    var created = 0
    var shouldFailReads = false
    var shouldFailWrite = false

    func fetchCategories() async throws -> [ForumCategory] { [] }
    func fetchPosts(categoryId: Int?) async throws -> [ForumPost] { [] }
    func fetchPost(id: Int) async throws -> ForumPost { ForumPost(id: id, title: "Test post") }
    func fetchComments(postId: Int) async throws -> [ForumComment] {
        if shouldFailReads { throw URLError(.notConnectedToInternet) }
        return comments
    }
    func createComment(postId: Int, content: String, viewer: UUID) async throws {
        if shouldFailWrite { throw URLError(.notConnectedToInternet) }
        created += 1
        comments.append(ForumComment(id: created, postId: postId, content: content, authorId: viewer))
    }
    func deleteComment(id: Int, viewer: UUID) async throws { comments.removeAll { $0.id == id } }
}

extension FilmsRepositoryTests {
    @MainActor
    func testForumSuccessfulWriteCanRetryReadWithoutResending() async {
        let fixture = ForumCommentFixture()
        let viewer = UUID()
        let vm = PostDetailViewModel(postId: 1, repository: fixture)
        await vm.load(viewer: viewer)
        fixture.shouldFailReads = true
        let sent = await vm.submitComment("  Test reply  ", viewer: viewer)
        XCTAssertTrue(sent)
        XCTAssertTrue(vm.commentsNeedRefresh)
        XCTAssertEqual(fixture.created, 1)
        fixture.shouldFailReads = false
        await vm.retryCommentRefresh()
        XCTAssertFalse(vm.commentsNeedRefresh)
        XCTAssertEqual(vm.comments.first?.content, "Test reply")
        XCTAssertEqual(vm.comments.first?.authorId, viewer)
        XCTAssertEqual(fixture.created, 1)
    }

    @MainActor
    func testForumRejectsStaleViewerAndInvalidDraftWithoutWrites() async {
        let fixture = ForumCommentFixture()
        let viewer = UUID()
        let vm = PostDetailViewModel(postId: 1, repository: fixture)
        await vm.load(viewer: viewer)
        let blank = await vm.submitComment("  ", viewer: viewer)
        let oversized = await vm.submitComment(String(repeating: "a", count: 2001), viewer: viewer)
        let stale = await vm.submitComment("Reply", viewer: UUID())
        XCTAssertFalse(blank)
        XCTAssertFalse(oversized)
        XCTAssertFalse(stale)
        XCTAssertEqual(fixture.created, 0)
    }
}

extension FilmsRepositoryTests {
    func testCommentIdentityUsesPublicNameAndRealHandleOnly() {
        XCTAssertEqual(CommentIdentity.displayName([" ", "مقرن"]), "مقرن")
        XCTAssertNil(CommentIdentity.displayName(["name@example.invalid", nil]))
        XCTAssertEqual(CommentIdentity.publicHandle("megren"), "@megren")
        XCTAssertNil(CommentIdentity.publicHandle("someone@example.invalid"))
        XCTAssertNil(CommentIdentity.publicHandle(nil))
        XCTAssertEqual(CommentIdentity.initials("Megren Faleh"), "MF")
        XCTAssertEqual(CommentIdentity.initials("مقرن فالح"), "مف")
    }
}

extension FilmsRepositoryTests {
    func testCommentMutationRejectsChangedOrMissingSession() throws {
        let viewer = UUID()
        XCTAssertNoThrow(try CommentWriteIdentity.require(expected: viewer, actual: viewer))
        XCTAssertThrowsError(try CommentWriteIdentity.require(expected: viewer, actual: UUID()))
        XCTAssertThrowsError(try CommentWriteIdentity.require(expected: viewer, actual: nil))
    }
}

extension FilmsRepositoryTests {
    func testForumSocialIdentityMustMatchStoredAuthor() {
        let owner = UUID()
        let other = UUID()
        let correct = SocialPublicCommentAuthor(user_id: owner, display_name: "Cinema fan", username: "cinema99", avatar_url: nil)
        let wrong = SocialPublicCommentAuthor(user_id: other, display_name: "Other profile", username: "other", avatar_url: nil)
        var post = ForumPost(id: 1, title: "Test", authorDisplayName: "Legacy", authorId: owner)
        post.applySocialIdentity(wrong)
        XCTAssertEqual(post.displayAuthorName, "Legacy")
        post.applySocialIdentity(correct)
        XCTAssertEqual(post.displayAuthorName, "Cinema fan")
        XCTAssertEqual(post.socialIdentity?.username, "cinema99")
        var comment = ForumComment(id: 1, postId: 1, content: "Test", authorDisplayName: "Legacy", authorId: owner)
        comment.applySocialIdentity(wrong)
        XCTAssertNil(comment.socialIdentity)
        comment.applySocialIdentity(correct)
        XCTAssertEqual(comment.displayAuthorName, "Cinema fan")
        XCTAssertEqual(comment.authorId, owner)
    }
}

extension FilmsRepositoryTests {
    func testPrimaryNameIsAuthoritativeRatherThanLegacyName() {
        let profile = Profile(id: UUID(), role: "VIEWER", fullName: "Legacy",
                              displayName: "Primary", email: nil, avatarUrl: nil, apnsToken: nil)
        XCTAssertEqual(profile.resolvedDisplayName, "Primary")
    }

    func testPublicSocialNameDoesNotInferOrTruncateIdentity() {
        XCTAssertEqual(Profile.publicSocialName("  مقرن فالح  "), "مقرن فالح")
        XCTAssertNil(Profile.publicSocialName(nil))
        XCTAssertNil(Profile.publicSocialName("  "))
        XCTAssertNil(Profile.publicSocialName("name@example.invalid"))
        XCTAssertNil(Profile.publicSocialName(UUID().uuidString))
        XCTAssertNil(Profile.publicSocialName(String(repeating: "a", count: 41)))
        XCTAssertNil(Profile.publicSocialName("Name\nSecond"))
        XCTAssertEqual(Profile.publicSocialName(String(repeating: "a", count: 40)), String(repeating: "a", count: 40))
    }
}

extension FilmsRepositoryTests {
    func testGenreCatalogNormalizesAndFiltersWithoutDroppingUnclassifiedFilms() {
        func film(_ id: Int, _ genre: String?) -> Film {
            Film(id: id, title: "Film \(id)", price: 0, status: .approved, genre: genre, createdAt: Date())
        }
        let films = [film(1, "Drama"), film(2, " drama "), film(3, "Thriller"), film(4, nil), film(5, " ")]
        XCTAssertEqual(HomeGenreCatalog.keys(in: films), ["drama", "thriller"])
        XCTAssertEqual(HomeGenreCatalog.filtered(films, genre: "DRAMA").map(\.id), [1, 2])
        XCTAssertEqual(HomeGenreCatalog.filtered(films, genre: "thriller").map(\.id), [3])
        XCTAssertEqual(HomeGenreCatalog.filtered(films, genre: nil), films)
        XCTAssertTrue(HomeGenreCatalog.filtered(films, genre: "horror").isEmpty)
    }
}

final class DiscoverCatalogFilterTests: XCTestCase {
    func testDurationBoundariesAreInclusiveAndExcludeUnknownValues() {
        for duration in DiscoverDuration.allCases {
            let maximum = duration.rawValue * 60
            XCTAssertTrue(duration.includes(1))
            XCTAssertTrue(duration.includes(maximum - 1))
            XCTAssertTrue(duration.includes(maximum))
            XCTAssertFalse(duration.includes(maximum + 1))
            XCTAssertFalse(duration.includes(0))
            XCTAssertFalse(duration.includes(-1))
            XCTAssertFalse(duration.includes(nil))
        }
    }

    func testCombinedFiltersUseApprovedFilmLocalizedFieldsAndExactDuration() {
        let film = Film(id: 1, title: "A Journey", titleAr: "رحلة قصيرة",
                        description: "A night train", descriptionAr: "قطار الليل",
                        price: 13, status: .approved, genre: " Drama ",
                        duration: 900, filmmaker: "Nora Ali", createdAt: Date())
        XCTAssertTrue(DiscoverCatalogFilter.matches(film, query: "رحلة", genre: "drama", duration: .fifteen))
        XCTAssertTrue(DiscoverCatalogFilter.matches(film, query: "قطار", genre: nil, duration: nil))
        XCTAssertTrue(DiscoverCatalogFilter.matches(film, query: "NORA", genre: "Drama", duration: .thirty))
        XCTAssertTrue(DiscoverCatalogFilter.matches(film, query: "drama", genre: nil, duration: .fifteen))
        XCTAssertFalse(DiscoverCatalogFilter.matches(film, query: "رحلة", genre: "Drama", duration: .five))
        XCTAssertFalse(DiscoverCatalogFilter.matches(film, query: "رحلة", genre: "Comedy", duration: .thirty))
        XCTAssertFalse(DiscoverCatalogFilter.matches(film, query: "missing", genre: nil, duration: nil))
    }

    func testDeduplicationApprovalAndPrivateFilmmakerProtection() {
        let approved = Film(id: 1, title: "Film", price: 13, status: .approved,
                            genre: "Drama", duration: nil, filmmaker: "private@example.invalid", createdAt: Date())
        let pending = Film(id: 2, title: "Film", price: 13, status: .pending, duration: 120, createdAt: Date())
        let rejected = Film(id: 3, title: "Film", price: 13, status: .rejected, duration: 120, createdAt: Date())
        XCTAssertEqual(DiscoverCatalogFilter.uniqueApproved([approved, pending, rejected, approved]).map(\.id), [1])
        XCTAssertFalse(DiscoverCatalogFilter.matches(approved, query: "private@", genre: nil, duration: nil))
        XCTAssertFalse(DiscoverCatalogFilter.matches(approved, query: "", genre: nil, duration: .thirty))
        XCTAssertFalse(DiscoverCatalogFilter.matches(pending, query: "Film", genre: nil, duration: .five))
        XCTAssertFalse(DiscoverCatalogFilter.matches(rejected, query: "Film", genre: nil, duration: .five))
        XCTAssertTrue(DiscoverCatalogFilter.matches(approved, query: "", genre: nil, duration: nil))
    }
}

final class RootTabVisibilityTests: XCTestCase {
    func testTabBarOnlyAppearsOnSelectedVisibleRoot() {
        XCTAssertTrue(RootTabKeyboardFocusKey.showsBar(drawerOpen: false, editing: false, rootVisible: true, selected: true))
        XCTAssertFalse(RootTabKeyboardFocusKey.showsBar(drawerOpen: false, editing: false, rootVisible: false, selected: true))
        XCTAssertFalse(RootTabKeyboardFocusKey.showsBar(drawerOpen: false, editing: false, rootVisible: true, selected: false))
        XCTAssertFalse(RootTabKeyboardFocusKey.showsBar(drawerOpen: true, editing: false, rootVisible: true, selected: true))
        XCTAssertFalse(RootTabKeyboardFocusKey.showsBar(drawerOpen: false, editing: true, rootVisible: true, selected: true))
    }
}
