import SwiftUI

struct SearchResultRowCard: View {
    let film: Film
    var discoverStyle: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: discoverStyle ? 12 : Spacing.md) {
            CachedAsyncImage(url: film.thumbnailUrl)
                .frame(width: FilmListingPosterMetrics.rowWidth, height: FilmListingPosterMetrics.rowHeight)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(FilmilaColors.cardBorder))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(film.displayTitle)
                    .font(.filmilaTitleSm)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let filmmaker = film.publicFilmmakerDisplayName {
                    Text(filmmaker)
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .lineLimit(1)
                }

                let metadata = [film.localizedGenreLabel, film.formattedDurationForListing]
                    .compactMap { $0 }.joined(separator: " · ")
                if !metadata.isEmpty {
                    Text(metadata)
                        .lineLimit(2)
                        .font(.filmilaCaptionMd)
                        .foregroundStyle(FilmilaColors.textSecondary)
                }
                if let rating = film.averageRating, Film.hasDisplayableAverageRating(rating) {
                    Label(Film.formattedAverageRating(rating), systemImage: "star.fill")
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                        .accessibilityLabel(Text(String(localized: "detail_rating_accessibility")))
                        .accessibilityValue(Text(Film.formattedAverageRating(rating)))
                }
            }

            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .font(.filmilaCapsBadge)
                .foregroundStyle(FilmilaColors.textMuted)
                .accessibilityHidden(true)
        }
        .padding(discoverStyle ? 10 : Spacing.md)
        .background(discoverStyle ? FilmilaColors.surface : FilmilaColors.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: discoverStyle ? 12 : 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: discoverStyle ? 12 : 14, style: .continuous)
                .strokeBorder(FilmilaColors.cardBorder, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }
}

#if DEBUG
#Preview {
    SearchResultRowCard(
        film: Film(
            id: 1,
            title: "Nour of Riyadh",
            thumbnailUrl: "https://picsum.photos/200",
            price: 18,
            status: .approved,
            genre: "Drama",
            duration: 1080,
            viewCount: 0,
            filmmaker: "Nora Al-Dossary",
            createdAt: Date()
        )
    )
    .padding()
    .background(FilmilaColors.background)
    .preferredColorScheme(.dark)
}
#endif
