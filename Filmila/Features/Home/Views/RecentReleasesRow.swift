import SwiftUI

struct RecentReleasesRow: View {
    let films: [Film]
    var averageRatingByFilmId: [Int: Double] = [:]
    var posterWidth: CGFloat = 144
    var onShowAll: (() -> Void)? = nil
    @Environment(\.container) private var container
    @ObservedObject private var language = AppLanguageController.shared

    var body: some View {
        if !films.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HomeSectionHeader(
                    title: language.localized("home_recent_releases"),
                    systemImage: "film",
                    onShowAll: onShowAll
                )

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(films) { film in
                            NavigationLink {
                                FilmDetailView(filmId: film.id, container: container)
                            } label: {
                                FilmPosterCard(
                                    film: film,
                                    width: posterWidth,
                                    averageRating: averageRatingByFilmId[film.id],
                                    homePresentation: true
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .padding(.top, 14)
        }
    }
}

struct HomeSectionHeader: View {
    let title: String
    var systemImage: String?
    var onShowAll: (() -> Void)? = nil
    @ObservedObject private var language = AppLanguageController.shared

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FilmilaColors.accent)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.filmilaTitle)
                .foregroundStyle(FilmilaColors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let onShowAll {
                Button(action: onShowAll) {
                    Text(language.localized("home_view_all"))
                        .font(.filmilaCaptionMd)
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(FilmilaCinematic.glassFill, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(FilmilaCinematic.glassBorder))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        RecentReleasesRow(
            films: [
                Film(id: 1, title: "Night Train", price: 0, status: .approved, genre: "Drama", duration: 3000, viewCount: 0, createdAt: Date())
            ]
        )
    }
    .environment(\.container, PreviewContainer())
    .environmentObject(AppLanguageController.shared)
    .background(FilmilaColors.background)
    .preferredColorScheme(.dark)
}
#endif
