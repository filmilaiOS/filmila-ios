import SwiftUI

/// Read-only catalog filtering. Unclassified films stay visible in the All filter.
enum HomeGenreCatalog {
    static func key(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !value.isEmpty else { return nil }
        return value
    }

    static func keys(in films: [Film]) -> [String] {
        Array(Set(films.compactMap { key($0.genre) })).sorted()
    }

    static func filtered(_ films: [Film], genre: String?) -> [Film] {
        guard let genre = key(genre) else { return films }
        return films.filter { key($0.genre) == genre }
    }
}

struct HomeView: View {
    @EnvironmentObject private var auth: AuthService
    @Environment(\.container) private var container
    @ObservedObject private var language = AppLanguageController.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.mainTabSelection) private var mainTabSelection
    @ScaledMetric(relativeTo: .body) private var heroContentAllowance: CGFloat = 200
    @GestureState private var isDraggingHero = false
    @State private var selectedGenre: String?
    @State private var featuredIndex = 0
    @State private var artworkTones: [String: Color] = [:]
    @StateObject private var vm: HomeViewModel
    @Binding private var selectedBrowseTab: HomeBrowseTab
    let isDrawerOpen: Bool
    var onWatchlistAuthRequired: () -> Void

    init(
        container: AppContainer,
        selectedBrowseTab: Binding<HomeBrowseTab> = .constant(.films),
        isDrawerOpen: Bool = false,
        onWatchlistAuthRequired: @escaping () -> Void = {}
    ) {
        _vm = StateObject(wrappedValue: HomeViewModel(container: container))
        _selectedBrowseTab = selectedBrowseTab
        self.isDrawerOpen = isDrawerOpen
        self.onWatchlistAuthRequired = onWatchlistAuthRequired
    }

    private func computedHeroHeight(for width: CGFloat) -> CGFloat {
        let imageAndContent = min(510, max(380, width * 1.10))
        return imageAndContent + max(0, heroContentAllowance - 200) + (typeSize.isAccessibilitySize ? 150 : 0)
    }

    private var isHomeSelected: Bool {
        mainTabSelection?.wrappedValue == nil || mainTabSelection?.wrappedValue == 0
    }

    private var selectedArtworkTone: Color {
        guard selectedBrowseTab == .films, vm.featured.indices.contains(featuredIndex),
              let url = vm.featured[featuredIndex].thumbnailUrl else { return FilmilaColors.background }
        return artworkTones[url] ?? FilmilaColors.background
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    browseTabContent(availableWidth: geometry.size.width)

                    if let error = vm.error {
                        VStack(spacing: Spacing.sm) {
                            Text(error)
                                .font(.filmilaBody)
                                .foregroundStyle(FilmilaColors.destructive)
                                .multilineTextAlignment(.center)
                            Button(language.localized("home_retry")) {
                                Task { await vm.loadAll(viewer: auth.session?.user.id, forceRefresh: true) }
                            }
                            .font(.filmilaBodyMedium)
                            .foregroundStyle(FilmilaColors.accent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(Spacing.lg)
                    }
                }
                .padding(.bottom, Spacing.lg)
                .background(alignment: .top) {
                    LinearGradient(colors: [selectedArtworkTone, selectedArtworkTone,
                                            FilmilaColors.background],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: computedHeroHeight(for: geometry.size.width) + 260)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .id(selectedBrowseTab)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FilmilaColors.background.ignoresSafeArea())
        .preference(key: CinematicTonePreference.self, value: selectedArtworkTone)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: auth.session?.user.id) {
            await vm.loadAll(viewer: auth.session?.user.id)
        }
        .refreshable {
            await vm.loadAll(viewer: auth.session?.user.id, forceRefresh: true)
        }
        .task(id: "\(scenePhase == .active)-\(selectedBrowseTab == .films)-\(vm.featured.count)-\(featuredIndex)-\(isDraggingHero)-\(reduceMotion)-\(isDrawerOpen)-\(voiceOverEnabled)-\(isHomeSelected)") {
            guard scenePhase == .active, selectedBrowseTab == .films,
                  vm.featured.count > 1, !isDraggingHero, !reduceMotion, !isDrawerOpen,
                  !voiceOverEnabled, isHomeSelected else { return }
            do { try await Task.sleep(for: .seconds(12)) }
            catch { return }
            guard !Task.isCancelled, vm.featured.count > 1, !isDraggingHero, !isDrawerOpen,
                  !voiceOverEnabled, isHomeSelected else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                featuredIndex = (featuredIndex + 1) % vm.featured.count
            }
        }
        .onChange(of: selectedBrowseTab) { tab in
            if tab != .genres { selectedGenre = nil }
        }
        .onChange(of: vm.featured.map(\.id)) { _ in
            featuredIndex = 0
            let urls = Set(vm.featured.compactMap(\.thumbnailUrl))
            artworkTones = artworkTones.filter { urls.contains($0.key) }
        }
    }

    @ViewBuilder
    private func browseTabContent(availableWidth: CGFloat) -> some View {
        switch selectedBrowseTab {
        case .films:
            filmsHomeContent(availableWidth: availableWidth)
        case .collections:
            ComingSoonView(title: language.localized("shell_browse_collections"))
        case .genres:
            Button {
                selectedGenre = nil
                selectedBrowseTab = .films
            } label: {
                Label(language.localized("tab_home"), systemImage: "chevron.backward")
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, Spacing.lg)
            genresBrowseContent(availableWidth: availableWidth)
        case .moods:
            ComingSoonView(title: language.localized("shell_browse_moods"))
        }
    }

    @ViewBuilder
    private func filmsHomeContent(availableWidth: CGFloat) -> some View {
        let heroHeight = computedHeroHeight(for: availableWidth)
        let posterWidth = typeSize.isAccessibilitySize ? min(240, max(1, availableWidth - 40)) : min(180, max(116, (availableWidth - 66) / 2.25))
        if vm.isLoading, vm.featured.isEmpty {
            ZStack {
                LoadingShimmer(width: nil, height: heroHeight, cornerRadius: 0)
                    .accessibilityHidden(true)
                VStack(spacing: Spacing.sm) {
                    ProgressView().tint(FilmilaColors.cinemaCyan)
                    Text(language.localized("catalog_loading"))
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)
                }
            }
            .frame(height: heroHeight)
        } else if !vm.featured.isEmpty {
            VStack(spacing: Spacing.sm) {
                TabView(selection: $featuredIndex) {
                    ForEach(Array(vm.featured.enumerated()), id: \.element.id) { index, film in
                        FeaturedHeroSection(
                            film: film,
                            averageRating: vm.averageRatingByFilmId[film.id],
                            onWatchlistAuthRequired: onWatchlistAuthRequired,
                            ambientTone: film.thumbnailUrl.flatMap { artworkTones[$0] } ?? FilmilaColors.background,
                            onArtworkTone: { tone in
                                if let url = film.thumbnailUrl { artworkTones[url] = tone }
                            }
                        )
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .simultaneousGesture(DragGesture(minimumDistance: 10).updating($isDraggingHero) { _, state, _ in
                    state = true
                })
                .frame(height: heroHeight)
                .clipped()

                if vm.featured.count > 1 {
                    HStack(spacing: 7) {
                        ForEach(vm.featured.indices, id: \.self) { index in
                            Capsule()
                                .fill(index == featuredIndex ? FilmilaColors.accent : FilmilaColors.pageDotInactive)
                                .frame(width: index == featuredIndex ? 22 : 5, height: 4)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(String(format: language.localized("film_position"), featuredIndex + 1, vm.featured.count)))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: featuredIndex = min(featuredIndex + 1, vm.featured.count - 1)
                        case .decrement: featuredIndex = max(featuredIndex - 1, 0)
                        @unknown default: break
                        }
                    }
                }
            }
        }

        if auth.session != nil, !vm.continueWatchingItems.isEmpty {
            ContinueWatchingRow(
                items: vm.continueWatchingItems,
                averageRatingByFilmId: vm.averageRatingByFilmId
            )
        }

        if !vm.isLoading && vm.error == nil && vm.featured.isEmpty && vm.recentlyAdded.isEmpty && vm.trending.isEmpty {
            Text(language.localized("catalog_empty")).padding(Spacing.lg)
            Button(language.localized("home_retry")) { Task { await vm.loadAll(viewer: auth.session?.user.id) } }
                .frame(minHeight: 44).padding(.horizontal, Spacing.lg)
        }

        RecentReleasesRow(
            films: vm.releases,
            averageRatingByFilmId: vm.averageRatingByFilmId,
            posterWidth: posterWidth,
            onShowAll: {
                // Reuse the existing all-films catalog and its navigation/access rules.
                selectedGenre = nil
                selectedBrowseTab = .genres
            }
        )

        FilmRowSection(
            title: language.localized("home_trending"),
            films: vm.popular,
            averageRatingByFilmId: vm.averageRatingByFilmId,
            systemImage: "chart.line.uptrend.xyaxis",
            posterWidth: posterWidth,
            homePresentation: true
        )
    }

    @ViewBuilder
    private func genresBrowseContent(availableWidth: CGFloat) -> some View {
        let genres = HomeGenreCatalog.keys(in: vm.recentlyAdded)
            .sorted { Film.localizedGenreName($0).localizedStandardCompare(Film.localizedGenreName($1)) == .orderedAscending }
        let activeGenre = selectedGenre.flatMap { genres.contains($0) ? $0 : nil }
        let films = HomeGenreCatalog.filtered(vm.recentlyAdded, genre: activeGenre)
        let metrics = LibraryGridMetrics(availableWidth: availableWidth, accessibility: typeSize.isAccessibilitySize)
        VStack(alignment: .leading, spacing: Spacing.md) {
            FilmilaSectionHeader(title: language.localized("shell_browse_genres"))

            if vm.isLoading && vm.recentlyAdded.isEmpty {
                ProgressView(language.localized("catalog_loading"))
                    .tint(FilmilaColors.cinemaCyan)
                    .frame(maxWidth: .infinity)
                    .padding(Spacing.xxl)
            } else if vm.recentlyAdded.isEmpty {
                if vm.error == nil {
                    Text(language.localized("genres_empty"))
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .padding(.horizontal, Spacing.lg)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.sm) {
                        genreChip(language.localized("search_filter_all"), selected: activeGenre == nil) {
                            selectedGenre = nil
                        }
                        ForEach(genres, id: \.self) { genre in
                            genreChip(Film.localizedGenreName(genre), selected: activeGenre == genre) {
                                selectedGenre = genre
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                }

                FilmilaSectionHeader(title: activeGenre.map { Film.localizedGenreName($0) } ?? language.localized("genres_all_films"))
                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(metrics.posterWidth), spacing: Spacing.md), count: metrics.columns),
                    alignment: .leading,
                    spacing: Spacing.lg
                ) {
                    ForEach(films) { film in
                        NavigationLink {
                            FilmDetailView(filmId: film.id, container: container)
                        } label: {
                            FilmPosterCard(film: film, width: metrics.posterWidth,
                                           averageRating: vm.averageRatingByFilmId[film.id])
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Spacing.lg)
            }
        }
        .frame(maxWidth: 650, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, Spacing.sm)
    }

    private func genreChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.filmilaBodyMedium)
                .foregroundStyle(selected ? FilmilaColors.primaryActionForeground : FilmilaColors.textSecondary)
                .padding(.horizontal, Spacing.md)
                .frame(minHeight: 44)
                .background(selected ? FilmilaColors.primaryActionFill : FilmilaColors.surfaceElevated, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.clear : FilmilaColors.cardBorder))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

}

#if DEBUG
#Preview {
    NavigationStack {
        HomeView(container: PreviewContainer(), selectedBrowseTab: .constant(.films))
    }
    .environment(\.container, PreviewContainer())
    .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
    .preferredColorScheme(.dark)
}
#endif
