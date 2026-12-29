import SwiftUI

enum FilmListingPosterMetrics {
    /// Compact list thumbnail (Search / Profile rows). 2:3 portrait.
    static let rowWidth: CGFloat = 60
    static var rowHeight: CGFloat { rowWidth * 3 / 2 }
}

struct FilmPosterCard: View {
    let film: Film
    var width: CGFloat = 130
    var averageRating: Double?
    /// When set, draws a progress track at the bottom of the poster image (e.g. continue watching).
    var bottomProgress: CGFloat?
    /// Home uses a compact rating overlay; other screens retain listing metadata.
    var homePresentation: Bool = false

    private var posterHeight: CGFloat {
        width * 3 / 2
    }

    private var durationBadge: String? {
        film.formattedDurationForListing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ZStack(alignment: .top) {
                CachedAsyncImage(url: film.thumbnailUrl)
                    .frame(width: width, height: posterHeight)
                    .clipped()
                    .accessibilityHidden(true)

                if let bottomProgress {
                    VStack {
                        Spacer(minLength: 0)
                        ZStack(alignment: .leading) {
                            Rectangle()
                                .fill(FilmilaColors.overlayScrim)
                                .frame(height: 3)
                            Rectangle()
                                .fill(FilmilaColors.accent)
                                .frame(width: max(0, width * bottomProgress), height: 3)
                        }
                    }
                }
            }
            .frame(width: width, height: posterHeight)
            .clipShape(RoundedRectangle(cornerRadius: homePresentation ? 12 : 14, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if homePresentation, let averageRating, Film.hasDisplayableAverageRating(averageRating) {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(FilmilaColors.cinemaCyan)
                            .accessibilityHidden(true)
                        Text(Film.formattedAverageRating(averageRating))
                            .font(.filmilaCaptionMd.monospacedDigit())
                            .foregroundStyle(FilmilaColors.textPrimary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.82), in: Capsule())
                    .padding(8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(String(localized: "detail_rating_accessibility")))
                    .accessibilityValue(Text(Film.formattedAverageRating(averageRating)))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: homePresentation ? 12 : 14, style: .continuous)
                    .strokeBorder(FilmilaColors.cardBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(film.displayTitle)
                    .font(.filmilaTitleSm)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .lineLimit(2, reservesSpace: true)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
                    .accessibilityLabel(Text(film.displayTitle))

                if !homePresentation, let genre = film.localizedGenreLabel {
                    Text(genre)
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .lineLimit(1)
                }
                if durationBadge != nil || (!homePresentation && averageRating.map { Film.hasDisplayableAverageRating($0) } == true) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { listingMetadata }
                        VStack(alignment: .leading, spacing: 3) { listingMetadata }
                    }
                    .font(.filmilaCaption)
                    .foregroundStyle(FilmilaColors.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: width, alignment: .topLeading)
    }

    @ViewBuilder
    private var listingMetadata: some View {
        if let durationBadge {
            Text(durationBadge)
                .lineLimit(1)
        }
        if !homePresentation, let averageRating, Film.hasDisplayableAverageRating(averageRating) {
            HStack(spacing: 3) {
                Image(systemName: "star.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(FilmilaColors.cinemaCyan)
                Text(Film.formattedAverageRating(averageRating))
                    .monospacedDigit()
            }
        }
    }
}

#if DEBUG
#Preview {
    FilmPosterCard(
        film: Film(
            id: 1,
            title: "Sample",
            description: "Desc",
            thumbnailUrl: "https://picsum.photos/320/480",
            price: 19.99,
            status: .approved,
            genre: "Drama",
            duration: 3720,
            viewCount: 0,
            createdAt: Date()
        ),
        width: 130,
        averageRating: 4.3
    )
    .padding()
    .background(FilmilaColors.background)
    .preferredColorScheme(.dark)
}
#endif
