import Foundation
import Supabase

/// Local-only event; emitted after the existing watchlist write succeeds.
struct FilmWatchlistChange {
    static let notification = Notification.Name("Filmila.watchlist.changed")
    let viewerID: UUID
    let filmID: Int
    let isSaved: Bool
}

struct FilmFavoriteChange {
    static let notification = Notification.Name("Filmila.favorite.changed")
    let viewerID: UUID
}

enum FilmsRepositoryError: Error {
    case filmNotFound
}

/// In-memory catalog reads only. Detail, purchases, entitlements and user library never use this cache.
actor FilmCatalogReadCache {
    enum Kind: Hashable, Sendable { case approved, featured, trending }
    struct Key: Hashable, Sendable {
        let viewer: UUID?
        let kind: Kind
    }
    private struct Entry {
        let films: [Film]
        let expires: Date
    }
    private struct Pending {
        let id: UUID
        let task: Task<[Film], Error>
    }
    private let ttl: TimeInterval
    private var entries: [Key: Entry] = [:]
    private var pending: [Key: Pending] = [:]
    private var generation = 0

    init(ttl: TimeInterval = 45) { self.ttl = ttl }

    func read(_ key: Key, load: @escaping @Sendable () async throws -> [Film]) async throws -> [Film] {
        try Task.checkCancellation()
        let revision = generation
        let now = Date()
        entries = entries.filter { $0.value.expires > now }
        if let entry = entries[key] { return entry.films }
        if let existing = pending[key] {
            let films = try await existing.task.value
            guard revision == generation else { throw CancellationError() }
            try Task.checkCancellation()
            return films
        }
        let id = UUID()
        let task = Task { try await load() }
        pending[key] = Pending(id: id, task: task)
        do {
            let films = try await task.value
            guard revision == generation else { throw CancellationError() }
            // A refresh can replace this request while the network is still finishing.
            if pending[key]?.id == id {
                pending[key] = nil
                entries[key] = Entry(films: films, expires: Date().addingTimeInterval(ttl))
            }
            try Task.checkCancellation()
            return films
        } catch {
            if pending[key]?.id == id { pending[key] = nil }
            throw error
        }
    }

    func invalidate() {
        generation += 1
        entries.removeAll()
        for request in pending.values { request.task.cancel() }
        pending.removeAll()
    }
}

protocol LibraryReading: AnyObject {
    func fetchWatchlist() async throws -> [Film]
    func fetchFavorites() async throws -> [Film]
    /// Completed (and other) payment rows for the signed-in viewer, newest first.
    func fetchPurchaseHistory() async throws -> [FilmPayment]
    func fetchV2Library() async throws -> [Film]
    /// Approved films matching the given ids (order is not guaranteed).
    func fetchFilms(byIds ids: [Int]) async throws -> [Film]
}

extension LibraryReading {
    func fetchV2Library() async throws -> [Film] { [] }
}

protocol FilmsRepositoryProtocol: LibraryReading {
    func fetchApprovedFilms() async throws -> [Film]
    func fetchFilm(id: Int) async throws -> Film
    func fetchFilmmakerProfile(filmmakerEmail: String) async throws -> FilmmakerProfile?
    func fetchFilmmakerProfile(directorId: UUID) async throws -> FilmmakerProfile?
    func fetchApprovedFilms(filmmakerEmail: String) async throws -> [Film]
    func searchFilms(query: String, genre: String?) async throws -> [Film]
    func fetchFeatured() async throws -> [Film]
    func fetchTrending() async throws -> [Film]
    func invalidateCatalogCache() async
    /// Catalog already supplied these films without an average. Avoid fetching the same films again.
    func fetchMissingAverageRatings(forFilmIds ids: [Int]) async throws -> [Int: Double]
    func toggleWatchlist(filmId: Int, add: Bool) async throws
    func toggleFavorite(filmId: Int, add: Bool) async throws
    func fetchCommentsWithAuthors(filmId: Int) async throws -> [CommentDisplay]
    func fetchFilmRatingsAggregate(filmId: Int) async throws -> (average: Double, count: Int)
    /// Average star value (1…5) per film id for the given ids; films with no ratings are omitted.
    func fetchAverageRatings(forFilmIds ids: [Int]) async throws -> [Int: Double]
    func fetchUserFilmRating(filmId: Int) async throws -> Int?
    func upsertUserFilmRating(filmId: Int, rating: Int) async throws
    func insertComment(filmId: Int, text: String, viewer: UUID) async throws
    func deleteComment(id: UUID, filmId: Int, viewer: UUID) async throws
    func isFilmInWatchlist(filmId: Int) async throws -> Bool
    func isFilmInFavorites(filmId: Int) async throws -> Bool
}

extension FilmsRepositoryProtocol {
    func invalidateCatalogCache() async {}
    func fetchMissingAverageRatings(forFilmIds ids: [Int]) async throws -> [Int: Double] {
        try await fetchAverageRatings(forFilmIds: ids)
    }
}

/// Supabase tables assumed: `films`, `watchlist` (`viewer_id`, `film_id`), `favorite_films` (`viewer_id`, `film_id`),
/// `comments`, `film_ratings`, `profiles`.
final class LiveFilmsRepository: FilmsRepositoryProtocol {
    /// Columns confirmed on the `films` table (avoid selecting or ordering by missing columns).
    private let filmSelectColumns =
        "id,title,description,thumbnail_url,video_url,price,status,genre,duration,view_count,average_rating,filmmaker,updated_at"

    private var client: SupabaseClient { SupabaseManager.shared.client }
    private let catalogCache = FilmCatalogReadCache()

    func invalidateCatalogCache() async { await catalogCache.invalidate() }

    private func currentUserId() async throws -> UUID {
        try await client.auth.session.user.id
    }

    func fetchApprovedFilms() async throws -> [Film] {
        let client = self.client
        let columns = filmSelectColumns
        let key = FilmCatalogReadCache.Key(viewer: client.auth.currentSession?.user.id, kind: .approved)
        let rows = try await catalogCache.read(key) {
            guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
            let loaded: [Film] = try await client.from("films")
                .select(columns).eq("status", value: "approved").order("id", ascending: true).execute().value
            guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
            return FilmsApprovedCatalogPolicy.filterApprovedOnly(loaded)
        }
        guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
        // The public commercial endpoint is deliberately separate from legacy approved rows.
        let v2 = (try? await Self.fetchCommercialCatalog()) ?? []
        guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
        return Self.merge(legacy: rows, commercial: v2)
    }

    func fetchFilm(id: Int) async throws -> Film {
        let rows: [Film] = try await client.from("films")
            .select(filmSelectColumns)
            .eq("status", value: "approved")
            .eq("id", value: id)
            .limit(1)
            .execute()
            .value
        if let film = rows.first { return film }
        let viewer = client.auth.currentSession?.user.id
        if let films = try? await Self.fetchCommercialCatalog(filmId: id),
           let film = films.first(where: { $0.id == id }) {
            return film
        }
        // Purchased titles may outlive their public catalog listing; read only the viewer's own library.
        if let viewer, viewer == client.auth.currentSession?.user.id {
            let tickets = try await readV2Library()
            guard viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
            if let ticket = tickets.first(where: { $0.filmId == id && !$0.testMode }) {
                return ticket.film(catalog: nil)
            }
        }
        throw FilmsRepositoryError.filmNotFound
    }

    func fetchFilmmakerProfile(filmmakerEmail: String) async throws -> FilmmakerProfile? {
        try await PublicFilmmakerProfileFetcher.fetch(filmmakerEmail: filmmakerEmail)
    }

    func fetchFilmmakerProfile(directorId: UUID) async throws -> FilmmakerProfile? {
        try await PublicFilmmakerProfileFetcher.fetch(directorId: directorId)
    }

    func fetchApprovedFilms(filmmakerEmail: String) async throws -> [Film] {
        let trimmed = filmmakerEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return try await client.from("films")
            .select(filmSelectColumns)
            .eq("status", value: "approved")
            .eq("filmmaker", value: trimmed)
            .order("updated_at", ascending: false)
            .execute()
            .value
    }

    func searchFilms(query: String, genre: String?) async throws -> [Film] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var q = client.from("films").select(filmSelectColumns).eq("status", value: "approved")
        if !trimmed.isEmpty {
            let pattern = Self.ilikePattern(trimmed)
            q = q.or("title.ilike.\(pattern),description.ilike.\(pattern)")
        }
        if let genre, !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            q = q.eq("genre", value: genre.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let legacy: [Film] = try await q.order("updated_at", ascending: false).execute().value
        let v2 = ((try? await Self.fetchCommercialCatalog()) ?? []).filter { film in
            let matchesQuery = trimmed.isEmpty || film.title.localizedCaseInsensitiveContains(trimmed) ||
                (film.description?.localizedCaseInsensitiveContains(trimmed) ?? false)
            let genreFilter = genre?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return matchesQuery && (genreFilter.isEmpty || film.genre == genreFilter)
        }
        return Self.merge(legacy: legacy, commercial: v2)
    }

    func fetchFeatured() async throws -> [Film] {
        let client = self.client
        let columns = filmSelectColumns
        let key = FilmCatalogReadCache.Key(viewer: client.auth.currentSession?.user.id, kind: .featured)
        let rows = try await catalogCache.read(key) {
            guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
            let loaded: [Film] = try await client.from("films").select(columns).eq("status", value: "approved")
                .order("updated_at", ascending: false).limit(5).execute().value
            guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
            return loaded
        }
        guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
        let v2 = (try? await Self.fetchCommercialCatalog()) ?? []
        guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
        guard !v2.isEmpty else { return rows }
        return Array(Self.merge(legacy: rows, commercial: v2).sorted { $0.createdAt > $1.createdAt }.prefix(5))
    }

    func fetchTrending() async throws -> [Film] {
        let client = self.client
        let columns = filmSelectColumns
        let key = FilmCatalogReadCache.Key(viewer: client.auth.currentSession?.user.id, kind: .trending)
        let rows = try await catalogCache.read(key) {
            guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
            let loaded: [Film] = try await client.from("films").select(columns).eq("status", value: "approved")
                .order("view_count", ascending: false, nullsFirst: false)
                .order("updated_at", ascending: false).limit(20).execute().value
            guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
            return loaded
        }
        guard key.viewer == client.auth.currentSession?.user.id else { throw CancellationError() }
        return rows
    }

    func toggleWatchlist(filmId: Int, add: Bool) async throws {
        let userId = try await currentUserId()
        if add {
            let row = UserFilmRow(userId: userId, filmId: filmId)
            try await client.from("watchlist").insert(row).execute()
        } else {
            try await client.from("watchlist")
                .delete()
                .eq("viewer_id", value: userId.uuidString)
                .eq("film_id", value: filmId)
                .execute()
        }
        await MainActor.run {
            NotificationCenter.default.post(
                name: FilmWatchlistChange.notification,
                object: FilmWatchlistChange(viewerID: userId, filmID: filmId, isSaved: add)
            )
        }
    }

    func toggleFavorite(filmId: Int, add: Bool) async throws {
        let userId = try await currentUserId()
        if add {
            let row = UserFilmRow(userId: userId, filmId: filmId)
            try await client.from("favorite_films").insert(row).execute()
        } else {
            try await client.from("favorite_films")
                .delete()
                .eq("viewer_id", value: userId.uuidString)
                .eq("film_id", value: filmId)
                .execute()
        }
        guard client.auth.currentSession?.user.id == userId else { throw CancellationError() }
        await MainActor.run {
            NotificationCenter.default.post(name: FilmFavoriteChange.notification,
                                            object: FilmFavoriteChange(viewerID: userId))
        }
    }

    func fetchWatchlist() async throws -> [Film] {
        let userId = try await currentUserId()
        let rows: [FilmIdOnlyRow] = try await client
            .from("watchlist")
            .select("film_id")
            .eq("viewer_id", value: userId.uuidString)
            .execute()
            .value
        guard client.auth.currentSession?.user.id == userId else { throw CancellationError() }
        let films = try await fetchFilmsByIds(rows.map(\.filmId))
        guard client.auth.currentSession?.user.id == userId else { throw CancellationError() }
        return films
    }

    func fetchFavorites() async throws -> [Film] {
        let userId = try await currentUserId()
        let rows: [FilmIdOnlyRow] = try await client
            .from("favorite_films")
            .select("film_id")
            .eq("viewer_id", value: userId.uuidString)
            .execute()
            .value
        guard client.auth.currentSession?.user.id == userId else { throw CancellationError() }
        let films = try await fetchFilmsByIds(rows.map(\.filmId))
        guard client.auth.currentSession?.user.id == userId else { throw CancellationError() }
        return films
    }

    func fetchPurchaseHistory() async throws -> [FilmPayment] {
        let userId = try await currentUserId()
        return try await client.from("film_payments")
            .select()
            .eq("viewer_id", value: userId.uuidString)
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    func fetchFilms(byIds ids: [Int]) async throws -> [Film] {
        try await fetchFilmsByIds(ids)
    }

    func fetchV2Library() async throws -> [Film] {
        let viewer = try await currentUserId()
        let tickets = try await readV2Library().filter { !$0.testMode }
        guard !tickets.isEmpty else { return [] }
        let catalog = (try? await Self.fetchCommercialCatalog()) ?? []
        guard client.auth.currentSession?.user.id == viewer else { throw CancellationError() }
        let indexed = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return tickets.map { $0.film(catalog: indexed[$0.filmId]) }
    }

    private func readV2Library() async throws -> [V2LibraryRow] {
        let viewer = try await currentUserId()
        let rows: [V2LibraryRow] = try await client.rpc("filmila_v2_my_library").execute().value
        guard client.auth.currentSession?.user.id == viewer else { throw CancellationError() }
        return rows
    }

    private static func merge(legacy: [Film], commercial: [Film]) -> [Film] {
        var seen = Set(legacy.map(\.id))
        return legacy + commercial.filter { seen.insert($0.id).inserted }
    }

    private static func fetchCommercialCatalog(filmId: Int? = nil) async throws -> [Film] {
        guard var components = URLComponents(url: Env.apiBaseURL.appendingPathComponent("api/v2-catalog"),
                                             resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        if let filmId { components.queryItems = [URLQueryItem(name: "filmId", value: String(filmId))] }
        guard let url = components.url, url.scheme == "https" else { throw URLError(.badURL) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let rows = try JSONDecoder().decode([V2CatalogRow].self, from: data)
        return rows.compactMap { $0.film }
    }

    private static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    func fetchCommentsWithAuthors(filmId: Int) async throws -> [CommentDisplay] {
        let rows: [Comment] = try await client.from("comments")
            .select("id,film_id,viewer_id,comment,created_at")
            .eq("film_id", value: filmId)
            .order("created_at", ascending: false)
            .execute()
            .value
        struct Author: Decodable {
            let id: UUID
            let display_name: String?
            let avatar_url: String?
        }
        let ids = Array(Set(rows.map { $0.userId.uuidString }))
        var identities: [UUID: Author] = [:]
        var socialAuthors: [UUID: SocialPublicCommentAuthor] = [:]
        // Existing profile visibility rules apply. A failed name lookup must not hide comments.
        for start in stride(from: 0, to: ids.count, by: 100) {
            try Task.checkCancellation()
            let batch = Array(ids[start..<min(start + 100, ids.count)])
            async let authorResult: [Author]? = try? await client.from("profiles")
                .select("id,display_name,avatar_url").in("id", values: batch).execute().value
            async let socialResult: [SocialPublicCommentAuthor]? = try? await client.from("social_profiles")
                .select("user_id,display_name,username,avatar_url").in("user_id", values: batch).execute().value
            let (authors, publicAuthors) = await (authorResult, socialResult)
            try Task.checkCancellation()
            for author in authors ?? [] { identities[author.id] = author }
            for entry in publicAuthors ?? [] { socialAuthors[entry.user_id] = entry }
        }
        return rows.map {
            CommentDisplay(
                id: $0.id,
                filmId: $0.filmId,
                userId: $0.userId,
                content: $0.content,
                createdAt: $0.createdAt,
                authorDisplayName: CommentIdentity.displayName([socialAuthors[$0.userId]?.display_name, identities[$0.userId]?.display_name]),
                authorAvatarURL: socialAuthors[$0.userId] != nil ? socialAuthors[$0.userId]?.avatarURL : identities[$0.userId]?.avatar_url,
                authorUsername: socialAuthors[$0.userId]?.username
            )
        }
    }

    func fetchFilmRatingsAggregate(filmId: Int) async throws -> (average: Double, count: Int) {
        let film = try await fetchFilm(id: filmId)
        if let average = film.averageRating, average > 0 {
            return (average, 0)
        }

        struct Row: Decodable {
            let rating: Int
        }
        let rows: [Row] = try await client.from("film_ratings")
            .select("rating")
            .eq("film_id", value: filmId)
            .execute()
            .value
        guard !rows.isEmpty else { return (0, 0) }
        let sum = rows.reduce(0) { $0 + $1.rating }
        return (Double(sum) / Double(rows.count), rows.count)
    }

    func fetchAverageRatings(forFilmIds ids: [Int]) async throws -> [Int: Double] {
        let films = try await fetchFilms(byIds: ids)
        var result: [Int: Double] = [:]
        for film in films {
            if let average = film.averageRating, average > 0 {
                result[film.id] = average
            }
        }

        let missing = ids.filter { result[$0] == nil }
        guard !missing.isEmpty else { return result }
        let extra = try await fetchMissingAverageRatings(forFilmIds: missing)
        result.merge(extra) { old, _ in old }
        return result
    }

    func fetchMissingAverageRatings(forFilmIds ids: [Int]) async throws -> [Int: Double] {
        let missing = Array(Set(ids))
        guard !missing.isEmpty else { return [:] }
        var result: [Int: Double] = [:]
        struct Row: Decodable {
            let filmId: Int
            let rating: Int
            enum CodingKeys: String, CodingKey {
                case filmId = "film_id"
                case rating
            }
        }

        let rows: [Row] = try await client.from("film_ratings")
            .select("film_id, rating")
            .in("film_id", values: missing)
            .execute()
            .value

        var sums: [Int: (sum: Int, count: Int)] = [:]
        for row in rows {
            let cur = sums[row.filmId] ?? (0, 0)
            sums[row.filmId] = (cur.sum + row.rating, cur.count + 1)
        }
        for (filmId, pair) in sums where pair.count > 0 {
            result[filmId] = Double(pair.sum) / Double(pair.count)
        }
        return result
    }

    func fetchUserFilmRating(filmId: Int) async throws -> Int? {
        struct Row: Decodable {
            let rating: Int
        }
        let userId = try await currentUserId()
        let rows: [Row] = try await client.from("film_ratings")
            .select("rating")
            .eq("film_id", value: filmId)
            .eq("user_id", value: userId.uuidString)
            .limit(1)
            .execute()
            .value
        return rows.first?.rating
    }

    func upsertUserFilmRating(filmId: Int, rating: Int) async throws {
        let userId = try await currentUserId()
        let existingId: String? = try await {
            struct IdRow: Decodable {
                let id: UUID
            }
            let rows: [IdRow] = try await client.from("film_ratings")
                .select("id")
                .eq("film_id", value: filmId)
                .eq("user_id", value: userId.uuidString)
                .limit(1)
                .execute()
                .value
            return rows.first?.id.uuidString
        }()
        guard client.auth.currentSession?.user.id == userId else { throw CancellationError() }
        let row = FilmRatingUpsert(
            id: existingId ?? UUID().uuidString,
            filmId: filmId,
            userId: userId.uuidString,
            rating: rating,
            createdAt: Self.iso8601.string(from: Date())
        )
        try await client.from("film_ratings")
            .upsert(row, onConflict: "user_id,film_id")
            .execute()
    }

    func insertComment(filmId: Int, text: String, viewer: UUID) async throws {
        let userId = try await currentUserId()
        try CommentWriteIdentity.require(expected: viewer, actual: userId)
        try CommentWriteIdentity.require(expected: viewer, actual: client.auth.currentSession?.user.id)
        let row = CommentInsert(
            id: UUID().uuidString,
            filmId: filmId,
            viewerId: userId.uuidString,
            comment: text
        )
        try await client.from("comments").insert(row).execute()
    }

    func deleteComment(id: UUID, filmId: Int, viewer: UUID) async throws {
        let userId = try await currentUserId()
        try CommentWriteIdentity.require(expected: viewer, actual: userId)
        try CommentWriteIdentity.require(expected: viewer, actual: client.auth.currentSession?.user.id)
        try await client.from("comments")
            .delete()
            .eq("id", value: id.uuidString)
            .eq("film_id", value: filmId)
            .eq("viewer_id", value: userId.uuidString)
            .execute()
    }

    func isFilmInWatchlist(filmId: Int) async throws -> Bool {
        let userId = try await currentUserId()
        let rows: [FilmIdOnlyRow] = try await client.from("watchlist")
            .select("film_id")
            .eq("viewer_id", value: userId.uuidString)
            .eq("film_id", value: filmId)
            .limit(1)
            .execute()
            .value
        return !rows.isEmpty
    }

    func isFilmInFavorites(filmId: Int) async throws -> Bool {
        let userId = try await currentUserId()
        let rows: [FilmIdOnlyRow] = try await client.from("favorite_films")
            .select("film_id")
            .eq("viewer_id", value: userId.uuidString)
            .eq("film_id", value: filmId)
            .limit(1)
            .execute()
            .value
        return !rows.isEmpty
    }

    private func fetchFilmsByIds(_ ids: [Int]) async throws -> [Film] {
        let unique = Array(Set(ids)).sorted()
        guard !unique.isEmpty else { return [] }
        let legacy: [Film] = try await client.from("films")
            .select(filmSelectColumns)
            .eq("status", value: "approved")
            .in("id", values: unique)
            .order("updated_at", ascending: false)
            .execute()
            .value
        let missing = Set(unique).subtracting(legacy.map(\.id))
        guard !missing.isEmpty else { return legacy }
        let v2 = ((try? await Self.fetchCommercialCatalog()) ?? []).filter { missing.contains($0.id) }
        return Self.merge(legacy: legacy, commercial: v2)
    }

    private static func ilikePattern(_ raw: String) -> String {
        let escaped = raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%\(escaped)%"
    }

    private struct UserFilmRow: Encodable {
        let userId: UUID
        let filmId: Int
        enum CodingKeys: String, CodingKey {
            case userId = "viewer_id"
            case filmId = "film_id"
        }
    }

    private struct FilmIdOnlyRow: Decodable {
        let filmId: Int
        enum CodingKeys: String, CodingKey {
            case filmId = "film_id"
        }
    }

    private struct FilmRatingUpsert: Encodable {
        let id: String
        let filmId: Int
        let userId: String
        let rating: Int
        let createdAt: String

        enum CodingKeys: String, CodingKey {
            case id
            case filmId = "film_id"
            case userId = "user_id"
            case rating
            case createdAt = "created_at"
        }
    }

    private struct CommentInsert: Encodable {
        let id: String
        let filmId: Int
        let viewerId: String
        let comment: String

        enum CodingKeys: String, CodingKey {
            case id
            case filmId = "film_id"
            case viewerId = "viewer_id"
            case comment
        }
    }
}

/// Client-side guard matching the server contract for `fetchApprovedFilms` (unit-tested).
enum FilmsApprovedCatalogPolicy: Sendable {
    static func filterApprovedOnly(_ films: [Film]) -> [Film] {
        films.filter { $0.status == .approved }
    }
}

private struct V2CatalogRow: Decodable {
    let filmId: Int
    let title: String
    let description: String?
    let priceHalalas: Int
    let genre: String?
    let duration: Int?
    let filmmakerDisplayName: String?
    let firstAvailableAt: String
    let posterUrl: String?

    enum CodingKeys: String, CodingKey {
        case filmId = "film_id", title, description, priceHalalas = "price_halalas", genre, duration
        case filmmakerDisplayName = "filmmaker_display_name", firstAvailableAt = "first_available_at"
        case posterUrl = "poster_url"
    }

    var film: Film? {
        guard filmId > 0, priceHalalas > 0 else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: firstAvailableAt) ?? ISO8601DateFormatter().date(from: firstAvailableAt)
        guard let date else { return nil }
        return Film(id: filmId, title: title, description: description, thumbnailUrl: posterUrl,
                    price: Double(priceHalalas) / 100, status: .approved, genre: genre, duration: duration,
                    createdAt: date, isV2: true, v2FilmmakerDisplayName: filmmakerDisplayName)
    }
}

private struct V2LibraryRow: Decodable {
    let filmId: Int
    let title: String
    let status: String
    let ticketState: String?
    let testMode: Bool

    enum CodingKeys: String, CodingKey {
        case filmId = "film_id", title, status, ticketState = "ticket_state", testMode = "test_mode"
    }

    func film(catalog: Film?) -> Film {
        // Catalog price is unavailable for a delisted title. The zero placeholder is never
        // shown as free or used for access; the reader app has no V2 purchasing path.
        Film(id: filmId, title: catalog?.title ?? title, description: catalog?.description,
             thumbnailUrl: catalog?.thumbnailUrl, price: catalog?.price ?? 0, status: .approved,
             genre: catalog?.genre, duration: catalog?.duration, createdAt: catalog?.createdAt ?? .distantPast,
             isV2: true, v2FilmmakerDisplayName: catalog?.v2FilmmakerDisplayName,
             v2TicketState: ticketState ?? status)
    }
}
