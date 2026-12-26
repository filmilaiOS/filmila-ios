import SwiftUI
import UIKit

private enum SearchGenres {
    static var options: [(key: String, label: String)] {
        [
            ("", String(localized: "search_filter_all")),
            ("Drama", String(localized: "genre_drama")),
            ("Comedy", String(localized: "genre_comedy")),
            ("Documentary", String(localized: "genre_documentary")),
            ("Animation", String(localized: "genre_animation")),
            ("Horror", String(localized: "genre_horror")),
            ("Romance", String(localized: "genre_romance")),
            ("Thriller", String(localized: "genre_thriller"))
        ]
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
    @Binding private var externalSearchQuery: String?

    @AppStorage("filmila.recentSearches") private var recentSearchesStorage = ""
    @State private var browseFailed = false
    @State private var loadingBrowse = false
    @State private var popularFilms: [Film] = []
    @State private var catalog: [Film] = []
    @FocusState private var searchFocused: Bool

    private var availableGenres: [String] {
        Array(Set(catalog.compactMap { $0.genre }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })).sorted()
    }

    private func applyExternalQuery(_ value: String) {
        externalSearchQuery = nil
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
        if let films { catalog = films }
        if let ranked { popularFilms = ranked }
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
    @State private var comingSoonTitle: String?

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
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(AppLanguage.prefersArabic ? "اكتشف" : "Discover")
                        .font(.filmilaDisplayMd)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(language.prefersArabic ? "أفلام قصيرة.. تستاهل وقتك." : "Short films worth your time.")
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textSecondary)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.lg)
                searchField
                if vm.selectedGenre != nil || trimmedQuery.count >= 2 {
                    genreChips
                }

                if vm.isLoading {
                    loadingRows
                } else if vm.searchFailed {
                    VStack(spacing: 12) {
                        Text(AppLanguage.prefersArabic ? "تعذر تحميل نتائج البحث" : "Unable to load search results")
                            .font(.filmilaBody)
                        Button(AppLanguage.prefersArabic ? "إعادة المحاولة" : "Try again") { vm.onSearchControlsChanged() }
                            .font(.filmilaBodyMedium)
                            .frame(minHeight: 44)
                    }
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding()
                } else if vm.results.isEmpty, trimmedQuery.count >= 2 || vm.selectedGenre != nil {
                    noResultsState
                } else if !vm.results.isEmpty {
                    resultsList
                } else {
                    if !searchFocused {
                        genreGrid
                        if loadingBrowse && catalog.isEmpty { ProgressView() }
                        if browseFailed {
                            Text(String(localized: "catalog_retry"))
                            Button(String(localized: "home_retry")) { Task { await loadBrowse(forceRefresh: true) } }
                                .frame(minHeight: 44)
                        }
                    }
                    browseContent
                }
            }
            .padding(.bottom, Spacing.xxl)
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
            if catalog.isEmpty || browseFailed { await loadBrowse() }
        }
        .refreshable {
            if trimmedQuery.count >= 2 || vm.selectedGenre != nil {
                vm.onSearchControlsChanged()
            } else {
                await loadBrowse(forceRefresh: true)
            }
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
            if !loading, !vm.results.isEmpty, trimmedQuery.count >= 2 {
                rememberSearch(trimmedQuery)
            }
        }
        .onDisappear {
            searchFocused = false
            vm.cancelPendingSearch()
        }
        .alert(
            comingSoonTitle ?? "",
            isPresented: Binding(
                get: { comingSoonTitle != nil },
                set: { if !$0 { comingSoonTitle = nil } }
            )
        ) {
            Button(String(localized: "common_cancel"), role: .cancel) {
                comingSoonTitle = nil
            }
        } message: {
            Text(String(localized: "shell_coming_soon_body"))
        }
    }

    private var searchField: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(FilmilaColors.textMuted)
            TextField(language.localized("search_field_placeholder_v2"), text: $vm.query)
                .focused($searchFocused)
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
        .background(FilmilaColors.surfaceElevated)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(FilmilaColors.cardBorder, lineWidth: 1))
        .padding(.horizontal, Spacing.lg)
        .padding(.top, Spacing.sm)
    }

    private var filterOptions: [(key: String, label: String)] {
        var options = SearchGenres.options.map { item in (key: item.key, label: item.key.isEmpty ? language.localized("search_filter_all") : Film.localizedGenreName(item.key)) }
        for genre in availableGenres where !options.contains(where: { $0.key == genre }) {
            options.append((genre, Film.localizedGenreName(genre)))
        }
        return options
    }

    @ViewBuilder
    private var genreGrid: some View {
        if !availableGenres.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text(AppLanguage.prefersArabic ? "تصفح حسب التصنيف" : "Browse by genre")
                    .font(.filmilaTitleSm)
                    .foregroundStyle(FilmilaColors.textPrimary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Spacing.sm) {
                    ForEach(availableGenres, id: \.self) { genre in
                        Button {
                            searchFocused = false
                            vm.selectedGenre = genre
                        } label: {
                            Color.clear
                                .aspectRatio(2, contentMode: .fit)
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
                                            }
                                            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                                            HStack(alignment: .bottom, spacing: 6) {
                                                Text(Film.localizedGenreName(genre))
                                                    .font(.filmilaBodyMedium)
                                                    .foregroundStyle(FilmilaColors.textPrimary)
                                                    .lineLimit(2)
                                                Spacer(minLength: 4)
                                                Text("\(catalog.lazy.filter { $0.genre == genre }.count)")
                                                    .font(.system(.caption, design: .monospaced).weight(.medium))
                                                    .foregroundStyle(FilmilaColors.cinemaCyan)
                                            }
                                            .padding(12)
                                        }
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FilmilaColors.cinemaBlue.opacity(0.32)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, Spacing.lg)
        }
    }

    private var genreChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(filterOptions, id: \.key) { item in
                    let isSelected = (vm.selectedGenre ?? "") == item.key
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
                }
            }
            .padding(.horizontal, Spacing.lg)
        }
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
                .padding(.horizontal, Spacing.lg)
            }
        }

        if !popularFilms.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                FilmilaSectionHeader(
                    title: AppLanguage.prefersArabic ? "أفلام تستحق الاكتشاف" : "Films to discover",
                    accentTitle: false
                )

                VStack(spacing: Spacing.sm) {
                    ForEach(popularFilms.prefix(6)) { film in
                        NavigationLink {
                            FilmDetailView(filmId: film.id, container: container)
                        } label: {
                            SearchResultRowCard(film: film)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Spacing.lg)
            }
        } else {
            Text(String(localized: "search_empty_browse_hint"))
                .font(.filmilaBody)
                .foregroundStyle(FilmilaColors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.xl)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.lg)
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
            }
            .buttonStyle(.plain)

            Button {
                removeRecentSearch(term)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(FilmilaColors.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(FilmilaColors.surfaceElevated)
        .clipShape(Capsule())
    }

    private var loadingRows: some View {
        VStack(spacing: Spacing.sm) {
            ForEach(0 ..< 4, id: \.self) { _ in
                PosterShimmerPlaceholder()
            }
        }
        .padding(.horizontal, Spacing.lg)
    }

    private var resultsList: some View {
        VStack(spacing: Spacing.sm) {
            ForEach(vm.results) { film in
                NavigationLink {
                    FilmDetailView(filmId: film.id, container: container)
                } label: {
                    SearchResultRowCard(film: film)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Spacing.lg)
    }

    private var noResultsState: some View {
        Text(String(localized: "search_empty"))
            .font(.filmilaBody)
            .foregroundStyle(FilmilaColors.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.top, Spacing.xxl)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Spacing.lg)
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
