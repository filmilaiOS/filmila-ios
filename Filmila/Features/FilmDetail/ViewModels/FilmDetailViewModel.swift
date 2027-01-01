import Combine
import Foundation

enum AccessState: Equatable {
    case checking
    case free
    case purchased
    case locked
    case verificationFailed

    static func verify(_ film: Film, with checker: AccessCheckerProtocol) async -> AccessState {
        if film.isFree { return .free }
        do { return try await checker.hasAccess(to: film) ? .purchased : .locked }
        catch { return .verificationFailed }
    }
}

@MainActor
final class FilmDetailViewModel: ObservableObject {
    @Published private(set) var film: Film?
    @Published private(set) var accessState: AccessState = .checking
    @Published private(set) var comments: [CommentDisplay] = []
    @Published private(set) var averageRating: Double = 0
    @Published private(set) var ratingCount: Int = 0
    @Published private(set) var userRating: Int?
    @Published private(set) var ratingFeedbackMessage: String?
    @Published private(set) var filmmakerProfile: FilmmakerProfile?
    @Published private(set) var isInWatchlist: Bool = false
    @Published private(set) var isInFavorites: Bool = false
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var commentFeedbackMessage: String?
    @Published private(set) var commentsFailed = false
    @Published private(set) var commentsLoading = false
    @Published private(set) var ratingsFailed = false

    private let filmId: Int
    private let filmsRepo: FilmsRepositoryProtocol
    private let accessChecker: AccessCheckerProtocol

    init(filmId: Int, container: AppContainer) {
        self.filmId = filmId
        filmsRepo = container.filmsRepo
        accessChecker = container.accessChecker
    }

    private var generation = 0
    private var verification = 0
    private var watchlistRevision = 0
    @Published private(set) var viewerID: UUID?
    @Published private(set) var sendingComment = false
    @Published private(set) var savingRating = false
    @Published private(set) var savingWatchlist = false
    @Published private(set) var savingFavorite = false

    func load(viewer: UUID?) async {
        if viewerID != viewer {
            comments = []
            // Private library fallback metadata must not survive account changes.
            if film?.isV2 == true { film = nil; filmmakerProfile = nil }
        }
        viewerID = viewer
        generation += 1
        watchlistRevision += 1
        let savedRevision = watchlistRevision
        let request = generation
        verification += 1
        accessState = .checking
        errorMessage = nil
        commentFeedbackMessage = nil
        commentsFailed = false
        commentsLoading = false
        ratingsFailed = false
        userRating = nil
        ratingFeedbackMessage = nil
        isInWatchlist = false
        isInFavorites = false
        isLoading = true
        defer { if request == generation { isLoading = false } }
        if film == nil {
            do {
                let fetched = try await filmsRepo.fetchFilm(id: filmId)
                guard request == generation, !Task.isCancelled else { return }
                film = fetched
                averageRating = fetched.averageRating ?? 0
            } catch {
                if request == generation { errorMessage = String(localized: "detail_unavailable_body") }
                return
            }
        }
        // Access verification remains authoritative, but public content need not wait for it.
        async let access: Void = checkAccess()
        async let commentsResult: Void = refreshComments(generation: request)
        async let aggregate = try? filmsRepo.fetchFilmRatingsAggregate(filmId: filmId)
        async let director: Void = refreshDirector(generation: request)
        if viewer != nil {
            async let rating = try? filmsRepo.fetchUserFilmRating(filmId: filmId)
            async let saved = try? filmsRepo.isFilmInWatchlist(filmId: filmId)
            async let liked = try? filmsRepo.isFilmInFavorites(filmId: filmId)
            let values = await (rating, saved, liked)
            guard request == generation, !Task.isCancelled else { return }
            userRating = values.0
            if savedRevision == watchlistRevision { isInWatchlist = values.1 ?? false }
            isInFavorites = values.2 ?? false
        }
        let stats = await aggregate
        guard request == generation, !Task.isCancelled else { return }
        if let stats {
            averageRating = stats.average
            ratingCount = stats.count
        } else {
            ratingsFailed = true
        }
        _ = await (access, commentsResult, director)
    }

    private var commentsRevision = 0

    func refreshComments() async {
        await refreshComments(generation: generation)
    }

    private func refreshComments(generation request: Int) async {
        guard request == generation, !Task.isCancelled else { return }
        commentsRevision += 1
        let revision = commentsRevision
        commentsLoading = true
        commentsFailed = false
        defer {
            if request == generation, revision == commentsRevision { commentsLoading = false }
        }
        do {
            let rows = try await filmsRepo.fetchCommentsWithAuthors(filmId: filmId)
            guard request == generation, revision == commentsRevision, !Task.isCancelled else { return }
            comments = rows
        } catch {
            guard request == generation, revision == commentsRevision, !Task.isCancelled else { return }
            commentsFailed = true
        }
    }

    private func refreshDirector(generation request: Int) async {
        guard let email = film?.filmmaker?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty else { return }
        let profile = try? await filmsRepo.fetchFilmmakerProfile(filmmakerEmail: email)
        if request == generation, !Task.isCancelled { filmmakerProfile = profile }
    }

    func refreshRatingSummary() async {
        let request = generation
        do {
            let stats = try await filmsRepo.fetchFilmRatingsAggregate(filmId: filmId)
            guard request == generation, !Task.isCancelled else { return }
            averageRating = stats.average
            ratingCount = stats.count
            ratingsFailed = false
        } catch {
            if request == generation, !Task.isCancelled { ratingsFailed = true }
        }
    }

    func checkAccess() async {
        guard let film, !Task.isCancelled else { return }
        verification += 1
        let request = verification
        accessState = .checking
        guard film.isFree || viewerID != nil else {
            accessState = .locked
            return
        }
        let result = await AccessState.verify(film, with: accessChecker)
        if request == verification, !Task.isCancelled { accessState = result }
    }

    func applyWatchlistChange(_ change: FilmWatchlistChange) {
        guard change.filmID == filmId, change.viewerID == viewerID else { return }
        watchlistRevision += 1
        isInWatchlist = change.isSaved
    }

    func toggleWatchlist() async {
        guard viewerID != nil, !savingWatchlist else { return }
        let request = generation
        savingWatchlist = true
        defer { savingWatchlist = false }
        guard let film else { return }
        let desired = !isInWatchlist
        watchlistRevision += 1
        do {
            try await filmsRepo.toggleWatchlist(filmId: film.id, add: desired)
            guard request == generation else { return }
            isInWatchlist = desired
        } catch {
            if request == generation { errorMessage = String(localized: "auth_error_request_failed") }
        }
    }

    func toggleFavorite() async {
        guard viewerID != nil, let film, !savingFavorite else { return }
        let request = generation
        let desired = !isInFavorites
        savingFavorite = true
        defer { savingFavorite = false }
        do {
            try await filmsRepo.toggleFavorite(filmId: film.id, add: desired)
            guard request == generation else { return }
            isInFavorites = desired
        } catch {
            guard request == generation else { return }
            errorMessage = String(localized: "auth_error_request_failed")
        }
    }

    func submitRating(_ rating: Int) async {
        guard viewerID != nil, !savingRating, rating >= 1, rating <= 5 else { return }
        errorMessage = nil
        let request = generation
        savingRating = true
        defer { savingRating = false }
        do {
            try await filmsRepo.upsertUserFilmRating(filmId: filmId, rating: rating)
            guard request == generation else { return }
            userRating = rating
            if let agg = try? await filmsRepo.fetchFilmRatingsAggregate(filmId: filmId) {
                guard request == generation else { return }
                averageRating = agg.average
                ratingCount = agg.count
            }
            if averageRating > 0 {
                ratingFeedbackMessage = String(
                    format: AppLanguageController.shared.localized("detail_rating_thanks_average_format"),
                    Film.formattedAverageRating(averageRating)
                )
            } else {
                ratingFeedbackMessage = String(
                    format: AppLanguageController.shared.localized("detail_rating_your_stars_format"),
                    rating
                )
            }
        } catch {
            guard request == generation else { return }
            ratingFeedbackMessage = nil
            errorMessage = String(localized: "auth_error_request_failed")
        }
    }

    func clearRatingFeedbackMessage() {
        ratingFeedbackMessage = nil
    }

    func submitComment(_ text: String, viewer: UUID?) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let viewer, viewer == viewerID, !sendingComment, !trimmed.isEmpty, trimmed.unicodeScalars.count <= 1000 else { return false }
        let request = generation
        sendingComment = true
        commentFeedbackMessage = nil
        defer { sendingComment = false }
        do {
            try await filmsRepo.insertComment(filmId: filmId, text: trimmed, viewer: viewer)
            guard request == generation else { return true }
            await refreshComments(generation: request)
            // Do not invite a duplicate submission if the insert succeeded but the read failed.
            if request == generation, commentsFailed {
                commentFeedbackMessage = String(localized: "film_comment_refresh_failed")
            }
            return true
        } catch {
            if request == generation { commentFeedbackMessage = String(localized: "comment_failed") }
            return false
        }
    }

    func deleteComment(id: UUID, viewer: UUID?) async {
        guard let viewer, viewer == viewerID,
              comments.contains(where: { $0.id == id && $0.userId == viewer }) else { return }
        let request = generation
        commentFeedbackMessage = nil
        do {
            try await filmsRepo.deleteComment(id: id, filmId: filmId, viewer: viewer)
            guard request == generation else { return }
            comments.removeAll { $0.id == id }
            await refreshComments(generation: request)
        } catch {
            if request == generation { commentFeedbackMessage = String(localized: "auth_error_request_failed") }
        }
    }

    func setErrorMessage(_ message: String?) {
        errorMessage = message
    }
}
