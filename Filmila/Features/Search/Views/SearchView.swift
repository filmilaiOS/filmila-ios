import SwiftUI
import UIKit

/// Duration is stored in seconds. Missing/zero durations never match a time filter.
enum DiscoverDuration: Int, CaseIterable, Identifiable {
    case five = 5
    case fifteen = 15
    case thirty = 30

    var id: Int { rawValue }

    var title: String {
        String(format: String(localized: "discover_duration_format"), rawValue)
    }

    func includes(_ seconds: Int?) -> Bool {
        guard let seconds, seconds > 0 else { return false }
        return seconds <= rawValue * 60
    }
}

/// Presentation-only filtering of approved catalog data; does not alter access rules.
enum DiscoverCatalogFilter {
    static func genreKey(_ genre: String?) -> String {
        (genre ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func matches(_ film: Film, query: String, genre: String?, duration: DiscoverDuration?) -> Bool {
        guard film.status == .approved else { return false }
        if let genre, genreKey(film.genre) != genreKey(genre) { return false }
        if let duration, !duration.includes(film.duration) { return false }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else { return true }
        // Match both localized titles/descriptions and only public filmmaker names.
        let fields: [String?] = [film.title, film.titleAr, film.description, film.descriptionAr,
                                 film.genre, film.localizedGenreLabel, film.publicFilmmakerDisplayName]
        return fields.compactMap { $0 }.contains {
            $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    static func uniqueApproved(_ films: [Film]) -> [Film] {
        var seen = Set<Int>()
        return films.filter { $0.status == .approved && seen.insert($0.id).inserted }
    }
}

private struct PosterShimmerPlaceholder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = 0

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(FilmilaColors.surfaceBright)
                .frame(width: FilmListingPosterMetrics.rowWidth, height: FilmListingPosterMetrics.rowHeight)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(FilmilaColors.surfaceBright)
                    .frame(height: 12)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(FilmilaColors.surfaceBright)
                    .frame(width: 120, height: 10)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .background(FilmilaColors.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            GeometryReader { geo in
                LinearGradient(
                    colors: [
                        Color.clear,
                        FilmilaColors.searchPosterShimmerHighlight,
                        Color.clear
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geo.size.width * 0.45)
                .offset(x: phase * (geo.size.width + geo.size.width * 0.45))
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                phase = 1
            }
        }
    }
}

struct SearchView: View {
    @ObservedObject private var language = AppLanguageController.shared
    @StateObject private var vm: SearchViewModel
    @Environment(\.container) private var container
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding private var externalSearchQuery: String?

    @AppStorage("filmila.recentSearches") private var recentSearchesStorage = ""
    @State private var browseFailed = false
    @State private var catalogLoadFailed = false
    @State private var catalogLoaded = false
    @State private var selectedDuration: DiscoverDuration?
    @State private var loadingBrowse = false
    @State private var popularFilms: [Film] = []
    @State private var catalog: [Film] = []
    @FocusState private var searchFocused: Bool

    private var availableGenres: [String] {
        let genres = catalog.compactMap { $0.genre?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.sorted()
        var seen = Set<String>()
        return genres.filter { seen.insert(DiscoverCatalogFilter.genreKey($0)).inserted }
    }

    private var hasSearchControls: Bool { trimmedQuery.count >= 2 || vm.selectedGenre != nil }
    private var hasFilters: Bool { hasSearchControls || selectedDuration != nil }

    private var visibleResults: [Film] {
        // The existing debounced server search still runs. Approved catalog data also
        // supplies immediate localized title, public director, genre and duration matches.
        let combined = hasSearchControls ? vm.results + catalog : catalog
        return DiscoverCatalogFilter.uniqueApproved(combined)
            .filter {
                DiscoverCatalogFilter.matches($0, query: trimmedQuery,
                                               genre: vm.selectedGenre, duration: selectedDuration)
            }
    }

    private func applyExternalQuery(_ value: String) {
        externalSearchQuery = nil
        selectedDuration = nil
        if vm.query == value && vm.selectedGenre == nil {
            vm.onSearchControlsChanged()
        } else {
            vm.selectedGenre = nil
            vm.query = value
        }
    }

    @MainActor
    private func loadBrowse(forceRefresh: Bool = false) async {
        guard !loadingBrowse else { return }
        loadingBrowse = true
        browseFailed = false
        defer { loadingBrowse = false }
        let repo = container.filmsRepo
        if forceRefresh { await repo.invalidateCatalogCache() }
        guard !Task.isCancelled else { return }
        async let all = try? repo.fetchApprovedFilms()
        async let top = try? repo.fetchTrending()
        let (films, ranked) = await (all, top)
        guard !Task.isCancelled else { return }
        if let films {
            catalog = DiscoverCatalogFilter.uniqueApproved(films)
            catalogLoaded = true
        }
        if let ranked { popularFilms = DiscoverCatalogFilter.uniqueApproved(ranked) }
        catalogLoadFailed = films == nil
        browseFailed = films == nil || ranked == nil
    }

    private func genreArtwork(_ genre: String) -> String? {
        switch genre.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "drama", "دراما": return "genre-drama"
        case "comedy", "كوميديا": return "genre-comedy"
        case "documentary", "وثائقي": return "genre-documentary"
        case "horror", "رعب": return "genre-horror"
        case "sci-fi", "science fiction", "scifi", "خيال علمي": return "genre-scifi"
        case "thriller", "تشويق", "إثارة": return "genre-thriller"
        default: return nil
        }
    }

    init(
        container: AppContainer,
        externalSearchQuery: Binding<String?> = .constant(nil)
    ) {
        _vm = StateObject(wrappedValue: SearchViewModel(container: container))
        _externalSearchQuery = externalSearchQuery
    }

    private var recentSearches: [String] {
        recentSearchesStorage
            .split(separator: "|")
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var trimmedQuery: String {
        vm.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(language.localized("tab_search"))
                            .font(.filmilaDisplayMd)
                            .foregroundStyle(FilmilaColors.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        Text(String(localized: "discover_tagline"))
                            .font(.filmilaBody)
                            .foregroundStyle(FilmilaColors.textSecondary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .id("discover-top")

                    searchField

                    if hasFilters {
                        genreChips
                        durationChips
                        filteredContent
                    } else if searchFocused {
                        browseContent
                    } else {
                        genreGrid
                        if !catalog.isEmpty { durationGrid }
                        if !catalogLoaded && !browseFailed {
                            loadingRows
                        }
                        if browseFailed {
                            retryPanel(message: String(localized: "catalog_retry")) {
                                Task { await loadBrowse(forceRefresh: true) }
                            }
                        }
                        browseContent
                    }
                }
                .padding(.bottom, 24)
            }
            .onChange(of: selectedDuration) { _ in
                scroll.scrollTo("discover-top", anchor: .top)
            }
            .onChange(of: vm.selectedGenre) { _ in
                scroll.scrollTo("discover-top", anchor: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FilmilaColors.background.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if let value = externalSearchQuery {
                applyExternalQuery(value)
            } else if (vm.selectedGenre != nil || trimmedQuery.count >= 2), vm.results.isEmpty {
                vm.onSearchControlsChanged()
            }
            if !catalogLoaded || browseFailed { await loadBrowse() }
        }
        .refreshable {
            if hasSearchControls { vm.onSearchControlsChanged() }
            await loadBrowse(forceRefresh: true)
        }
        .onChange(of: vm.query) { _ in
            vm.onSearchControlsChanged()
        }
        .onChange(of: vm.selectedGenre) { _ in
            vm.onSearchControlsChanged()
        }
        .onChange(of: externalSearchQuery) { value in
            if let value { applyExternalQuery(value) }
        }
        .onChange(of: vm.isLoading) { loading in
            if !loading, !visibleResults.isEmpty, trimmedQuery.count >= 2 {
                rememberSearch(trimmedQuery)
            }
        }
        .onDisappear {
            searchFocused = false
            vm.cancelPendingSearch()
        }
    }

    @ViewBuilder
    private var filteredContent: some View {
        let films = visibleResults
        if !films.isEmpty {
            HStack {
                Text(String(format: String(localized: "discover_results_count"), films.count))
                    .font(.filmilaCaptionMd)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if vm.isLoading || (loadingBrowse && !catalogLoaded) {
                    ProgressView().tint(FilmilaColors.cinemaCyan)
                }
            }
            .padding(.horizontal, 20)
            resultsList(films)
            if vm.searchFailed && hasSearchControls {
                retryPanel(message: String(localized: "discover_partial_results")) {
                    vm.onSearchControlsChanged()
                }
            }
            if catalogLoadFailed {
                retryPanel(message: String(localized: "catalog_retry")) {
                    Task { await loadBrowse(forceRefresh: true) }
                }
            }
        } else if (hasSearchControls && vm.isLoading) || (!catalogLoaded && loadingBrowse) {
            loadingRows
        } else if (hasSearchControls && vm.searchFailed) || catalogLoadFailed {
            retryPanel(message: String(localized: "discover_search_failed")) {
                if hasSearchControls { vm.onSearchControlsChanged() }
                Task { await loadBrowse(forceRefresh: true) }
            }
        } else if !catalogLoaded && !hasSearchControls {
            ProgressView().tint(FilmilaColors.cinemaCyan)
                .frame(maxWidth: .infinity)
        } else {
            noResultsState
        }
    }

    private func retryPanel(message: String, retry: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Text(message)
                .font(.filmilaBody)
                .multilineTextAlignment(.center)
                .foregroundStyle(FilmilaColors.textSecondary)
            Button(action: retry) {
                Text(String(localized: "home_retry"))
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.cinemaCyan)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }

    private var searchField: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(FilmilaColors.textMuted)
                .accessibilityHidden(true)
            TextField(language.localized("search_field_placeholder_v2"), text: $vm.query)
                .focused($searchFocused)
                .preference(key: RootTabKeyboardFocusKey.self, value: searchFocused)
                .textFieldStyle(.plain)
                .foregroundStyle(FilmilaColors.textPrimary)
                .font(.filmilaBody)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { searchFocused = false }

            if !vm.query.isEmpty {
                Button {
                    vm.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(FilmilaColors.textMuted)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLanguage.prefersArabic ? "مسح البحث" : "Clear search")
            }
        }
        .padding(.horizontal, Spacing.md)
        .frame(minHeight: 50)
        .background(FilmilaColors.surface)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(FilmilaColors.cardBorder, lineWidth: 1))
        .padding(.horizontal, 20)
    }

    private var filterOptions: [(key: String, label: String)] {
        var genres = availableGenres
        if let selected = vm.selectedGenre, !genres.contains(where: {
            DiscoverCatalogFilter.genreKey($0) == DiscoverCatalogFilter.genreKey(selected)
        }) { genres.append(selected) }
        return [("", language.localized("search_filter_all"))] +
            genres.map { (key: $0, label: Film.localizedGenreName($0)) }
    }

    @ViewBuilder
    private var genreGrid: some View {
        if !availableGenres.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                sectionTitle("discover_genres_heading", icon: "square.grid.2x2")
                if typeSize.isAccessibilitySize {
                    ForEach(availableGenres, id: \.self) { genre in
                        genreCard(genre, wide: true)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                        ForEach(Array(availableGenres.prefix(availableGenres.count - availableGenres.count % 2)), id: \.self) { genre in
                            genreCard(genre, wide: false)
                        }
                    }
                    if availableGenres.count % 2 == 1, let last = availableGenres.last {
                        genreCard(last, wide: true)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func sectionTitle(_ key: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(FilmilaColors.accent)
                .accessibilityHidden(true)
            Text(language.localized(key))
                .font(.filmilaTitle)
                .foregroundStyle(FilmilaColors.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func genreCard(_ genre: String, wide: Bool) -> some View {
        Button {
            searchFocused = false
            vm.selectedGenre = genre
        } label: {
            if typeSize.isAccessibilitySize {
                HStack {
                    Text(Film.localizedGenreName(genre))
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.textPrimary)
                    Spacer(minLength: 8)
                    Text("\(catalog.filter { DiscoverCatalogFilter.genreKey($0.genre) == DiscoverCatalogFilter.genreKey(genre) }.count)")
                        .font(.filmilaCaptionMd)
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                    Image(systemName: "chevron.forward")
                        .foregroundStyle(FilmilaColors.textMuted)
                        .accessibilityHidden(true)
                }
                .padding(16)
                .frame(minHeight: 60)
                .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 12))
            } else {
                Color.clear
                .aspectRatio(wide ? 3.1 : 1.55, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        ZStack(alignment: .bottomLeading) {
                            FilmilaColors.surfaceElevated
                            if let artwork = genreArtwork(genre) {
                                Image(artwork)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .clipped()
                            } else if let film = catalog.first(where: {
                                DiscoverCatalogFilter.genreKey($0.genre) == DiscoverCatalogFilter.genreKey(genre) &&
                                $0.thumbnailUrl != nil
                            }) {
                                CachedAsyncImage(url: film.thumbnailUrl)
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .clipped()
                            }
                            LinearGradient(colors: [.black.opacity(0.06), .black.opacity(0.88)], startPoint: .top, endPoint: .bottom)
                            HStack(alignment: .bottom, spacing: 6) {
                                Text(Film.localizedGenreName(genre))
                                    .font(.filmilaBodyMedium)
                                    .foregroundStyle(FilmilaColors.textPrimary)
                                    .lineLimit(2)
                                Spacer(minLength: 4)
                                Text("\(catalog.lazy.filter { DiscoverCatalogFilter.genreKey($0.genre) == DiscoverCatalogFilter.genreKey(genre) }.count)")
                                    .font(.system(.caption, design: .monospaced).weight(.medium))
                                    .foregroundStyle(FilmilaColors.cinemaCyan)
                            }
                            .padding(12)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FilmilaColors.cardBorder))
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(Film.localizedGenreName(genre)))
        .accessibilityValue(Text(String(format: String(localized: "discover_results_count"),
                                        catalog.filter { DiscoverCatalogFilter.genreKey($0.genre) == DiscoverCatalogFilter.genreKey(genre) }.count)))
    }

    private var genreChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(filterOptions, id: \.key) { item in
                    let isSelected = DiscoverCatalogFilter.genreKey(vm.selectedGenre) == DiscoverCatalogFilter.genreKey(item.key)
                    Button {
                        if isSelected, !item.key.isEmpty {
                            vm.selectedGenre = nil
                        } else if item.key.isEmpty {
                            vm.selectedGenre = nil
                        } else {
                            vm.selectedGenre = item.key
                        }
                    } label: {
                        Text(item.label)
                            .font(.filmilaCaptionMd)
                            .foregroundStyle(isSelected ? FilmilaColors.primaryActionForeground : FilmilaColors.textSecondary)
                            .padding(.horizontal, Spacing.md)
                            .frame(minHeight: 44)
                            .background(isSelected ? FilmilaColors.primaryActionFill : FilmilaColors.surfaceElevated)
                            .clipShape(Capsule())
                            .overlay(Capsule().strokeBorder(FilmilaColors.cardBorder))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var durationGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("discover_duration_heading", icon: "clock")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                     count: typeSize.isAccessibilitySize ? 1 : 3), spacing: 10) {
                ForEach(DiscoverDuration.allCases) { duration in
                    Button {
                        searchFocused = false
                        selectedDuration = duration
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: "clock")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(FilmilaColors.cinemaCyan)
                                .accessibilityHidden(true)
                            Text(duration.title)
                                .font(.filmilaBodyMedium)
                                .foregroundStyle(FilmilaColors.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(String(format: String(localized: "discover_results_count"),
                                        catalog.filter { duration.includes($0.duration) }.count))
                                .font(.filmilaCaption)
                                .foregroundStyle(FilmilaColors.textSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 94, alignment: .leading)
                        .padding(10)
                        .background(FilmilaColors.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FilmilaColors.cardBorder))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private var durationChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                durationChip(nil, title: String(localized: "discover_all_durations"))
                ForEach(DiscoverDuration.allCases) { duration in
                    durationChip(duration, title: duration.title)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func durationChip(_ duration: DiscoverDuration?, title: String) -> some View {
        let active = selectedDuration == duration
        return Button {
            selectedDuration = duration
            searchFocused = false
        } label: {
            Text(title)
                .font(.filmilaCaptionMd)
                .foregroundStyle(active ? FilmilaColors.primaryActionForeground : FilmilaColors.textSecondary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(active ? FilmilaColors.primaryActionFill : FilmilaColors.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(FilmilaColors.cardBorder))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder
    private var browseContent: some View {
        if searchFocused, !recentSearches.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                FilmilaSectionHeader(
                    title: String(localized: "search_recent_searches"),
                    trailingTitle: String(localized: "search_clear_all"),
                    trailingAction: clearRecentSearches
                )

                FlowLayout(spacing: Spacing.sm, layoutDirection: layoutDirection) {
                    ForEach(recentSearches, id: \.self) { term in
                        recentSearchChip(term)
                    }
                }
                .padding(.horizontal, 20)
            }
        }

        let recommendations = popularFilms.isEmpty ? catalog.sorted { $0.createdAt > $1.createdAt } : popularFilms
        if !searchFocused, !recommendations.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("discover_recommendations_heading", icon: "film")
                    .padding(.horizontal, 20)

                LazyVStack(spacing: 8) {
                    ForEach(recommendations.prefix(6)) { film in
                        NavigationLink {
                            FilmDetailView(filmId: film.id, container: container)
                        } label: {
                            SearchResultRowCard(film: film, discoverStyle: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
        } else if (searchFocused && recentSearches.isEmpty) || (!searchFocused && catalogLoaded && recommendations.isEmpty && !browseFailed) {
            Text(String(localized: "search_empty_browse_hint"))
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.xl)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
    }

    private func recentSearchChip(_ term: String) -> some View {
        HStack(spacing: 6) {
            Button {
                vm.query = term
                vm.onSearchControlsChanged()
            } label: {
                Text(term)
                    .font(.filmilaCaptionMd)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: 180, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                removeRecentSearch(term)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(FilmilaColors.textMuted)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(String(format: String(localized: "discover_remove_recent"), term)))
        }
        .padding(.leading, 12)
        .background(FilmilaColors.surfaceElevated)
        .clipShape(Capsule())
    }

    private var loadingRows: some View {
        VStack(spacing: Spacing.sm) {
            ForEach(0 ..< 4, id: \.self) { _ in
                PosterShimmerPlaceholder()
            }
        }
        .padding(.horizontal, 20)
    }

    private func resultsList(_ films: [Film]) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(films) { film in
                NavigationLink {
                    FilmDetailView(filmId: film.id, container: container)
                } label: {
                    SearchResultRowCard(film: film, discoverStyle: true)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
    }

    private var noResultsState: some View {
        VStack(spacing: 12) {
            Image(systemName: "film")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(FilmilaColors.textMuted)
                .accessibilityHidden(true)
            Text(String(localized: "search_empty"))
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                selectedDuration = nil
                vm.selectedGenre = nil
                vm.query = ""
                searchFocused = false
            } label: {
                Text(String(localized: "discover_clear_filters"))
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.cinemaCyan)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
        .padding(.horizontal, 20)
    }

    private func rememberSearch(_ term: String) {
        var items = recentSearches.filter { $0.caseInsensitiveCompare(term) != .orderedSame }
        items.insert(term, at: 0)
        recentSearchesStorage = items.prefix(8).joined(separator: "|")
    }

    private func removeRecentSearch(_ term: String) {
        let items = recentSearches.filter { $0 != term }
        recentSearchesStorage = items.joined(separator: "|")
    }

    private func clearRecentSearches() {
        recentSearchesStorage = ""
    }
}

/// Simple wrapping layout for recent-search chips. Honors RTL packing.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var layoutDirection: LayoutDirection = .leftToRight

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        let isRTL = layoutDirection == .rightToLeft
        var x = isRTL ? bounds.maxX : bounds.minX

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if isRTL {
                if x - size.width < bounds.minX, x < bounds.maxX {
                    x = bounds.maxX
                    y += rowHeight + spacing
                    rowHeight = 0
                }
                x -= size.width
                subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x -= spacing
            } else {
                if x + size.width > bounds.maxX, x > bounds.minX {
                    x = bounds.minX
                    y += rowHeight + spacing
                    rowHeight = 0
                }
                subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            rowHeight = max(rowHeight, size.height)
        }
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        SearchView(container: PreviewContainer(), externalSearchQuery: .constant(nil))
    }
    .environment(\.container, PreviewContainer())
    .preferredColorScheme(.dark)
}
#endif
