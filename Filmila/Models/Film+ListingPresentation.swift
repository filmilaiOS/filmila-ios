import Foundation

extension Film {
    /// Human-readable duration for listings and hero (matches detail copy).
    var formattedDurationForListing: String? {
        guard let seconds = duration, seconds > 0 else { return nil }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return String(format: String(localized: "detail_duration_hm"), hours, minutes)
        }
        return String(format: String(localized: "detail_duration_m"), minutes)
    }

    /// A catalog average can be valid even when the number of voters is unavailable.
    static func hasDisplayableAverageRating(_ average: Double) -> Bool {
        average.isFinite && (1.0...5.0).contains(average)
    }

    static func formattedAverageRating(_ average: Double) -> String {
        String(format: "%.1f", average)
    }

    /// Catalog `filmmaker` is often an account email. Show a name only.
    var publicFilmmakerDisplayName: String? {
        guard let raw = (isV2 ? v2FilmmakerDisplayName : filmmaker)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.contains("@") || raw.lowercased().hasPrefix("system:") {
            return nil
        }
        return raw
    }

    /// Maps known catalog genre keys through the same localization table as Search.
    var localizedGenreLabel: String? {
        guard let raw = genre?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return Self.localizedGenreName(raw)
    }

    static func localizedGenreName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "drama":
            AppLanguage.prefersArabic ? "دراما" : "Drama"
        case "comedy":
            AppLanguage.prefersArabic ? "كوميديا" : "Comedy"
        case "documentary":
            AppLanguage.prefersArabic ? "وثائقي" : "Documentary"
        case "animation":
            AppLanguage.prefersArabic ? "رسوم متحركة" : "Animation"
        case "horror":
            AppLanguage.prefersArabic ? "رعب" : "Horror"
        case "romance":
            AppLanguage.prefersArabic ? "رومانسي" : "Romance"
        case "thriller":
            AppLanguage.prefersArabic ? "إثارة" : "Thriller"
        default:
            raw
        }
    }
}
