import SwiftUI
import Combine

struct FeaturedHeroSection: View {
    let film: Film
    var averageRating: Double?
    var onWatchlistAuthRequired: () -> Void
    var ambientTone: Color = FilmilaColors.background
    var onArtworkTone: ((Color) -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var language = AppLanguageController.shared
    @Environment(\.container) private var container
    @EnvironmentObject private var auth: AuthService

    @State private var isInWatchlist = false
    @State private var saveFailed = false
    @State private var isTogglingWatchlist = false
    @State private var watchlistRevision = 0

    private var heroTitleFont: Font {
        // Use native Arabic glyphs, and an editorial serif for Latin titles.
        let usesArabicScript = film.displayTitle.unicodeScalars.contains {
            (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) ||
            (0x08A0...0x08FF).contains($0.value)
        }
        return .system(.title, design: usesArabicScript ? .default : .serif).weight(.bold)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                ambientTone
                VStack(spacing: 0) {
                    ZStack {
                        CachedAsyncImage(url: film.thumbnailUrl, cinematicArtwork: true, onArtworkTone: onArtworkTone)
                            .frame(width: geometry.size.width, height: geometry.size.height * 0.88)
                            .clipped()
                            .accessibilityHidden(true)

                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.06), location: 0),
                                .init(color: .black.opacity(0.12), location: 0.28),
                                .init(color: .black.opacity(0.68), location: 0.67),
                                .init(color: ambientTone, location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .allowsHitTesting(false)
                    }
                    .frame(height: geometry.size.height * 0.88)
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 8) {
                    featureStatusRow

                    Text(film.displayTitle)
                        .font(heroTitleFont)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                        .multilineTextAlignment(.leading)
                        .layoutPriority(1)
                        .accessibilityAddTraits(.isHeader)

                    metadataRow

                    if let description = film.displayDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !description.isEmpty {
                        Text(description)
                            .font(.filmilaBody)
                            .foregroundStyle(FilmilaColors.textSecondary)
                            .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                            .multilineTextAlignment(.leading)
                            .padding(.top, 2)
                    }

                    heroCallToActions
                        .padding(.top, 8)
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .alert(String(localized: "auth_error_request_failed"), isPresented: $saveFailed) {
            Button(String(localized: "profile_ok")) {}
        }
        .task(id: auth.session?.user.id) {
            await refreshWatchlistState()
        }
        .onReceive(NotificationCenter.default.publisher(for: FilmWatchlistChange.notification)) { notification in
            guard let change = notification.object as? FilmWatchlistChange,
                  change.viewerID == auth.session?.user.id, change.filmID == film.id else { return }
            watchlistRevision += 1
            isInWatchlist = change.isSaved
        }
    }

    @ViewBuilder
    private var heroCallToActions: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: Spacing.sm) {
                watchNowButton
                watchlistTitleButton
            }
        } else {
            HStack(spacing: 10) {
                watchNowButton
                watchlistIconButton
            }
        }
    }

    private var watchNowButton: some View {
        NavigationLink {
            FilmDetailView(filmId: film.id, container: container)
        } label: {
            Label(language.localized("home_film_details"), systemImage: "arrow.forward")
                .font(.filmilaBodyMedium)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(FilmilaColors.heroWatchButtonForeground)
                .background(FilmilaCinematic.actionGradient, in: Capsule())
                .overlay(Capsule().strokeBorder(FilmilaCinematic.glassBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var watchlistTitleButton: some View {
        Button {
            Task { await toggleWatchlist() }
        } label: {
            Label(
                watchlistButtonTitle,
                systemImage: isInWatchlist ? "checkmark" : "plus"
            )
            .font(.filmilaBodyMedium)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(FilmilaAccentOutlineButtonStyle())
        .disabled(isTogglingWatchlist)
        .accessibilityLabel(Text(watchlistButtonTitle))
    }

    private var watchlistIconButton: some View {
        Button {
            Task { await toggleWatchlist() }
        } label: {
            ZStack {
                Circle()
                    .fill(FilmilaCinematic.glassFill)
                if isTogglingWatchlist {
                    ProgressView().tint(FilmilaColors.textPrimary)
                } else {
                    Image(systemName: isInWatchlist ? "checkmark" : "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isInWatchlist ? FilmilaColors.cinemaCyan : FilmilaColors.textPrimary)
                }
            }
            .frame(width: 48, height: 48)
            .overlay(Circle().strokeBorder(FilmilaColors.cardBorder))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isTogglingWatchlist)
        .accessibilityLabel(Text(watchlistButtonTitle))
    }

    private var featureStatusRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(FilmilaColors.accent)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(language.localized("home_hero_label_prefix"))
                    .font(.filmilaLabel)
            }
            .foregroundStyle(FilmilaColors.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(FilmilaColors.accent.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(FilmilaColors.accent.opacity(0.38)))

            if let averageRating, Film.hasDisplayableAverageRating(averageRating) {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                        .accessibilityHidden(true)
                    Text(Film.formattedAverageRating(averageRating))
                        .font(.filmilaCaptionMd.monospacedDigit())
                        .foregroundStyle(FilmilaColors.textPrimary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(String(localized: "detail_rating_accessibility")))
                .accessibilityValue(Text(Film.formattedAverageRating(averageRating)))
            }
        }
    }

    @ViewBuilder
    private var metadataRow: some View {
        let genre = film.localizedGenreLabel
        let details = [film.formattedDurationForListing, film.publicFilmmakerDisplayName]
            .compactMap { $0 }.joined(separator: " · ")
        if let genre, !details.isEmpty {
            (Text(genre).foregroundColor(FilmilaColors.cinemaCyan) +
             Text(" · " + details).foregroundColor(FilmilaColors.textSecondary))
                .font(.filmilaCaptionMd)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
        } else if let genre {
            Text(genre)
                .font(.filmilaCaptionMd)
                .foregroundStyle(FilmilaColors.cinemaCyan)
        } else if !details.isEmpty {
            Text(details)
                .font(.filmilaCaptionMd)
                .foregroundStyle(FilmilaColors.textSecondary)
                .lineLimit(3)
        }
    }

    private var watchlistButtonTitle: String {
        if isInWatchlist {
            return language.localized("home_my_list_added")
        }
        return language.localized("home_my_list_add")
    }

    private func refreshWatchlistState() async {
        watchlistRevision += 1
        let revision = watchlistRevision
        guard let viewer = auth.session?.user.id else {
            isInWatchlist = false
            return
        }
        guard let saved = try? await container.filmsRepo.isFilmInWatchlist(filmId: film.id),
              !Task.isCancelled, viewer == auth.session?.user.id, revision == watchlistRevision else { return }
        isInWatchlist = saved
    }

    private func toggleWatchlist() async {
        guard let viewer = auth.session?.user.id else {
            onWatchlistAuthRequired()
            return
        }
        guard !isTogglingWatchlist else { return }
        isTogglingWatchlist = true
        defer { isTogglingWatchlist = false }
        let desired = !isInWatchlist
        watchlistRevision += 1
        do {
            try await container.filmsRepo.toggleWatchlist(filmId: film.id, add: desired)
            guard viewer == auth.session?.user.id else { return }
            isInWatchlist = desired
        } catch {
            if viewer == auth.session?.user.id { saveFailed = true }
        }
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        FeaturedHeroSection(
            film: Film(
                id: 1,
                title: "Nour of Riyadh",
                description: "On a glittering evening in Boulevard Riyadh, a young calligrapher stumbles...",
                thumbnailUrl: "https://picsum.photos/800/1200",
                price: 18,
                status: .approved,
                genre: "Drama",
                duration: 1080,
                viewCount: 120,
                createdAt: Date()
            ),
            averageRating: 4.9,
            onWatchlistAuthRequired: {}
        )
        .frame(height: 440)
    }
    .environment(\.container, PreviewContainer())
    .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
    .background(FilmilaColors.background)
    .preferredColorScheme(.dark)
}
#endif
