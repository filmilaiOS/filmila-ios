import SwiftUI
import Combine
import UIKit

struct LibraryView: View {
    @ObservedObject private var language = AppLanguageController.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var removalFailed = false
    @StateObject private var vm: LibraryViewModel
    @StateObject private var homeVM: HomeViewModel
    @EnvironmentObject private var auth: AuthService
    @Environment(\.container) private var container
    @Environment(\.shellNavigation) private var shellNavigation

    var onCreateAccount: () -> Void = {}
    var onLogIn: () -> Void = {}

    init(
        container: AppContainer,
        onCreateAccount: @escaping () -> Void = {},
        onLogIn: @escaping () -> Void = {}
    ) {
        _vm = StateObject(wrappedValue: LibraryViewModel(container: container))
        _homeVM = StateObject(wrappedValue: HomeViewModel(container: container))
        self.onCreateAccount = onCreateAccount
        self.onLogIn = onLogIn
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                Group {
                    if auth.session == nil {
                        MyListLoggedOutView(
                            recommendedFilms: homeVM.recentlyAdded,
                            averageRatingByFilmId: homeVM.averageRatingByFilmId,
                            onCreateAccount: onCreateAccount,
                            onLogIn: onLogIn
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            watchlistHeader
                            librarySegmentedControl
                            if vm.failed.contains(vm.selectedTab) {
                                Text(language.localized("library_failed"))
                                    .foregroundStyle(FilmilaColors.textSecondary)
                                Button(language.localized("home_retry")) { Task { await reload() } }
                                    .frame(minHeight: 44)
                            }
                            tabContent(availableWidth: geometry.size.width)
                        }
                    }
                }
                .padding(.bottom, Spacing.xxl)
                .frame(maxWidth: 650)
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FilmilaColors.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .alert(language.localized("library_remove_failed"), isPresented: $removalFailed) {
            Button(language.localized("profile_ok")) {}
        }
        .refreshable { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: FilmWatchlistChange.notification)) { notification in
            guard let change = notification.object as? FilmWatchlistChange,
                  change.viewerID == auth.session?.user.id else { return }
            if !change.isSaved { vm.removeWatchlistFilmLocally(change.filmID, viewer: change.viewerID) }
            Task { await vm.reloadWatchlist(for: change.viewerID) }
        }
        .onReceive(NotificationCenter.default.publisher(for: FilmFavoriteChange.notification)) { notification in
            guard let change = notification.object as? FilmFavoriteChange,
                  change.viewerID == auth.session?.user.id else { return }
            Task { await vm.reloadFavorites(for: change.viewerID) }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active, auth.session != nil { Task { await reload() } }
        }
        .task(id: auth.session?.user.id) {
            await reload()
            if auth.session == nil {
                await homeVM.loadAll()
            }
        }
    }

    private var watchlistHeader: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(language.localized("library_title"))
                    .font(.filmilaDisplayMd)
                    .foregroundStyle(FilmilaColors.textPrimary)

                Text(headerSubtitle)
                    .font(.filmilaCaption)
                    .foregroundStyle(FilmilaColors.textSecondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.top, Spacing.sm)
    }

    private var headerTitle: String {
        switch vm.selectedTab {
        case .watchlist:
            language.localized("library_watchlist_title")
        case .favorites:
            language.localized("library_favorites_title")
        case .purchases:
            language.localized("library_purchases_title")
        }
    }

    private var headerSubtitle: String {
        switch vm.selectedTab {
        case .watchlist:
            language.localized("library_watchlist_subtitle")
        case .favorites:
            language.localized("library_favorites_subtitle")
        case .purchases:
            language.localized("library_purchases_subtitle")
        }
    }

    private var librarySegmentedControl: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(LibraryTab.allCases) { tab in
                tabButton(tab)
            }
        }
        .padding(.horizontal, Spacing.lg)
    }

    private func tabButton(_ tab: LibraryTab) -> some View {
        let isSelected = vm.selectedTab == tab
        let count = itemCount(for: tab)

        return Button {
            vm.selectedTab = tab
        } label: {
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text(tabTitle(tab))
                        .font(.filmilaCaptionMd)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(isSelected ? FilmilaColors.accent : FilmilaColors.textSecondary)
                    }
                }
                .foregroundStyle(isSelected ? FilmilaColors.accent : FilmilaColors.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .background(isSelected ? FilmilaColors.accentSubtle : FilmilaCinematic.glassFill,
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSelected ? FilmilaColors.accent.opacity(0.28) : FilmilaColors.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func itemCount(for tab: LibraryTab) -> Int {
        switch tab {
        case .watchlist:
            vm.watchlist.count
        case .favorites:
            vm.favorites.count
        case .purchases:
            vm.purchasedFilms.count
        }
    }

    private func tabTitle(_ tab: LibraryTab) -> String {
        switch tab {
        case .watchlist:
            language.localized("library_tab_watchlist")
        case .favorites:
            language.localized("library_tab_favorites")
        case .purchases:
            language.localized("library_tab_purchases")
        }
    }

    @ViewBuilder
    private func tabContent(availableWidth: CGFloat) -> some View {
        switch vm.selectedTab {
        case .watchlist:
            libraryGrid(films: vm.watchlist, emptyState: .watchlist, allowsRemove: true)
        case .favorites:
            libraryGrid(films: vm.favorites, emptyState: .favorites, allowsRemove: false)
        case .purchases:
            purchasedFilmArchive(availableWidth: availableWidth)
        }
    }

    @ViewBuilder
    private func purchasedFilmArchive(availableWidth: CGFloat) -> some View {
        if vm.purchasedFilms.isEmpty || typeSize.isAccessibilitySize {
            libraryGrid(films: vm.purchasedFilms, emptyState: .purchases, allowsRemove: false)
        } else {
            let metrics = LibraryGridMetrics(availableWidth: availableWidth, accessibility: false)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(metrics.posterWidth), spacing: Spacing.md),
                                     count: metrics.columns), alignment: .leading, spacing: Spacing.lg) {
                ForEach(vm.purchasedFilms) { film in
                    NavigationLink {
                        FilmDetailView(filmId: film.id, container: container)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            FilmPosterCard(film: film, width: metrics.posterWidth, averageRating: film.averageRating)
                            ticketStatus(film)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.lg)
        }
    }

    @ViewBuilder
    private func ticketStatus(_ film: Film) -> some View {
        if let state = film.v2TicketState {
            let arabic = AppLanguage.prefersArabic
            let label: String = {
                switch state {
                case "ACTIVE": return arabic ? "تذكرة سارية" : "Active ticket"
                case "EXPIRED": return arabic ? "انتهت صلاحية التذكرة" : "Ticket expired"
                case "REFUNDED": return arabic ? "تم استرداد المبلغ" : "Refunded"
                case "REFUND_REVIEW": return arabic ? "الاسترداد قيد المراجعة" : "Refund under review"
                case "REVIEW_REQUIRED": return arabic ? "التذكرة قيد التحقق" : "Ticket under review"
                default: return arabic ? "التذكرة غير متاحة" : "Ticket unavailable"
                }
            }()
            Text(label)
                .font(.filmilaCaptionMd)
                .foregroundStyle(state == "ACTIVE" ? FilmilaColors.cinemaCyan : FilmilaColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private enum LibraryEmptyKind {
        case watchlist
        case favorites
        case purchases
    }

    @ViewBuilder
    private func libraryGrid(films: [Film], emptyState: LibraryEmptyKind, allowsRemove: Bool) -> some View {
        Group {
            if films.isEmpty && vm.loading.contains(vm.selectedTab) {
                ProgressView()
                    .tint(FilmilaColors.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.xxl)
            } else if films.isEmpty && vm.failed.contains(vm.selectedTab) {
                EmptyView()
            } else if films.isEmpty {
                emptyStateView(for: emptyState)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(films) { film in
                        HStack(spacing: 8) {
                            NavigationLink {
                                FilmDetailView(filmId: film.id, container: container)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    SearchResultRowCard(film: film, discoverStyle: true)
                                    ticketStatus(film)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if allowsRemove {
                                Button { removeFromWatchlist(film) } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(FilmilaColors.textMuted)
                                        .frame(width: 44, height: 44)
                                        .background(FilmilaCinematic.glassFill, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(language.localized("detail_watchlist_remove")))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.lg)
            }
        }
    }

    private func reload() async {
        await vm.load(for: auth.session?.user.id)
    }

    private func removeFromWatchlist(_ film: Film) {
        let viewer = auth.session?.user.id
        Task {
            do {
                try await container.filmsRepo.toggleWatchlist(filmId: film.id, add: false)
                guard viewer == auth.session?.user.id else { return }
                vm.removeWatchlistFilmLocally(film.id, viewer: viewer)
            } catch { if viewer == auth.session?.user.id { removalFailed = true } }
        }
    }

    @ViewBuilder
    private func emptyStateView(for kind: LibraryEmptyKind) -> some View {
        switch kind {
        case .watchlist:
            LibraryEmptyState(
                icon: "bookmark",
                title: language.localized("library_empty_watchlist_title"),
                subtitle: language.localized("library_empty_watchlist_subtitle"),
                actionTitle: language.localized("library_browse_films"),
                action: browseFilms
            )
        case .favorites:
            LibraryEmptyState(
                icon: "heart",
                title: language.localized("library_empty_favorites_title"),
                subtitle: language.localized("library_empty_favorites_subtitle"),
                actionTitle: language.localized("library_browse_films"),
                action: browseFilms
            )
        case .purchases:
            LibraryEmptyState(
                icon: "bag",
                title: language.localized("library_empty_purchases_title"),
                subtitle: language.localized("library_empty_purchases_subtitle"),
                actionTitle: language.localized("library_browse_films"),
                action: browseFilms
            )
        }
    }

    private func browseFilms() {
        shellNavigation.navigateBrowse(.films)
    }
}

private struct LibraryEmptyState: View {
    let icon: String
    let title: String
    let subtitle: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: Spacing.lg) {
            ZStack {
                Circle()
                    .fill(FilmilaColors.surfaceElevated)
                    .frame(width: 88, height: 88)
                Image(systemName: icon)
                    .font(.filmilaIconEmptyState)
                    .foregroundStyle(FilmilaColors.textSecondary)
            }

            VStack(spacing: Spacing.sm) {
                Text(title)
                    .font(.filmilaTitleSm)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .multilineTextAlignment(.center)

                Text(subtitle)
                    .font(.filmilaBody)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .multilineTextAlignment(.center)
            }

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.filmilaBodyMedium)
                    .foregroundStyle(FilmilaColors.background)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(FilmilaColors.textPrimary, in: RoundedRectangle(cornerRadius: 8))
                    .buttonStyle(.plain)
                    .padding(.top, Spacing.sm)
            }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.top, Spacing.xxl * 2)
        .frame(maxWidth: .infinity)
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        LibraryView(container: PreviewContainer())
    }
    .environment(\.container, PreviewContainer())
    .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
    .environment(\.mainTabSelection, .constant(2))
    .preferredColorScheme(.dark)
}
#endif


// Calculate from the current container, not the global device screen.
struct LibraryGridMetrics {
    let columns: Int
    let posterWidth: CGFloat

    init(availableWidth: CGFloat, accessibility: Bool) {
        let contentWidth = max(1, min(650, availableWidth) - Spacing.lg * 2)
        columns = accessibility || contentWidth < 240 ? 1 : (contentWidth >= 540 ? 3 : 2)
        posterWidth = min(300, max(1, (contentWidth - CGFloat(columns - 1) * Spacing.md) / CGFloat(columns)))
    }
}
