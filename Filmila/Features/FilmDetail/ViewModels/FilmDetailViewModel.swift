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
    @Published private(set) var viewerID: UUID?
    @Published private(set) var sendingComment = false
    @Published private(set) var savingRating = false
    @Published private(set) var savingWatchlist = false

    func load(viewer: UUID?) async {
        viewerID = viewer
        generation += 1
        let request = generation
        verification += 1
        accessState = .checking
        errorMessage = nil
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
            } catch {
                if request == generation { errorMessage = String(localized: "detail_unavailable_body") }
                return
            }
        }
        await checkAccess()
        guard request == generation, !Task.isCancelled else { return }

        async let commentsResult = try? filmsRepo.fetchCommentsWithAuthors(filmId: filmId)
        async let aggregate = try? filmsRepo.fetchFilmRatingsAggregate(filmId: filmId)
        if viewer != nil {
            async let rating = try? filmsRepo.fetchUserFilmRating(filmId: filmId)
            async let saved = try? filmsRepo.isFilmInWatchlist(filmId: filmId)
            async let liked = try? filmsRepo.isFilmInFavorites(filmId: filmId)
            let values = await (rating, saved, liked)
            guard request == generation, !Task.isCancelled else { return }
            userRating = values.0
            isInWatchlist = values.1 ?? false
            isInFavorites = values.2 ?? false
        }
        let (rows, stats) = await (commentsResult, aggregate)
        guard request == generation, !Task.isCancelled else { return }
        if let rows { comments = rows }
        if let stats {
            averageRating = stats.average
            ratingCount = stats.count
        }
        if let email = film?.filmmaker?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
            let profile = try? await filmsRepo.fetchFilmmakerProfile(filmmakerEmail: email)
            if request == generation { filmmakerProfile = profile }
        }
    }

    func checkAccess() async {
        guard let film else { return }
        verification += 1
        let request = verification
        accessState = .checking
        guard film.isFree || viewerID != nil else {
            accessState = .locked
            return
        }
        let result = await AccessState.verify(film, with: accessChecker)
        if request == verification { accessState = result }
    }

    func toggleWatchlist() async {
        guard !savingWatchlist else { return }
        let request = generation
        savingWatchlist = true
        defer { savingWatchlist = false }
        guard let film else { return }
        do {
            try await filmsRepo.toggleWatchlist(filmId: film.id, add: !isInWatchlist)
            guard request == generation else { return }
            isInWatchlist.toggle()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func toggleFavorite() async {
        guard let film else { return }
        do {
            try await filmsRepo.toggleFavorite(filmId: film.id, add: !isInFavorites)
            isInFavorites.toggle()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func submitRating(_ rating: Int) async {
        guard !savingRating, rating >= 1, rating <= 5 else { return }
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
                    format: String(localized: "detail_rating_thanks_average_format"),
                    Film.formattedAverageRating(averageRating)
                )
            } else {
                ratingFeedbackMessage = String(
                    format: String(localized: "detail_rating_your_stars_format"),
                    rating
                )
            }
        } catch {
            ratingFeedbackMessage = nil
            errorMessage = String(localized: "auth_error_request_failed")
        }
    }

    func clearRatingFeedbackMessage() {
        ratingFeedbackMessage = nil
    }

    func submitComment(_ text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sendingComment, !trimmed.isEmpty else { return false }
        let request = generation
        sendingComment = true
        errorMessage = nil
        defer { sendingComment = false }
        do {
            try await filmsRepo.insertComment(filmId: filmId, text: trimmed)
            let refreshed = try? await filmsRepo.fetchCommentsWithAuthors(filmId: filmId)
            guard request == generation else { return false }
            if let refreshed { comments = refreshed }
            return true
        } catch {
            errorMessage = String(localized: "comment_failed")
            return false
        }
    }

    func deleteComment(id: UUID) async {
        do {
            try await filmsRepo.deleteComment(id: id, filmId: filmId)
            comments = try await filmsRepo.fetchCommentsWithAuthors(filmId: filmId)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func setErrorMessage(_ message: String?) {
        errorMessage = message
    }
}
