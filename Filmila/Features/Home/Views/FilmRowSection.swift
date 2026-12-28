import SwiftUI

struct FilmRowSection: View {
    let title: String
    let films: [Film]
    var averageRatingByFilmId: [Int: Double] = [:]
    var accentHeader: Bool = false
    var systemImage: String?
    var posterWidth: CGFloat = 130
    var homePresentation: Bool = false
    @Environment(\.container) private var container

    var body: some View {
        if !films.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                if homePresentation {
                    HomeSectionHeader(title: title, systemImage: systemImage)
                } else {
                    FilmilaSectionHeader(title: title, systemImage: systemImage, accentTitle: accentHeader)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: homePresentation ? 12 : Spacing.md) {
                        ForEach(films) { film in
                            NavigationLink {
                                FilmDetailView(filmId: film.id, container: container)
                            } label: {
                                FilmPosterCard(
                                    film: film,
                                    width: posterWidth,
                                    averageRating: averageRatingByFilmId[film.id],
                                    homePresentation: homePresentation
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, homePresentation ? 20 : Spacing.lg)
                }
            }
            .padding(.top, Spacing.xl)
        }
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        FilmRowSection(
            title: "Trending",
            films: [
                Film(id: 1, title: "A", price: 0, status: .approved, genre: "Drama", duration: 3000, viewCount: 0, createdAt: Date()),
                Film(id: 2, title: "B", price: 12, status: .approved, genre: "Thriller", duration: 4200, viewCount: 0, createdAt: Date())
            ],
            averageRatingByFilmId: [1: 4.1, 2: 3.8],
            accentHeader: true,
            systemImage: "sparkles"
        )
    }
    .environment(\.container, PreviewContainer())
    .background(FilmilaColors.background)
    .preferredColorScheme(.dark)
}
#endif
