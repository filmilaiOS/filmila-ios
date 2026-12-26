import SwiftUI
import Combine

struct FeaturedHeroSection: View {
    let film: Film
    var averageRating: Double?
    var onWatchlistAuthRequired: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @Environment(\.container) private var container
    @EnvironmentObject private var auth: AuthService

    @State private var isInWatchlist = false
    @State private var saveFailed = false
    @State private var isTogglingWatchlist = false
    @State private var watchlistRevision = 0

    private var isCompactHero: Bool {
        UIScreen.main.bounds.height < 720
    }

    private var heroHeight: CGFloat {
        if typeSize.isAccessibilitySize { return 580 }
        let screenHeight = UIScreen.main.bounds.height
        let proposed = screenHeight * 0.52
        if isCompactHero {
            return min(proposed, 340)
        }
        return min(proposed, 480)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                CachedAsyncImage(url: film.thumbnailUrl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: Color.black.opacity(0.35), location: 0.40),
                        .init(color: FilmilaColors.background, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(FilmilaColors.accent)
                            .frame(width: 7, height: 7)
                            .shadow(color: FilmilaColors.accent.opacity(0.7), radius: 4)
                        Text(verbatim: locale.identifier.hasPrefix("ar") ? "اختيارات فلميلا" : "Filmila Picks")
                            .font(.filmilaCaptionMd)
                    }
                    .foregroundStyle(FilmilaColors.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(FilmilaColors.background.opacity(0.78), in: Capsule())
                    .overlay(Capsule().strokeBorder(FilmilaColors.accent.opacity(0.55)))

                    Text(film.displayTitle)
                        .font(.filmilaFilmTitle(film.displayTitle))
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.9)
                        .multilineTextAlignment(.leading)

                    metadataRow

                    if !typeSize.isAccessibilitySize, let description = film.displayDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !description.isEmpty {
                        Text(description)
                            .font(.filmilaBody)
                            .foregroundStyle(FilmilaColors.textSecondary)
                            .lineLimit(isCompactHero ? 1 : 2)
                            .multilineTextAlignment(.leading)
                            .padding(.top, 2)
                    }

                    heroCallToActions
                        .padding(.top, isCompactHero ? 4 : Spacing.sm)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, isCompactHero ? Spacing.md : Spacing.lg)
            }
            .frame(height: heroHeight)
            .frame(maxWidth: .infinity)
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.sm) {
                watchNowButton
                watchlistIconButton
            }
            HStack(spacing: Spacing.sm) {
                watchNowButton
                watchlistTitleButton
            }
            VStack(spacing: Spacing.sm) {
                watchNowButton
                watchlistTitleButton
            }
        }
    }

    private var watchNowButton: some View {
        NavigationLink {
            FilmDetailView(filmId: film.id, container: container)
        } label: {
            Label(locale.identifier.hasPrefix("ar") ? "تفاصيل الفيلم" : "Film details", systemImage: "play.fill")
                .font(.filmilaBodyMedium)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(FilmilaColors.primaryActionForeground)
                .background(FilmilaColors.primaryActionFill, in: Capsule())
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
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(FilmilaAccentOutlineButtonStyle())
        .disabled(isTogglingWatchlist)
        .accessibilityLabel(Text(watchlistButtonTitle))
    }

    private var watchlistIconButton: some View {
        Button {
            Task { await toggleWatchlist() }
        } label: {
            Image(systemName: isInWatchlist ? "checkmark" : "plus")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 48, height: 48)
                .foregroundStyle(FilmilaColors.textPrimary)
                .background(FilmilaColors.surfaceBright, in: Circle())
                .overlay(Circle().strokeBorder(FilmilaColors.cardBorder))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isTogglingWatchlist)
        .accessibilityLabel(Text(watchlistButtonTitle))
    }

    private var metadataRow: some View {
        ViewThatFits(in: .horizontal) {
            metadataContent(includeGenre: true)
            metadataContent(includeGenre: false)
        }
    }

    private func metadataContent(includeGenre: Bool) -> some View {
        HStack(spacing: Spacing.sm) {
            if let averageRating, averageRating > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                    Text(Film.formattedAverageRating(averageRating))
                        .font(.filmilaCaptionMd)
                        .foregroundStyle(FilmilaColors.textPrimary)
                }
            }

            if let duration = film.formattedDurationForListing {
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .font(.system(size: 11, weight: .medium))
                    Text(duration)
                        .font(.filmilaCaptionMd)
                }
                .foregroundStyle(FilmilaColors.textSecondary)
            }

            if includeGenre, let genre = film.localizedGenreLabel {
                Text(genre)
                    .font(.filmilaCapsBadge)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(FilmilaColors.surfaceElevated.opacity(0.85))
                    .clipShape(Capsule())
                    .lineLimit(1)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var watchlistButtonTitle: String {
        if isInWatchlist {
            return String(localized: "home_my_list_added")
        }
        return String(localized: "home_my_list_add")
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
    }
    .environment(\.container, PreviewContainer())
    .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
    .background(FilmilaColors.background)
    .preferredColorScheme(.dark)
}
#endif
