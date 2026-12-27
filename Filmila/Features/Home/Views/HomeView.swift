import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var auth: AuthService
    @ObservedObject private var language = AppLanguageController.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isDraggingHero = false
    @State private var selectedGenre: String?
    @State private var featuredIndex = 0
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                browseTabContent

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
            .padding(.bottom, Spacing.xxl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FilmilaColors.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: auth.session?.user.id) {
            await vm.loadAll(viewer: auth.session?.user.id)
        }
        .refreshable {
            await vm.loadAll(viewer: auth.session?.user.id, forceRefresh: true)
        }
        .task(id: "\(scenePhase == .active)-\(selectedBrowseTab == .films)-\(vm.featured.count)-\(featuredIndex)-\(isDraggingHero)-\(reduceMotion)-\(isDrawerOpen)") {
            guard scenePhase == .active, selectedBrowseTab == .films,
                  vm.featured.count > 1, !isDraggingHero, !reduceMotion, !isDrawerOpen else { return }
            do { try await Task.sleep(for: .seconds(8)) }
            catch { return }
            guard !Task.isCancelled, vm.featured.count > 1, !isDraggingHero, !isDrawerOpen else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                featuredIndex = (featuredIndex + 1) % vm.featured.count
            }
        }
        .onChange(of: vm.featured.map(\.id)) { _ in
            featuredIndex = 0
        }
    }

    @ViewBuilder
    private var browseTabContent: some View {
        switch selectedBrowseTab {
        case .films:
            filmsHomeContent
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
            genresBrowseContent
        case .moods:
            ComingSoonView(title: language.localized("shell_browse_moods"))
        }
    }

    @ViewBuilder
    private var filmsHomeContent: some View {
        if vm.isLoading, vm.featured.isEmpty {
            LoadingShimmer(width: nil, height: UIScreen.main.bounds.height * 0.48, cornerRadius: 0)
                .frame(height: UIScreen.main.bounds.height * 0.48)
        } else if !vm.featured.isEmpty {
            VStack(spacing: Spacing.sm) {
                TabView(selection: $featuredIndex) {
                    ForEach(Array(vm.featured.enumerated()), id: \.element.id) { index, film in
                        FeaturedHeroSection(
                            film: film,
                            averageRating: vm.averageRatingByFilmId[film.id],
                            onWatchlistAuthRequired: onWatchlistAuthRequired
                        )
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .simultaneousGesture(DragGesture(minimumDistance: 10).updating($isDraggingHero) { _, state, _ in
                    state = true
                })
                .frame(height: typeSize.isAccessibilitySize ? 580 : min(UIScreen.main.bounds.height * 0.52, UIScreen.main.bounds.height < 720 ? 340 : 480))

                if vm.featured.count > 1 {
                    HStack(spacing: 7) {
                        ForEach(vm.featured.indices, id: \.self) { index in
                            Capsule()
                                .fill(index == featuredIndex ? FilmilaColors.accent : FilmilaColors.pageDotInactive)
                                .frame(width: index == featuredIndex ? 18 : 5, height: 3)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(String(format: language.localized("film_position"), featuredIndex + 1, vm.featured.count)))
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
            averageRatingByFilmId: vm.averageRatingByFilmId
        )

        FilmRowSection(
            title: language.localized("home_trending"),
            films: vm.popular,
            averageRatingByFilmId: vm.averageRatingByFilmId
        )
    }

    @ViewBuilder
    private var genresBrowseContent: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            FilmilaSectionHeader(title: language.localized("shell_browse_genres"))

            let genres = Array(
                Set(vm.recentlyAdded.compactMap { $0.genre?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
            ).sorted()

            if genres.isEmpty, !vm.isLoading {
                Text(language.localized("genres_empty"))
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .padding(.horizontal, Spacing.lg)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.sm) {
                        ForEach(genres, id: \.self) { genre in
                            let selected = selectedGenre == genre
                            Button {
                                selectedGenre = selected ? nil : genre
                            } label: {
                                Text(Film.localizedGenreName(genre))
                                    .font(.filmilaBodyMedium)
                                    .foregroundStyle(selected ? FilmilaColors.background : FilmilaColors.textPrimary)
                                    .padding(.horizontal, Spacing.md)
                                    .frame(minHeight: 44)
                                    .background(selected ? FilmilaColors.textPrimary : FilmilaColors.surfaceElevated)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                }
            }

            RecentReleasesRow(
                films: vm.recentlyAdded.filter { film in
                    guard let selectedGenre, genres.contains(selectedGenre) else { return true }
                    return film.genre?.trimmingCharacters(in: .whitespacesAndNewlines) == selectedGenre
                },
                averageRatingByFilmId: vm.averageRatingByFilmId
            )
        }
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
