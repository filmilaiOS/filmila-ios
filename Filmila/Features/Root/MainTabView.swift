import SwiftUI
import UIKit
import Combine

private struct PresentedFilm: Identifiable {
    let id: Int
}

// Only text inputs on the visible tab root may hide its custom bar.
// Keyboard notifications from modal presentations (including the player) are
// not a reliable indication of whether a root editor is active.
struct RootTabKeyboardFocusKey: PreferenceKey {
    static let defaultValue = false
    static func showsBar(drawerOpen: Bool, editing: Bool, rootVisible: Bool = true, selected: Bool = true) -> Bool {
        rootVisible && selected && !drawerOpen && !editing
    }
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

private struct FilmilaRootTabChrome<Bar: View>: ViewModifier {
    let drawerOpen: Bool
    let selected: Bool
    let bar: Bar
    @State private var editing = false
    @State private var rootVisible = true

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(RootTabKeyboardFocusKey.self) { editing = $0 }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if RootTabKeyboardFocusKey.showsBar(drawerOpen: drawerOpen, editing: editing,
                                                    rootVisible: rootVisible, selected: selected) { bar }
            }
            .onChange(of: selected) { if !$0 { editing = false } }
            .onAppear { rootVisible = true }
            .onDisappear {
                rootVisible = false
                editing = false
            }
    }
}

private enum MainTabTag {
    static let home = 0
    static let search = 1
    static let watchlist = 2
    static let profile = 3
    static let community = 4
}

struct MainTabView: View {
    let container: AppContainer
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var deepLinkHandler: DeepLinkHandler
    @EnvironmentObject private var networkMonitor: NetworkMonitor
    @EnvironmentObject private var language: AppLanguageController
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var filmLogin = FilmLoginDestination()
    @State private var visibleFilmID: Int?
    @Binding private var selectedTab: Int
    @State private var isDrawerOpen = false
    @State private var linkedFilmAuth: AuthSheetDestination?
    @State private var authSheet: AuthSheetDestination?
    @State private var homeBrowseTab: HomeBrowseTab = .films
    @State private var comingSoonTitle: String?
    @State private var presentedFilm: PresentedFilm?
    @State private var externalSearchQuery: String?

    init(container: AppContainer, selectedTab: Binding<Int>) {
        self.container = container
        _selectedTab = selectedTab
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(FilmilaColors.background).withAlphaComponent(1)
        appearance.shadowColor = UIColor.white.withAlphaComponent(0.08)
        UITabBar.appearance().isTranslucent = false
        UITabBar.appearance().backgroundColor = UIColor(FilmilaColors.background)
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBar.appearance().unselectedItemTintColor = UIColor(FilmilaColors.textMuted)
    }

    private var shellNavigation: ShellNavigationActions {
        ShellNavigationActions(
            openDrawer: {
                withAnimation(.easeInOut(duration: 0.25)) {
                    isDrawerOpen = true
                }
            },
            closeDrawer: {
                withAnimation(.easeInOut(duration: 0.25)) {
                    isDrawerOpen = false
                }
            },
            presentLogin: {
                if presentedFilm != nil { linkedFilmAuth = .login }
                else { authSheet = .login }
            },
            presentFilmLogin: { id in
                guard authSheet == nil, linkedFilmAuth == nil else { return }
                filmLogin.begin(id)
                if presentedFilm != nil { linkedFilmAuth = .login }
                else { authSheet = .login }
            },
            filmVisibility: { id, visible in
                if visible { visibleFilmID = id }
                else if visibleFilmID == id { visibleFilmID = nil }
            },
            presentRegister: { authSheet = .register },
            navigateBrowse: handleBrowseDestination
        )
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                AppShellView(homeHeaderStyle: true, isDrawerOpen: $isDrawerOpen) {
                    HomeView(
                        container: container,
                        selectedBrowseTab: $homeBrowseTab,
                        isDrawerOpen: isDrawerOpen,
                        onWatchlistAuthRequired: { authSheet = .login }
                    )
                }
                .modifier(FilmilaRootTabChrome(drawerOpen: isDrawerOpen, selected: selectedTab == MainTabTag.home, bar: filmilaTabBar))
                .toolbar(.hidden, for: .tabBar)
            }
            .tabItem {
                Label(language.localized("tab_home"), systemImage: "house")
            }
            .toolbar(.hidden, for: .tabBar)
            .tag(MainTabTag.home)

            NavigationStack {
                AppShellView(homeHeaderStyle: true, showsSearchShortcut: false, isDrawerOpen: $isDrawerOpen) {
                    SearchView(
                        container: container,
                        externalSearchQuery: Binding(
                            get: { externalSearchQuery },
                            set: { externalSearchQuery = $0 }
                        )
                    )
                }
                .modifier(FilmilaRootTabChrome(drawerOpen: isDrawerOpen, selected: selectedTab == MainTabTag.search, bar: filmilaTabBar))
                .toolbar(.hidden, for: .tabBar)
            }
            .tabItem {
                Label(language.localized("tab_search"), systemImage: "safari")
            }
            .toolbar(.hidden, for: .tabBar)
            .tag(MainTabTag.search)

            NavigationStack {
                AppShellView(homeHeaderStyle: true, isDrawerOpen: $isDrawerOpen) {
                    CommunityFeedView(container: container, embeddedInTab: true)
                        .id(auth.session?.user.id)
                        .toolbar(.hidden, for: .navigationBar)
                }
                .modifier(FilmilaRootTabChrome(drawerOpen: isDrawerOpen, selected: selectedTab == MainTabTag.community, bar: filmilaTabBar))
                .toolbar(.hidden, for: .tabBar)
            }
            .tabItem {
                Label(language.prefersArabic ? "المجتمع" : "Community", systemImage: "bubble.left.and.bubble.right")
            }
            .toolbar(.hidden, for: .tabBar)
            .tag(MainTabTag.community)

            NavigationStack {
                AppShellView(homeHeaderStyle: true, isDrawerOpen: $isDrawerOpen) {
                    LibraryView(
                        container: container,
                        onCreateAccount: { authSheet = .register },
                        onLogIn: { authSheet = .login }
                    )
                    .id(auth.session?.user.id)
                }
                .modifier(FilmilaRootTabChrome(drawerOpen: isDrawerOpen, selected: selectedTab == MainTabTag.watchlist, bar: filmilaTabBar))
                .toolbar(.hidden, for: .tabBar)
            }
            .tabItem {
                Label(language.localized("tab_watchlist"), systemImage: "bookmark")
            }
            .toolbar(.hidden, for: .tabBar)
            .tag(MainTabTag.watchlist)

            NavigationStack {
                AppShellView(homeHeaderStyle: true, isDrawerOpen: $isDrawerOpen) {
                    ProfileTabContent(
                        onLogIn: { authSheet = .login },
                        onCreateAccount: { authSheet = .register }
                    )
                }
                .modifier(FilmilaRootTabChrome(drawerOpen: isDrawerOpen, selected: selectedTab == MainTabTag.profile, bar: filmilaTabBar))
                .toolbar(.hidden, for: .tabBar)
            }
            .tabItem {
                Label(language.localized("tab_profile"), systemImage: "person")
            }
            .toolbar(.hidden, for: .tabBar)
            .tag(MainTabTag.profile)
        }
        .background(FilmilaColors.background.ignoresSafeArea())
        .tint(FilmilaColors.accent)
        .toolbar(.hidden, for: .tabBar)
        .onChange(of: selectedTab) { _ in isDrawerOpen = false }
        .environment(\.mainTabSelection, $selectedTab)
        .environment(\.shellNavigation, shellNavigation)
        .onChange(of: auth.session?.user.id) { userId in
            if userId != nil {
                authSheet = nil
                linkedFilmAuth = nil
            } else {
                isDrawerOpen = false
                selectedTab = MainTabTag.home
            }
        }
        .task(id: authSheet == nil && linkedFilmAuth == nil ? auth.actionFeedback?.id : nil) {
            guard authSheet == nil, linkedFilmAuth == nil, let feedback = auth.actionFeedback else { return }
            // Allow the sheet dismissal to finish before counting visible feedback time.
            do { try await Task.sleep(nanoseconds: 400_000_000) } catch { return }
            guard feedback.matches(currentUserID: auth.session?.user.id),
                  auth.actionFeedback?.id == feedback.id else { return }
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: language.localized(feedback.messageKey))
            }
            do { try await Task.sleep(nanoseconds: 4_500_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            auth.dismissActionFeedback(id: feedback.id)
        }
        .onAppear { consumeRoute() }
        .onChange(of: deepLinkHandler.pendingRoute) { _ in consumeRoute() }
        .fullScreenCover(item: $presentedFilm, onDismiss: consumeRoute) { film in
            NavigationStack {
                FilmDetailView(filmId: film.id, container: container)
                    .environment(\.shellNavigation, shellNavigation)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(String(localized: "common_done")) { presentedFilm = nil }
                        }
                    }
            }
            .overlay(alignment: .top) { AuthActionFeedbackBanner() }
            .sheet(item: $linkedFilmAuth, onDismiss: finishAuthentication, content: authContent)
        }
        .sheet(item: $authSheet, onDismiss: finishAuthentication, content: authContent)
        .alert(
            comingSoonTitle ?? "",
            isPresented: Binding(
                get: { comingSoonTitle != nil },
                set: { if !$0 { comingSoonTitle = nil } }
            )
        ) {
            Button(language.localized("common_cancel"), role: .cancel) {
                comingSoonTitle = nil
            }
        } message: {
            Text(language.localized("shell_coming_soon_body"))
        }
    }

    private var filmilaTabBar: some View {
        HStack(spacing: 0) {
            tabButton(MainTabTag.home, language.localized("tab_home"), "house")
            tabButton(MainTabTag.search, language.localized("tab_search"), "safari")
            tabButton(MainTabTag.community, language.prefersArabic ? "المجتمع" : "Community", "bubble.left.and.bubble.right")
            tabButton(MainTabTag.watchlist, language.localized("tab_watchlist"), "film")
            tabButton(MainTabTag.profile, language.localized("tab_profile"), "person.crop.circle")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            if reduceTransparency {
                FilmilaColors.tabBarBackground.ignoresSafeArea(edges: .bottom)
            } else {
                Rectangle().fill(.ultraThinMaterial)
                    .overlay(FilmilaColors.tabBarBackground.opacity(0.88))
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .overlay(alignment: .top) {
            Rectangle().fill(FilmilaColors.cardBorder).frame(height: 1)
        }
    }

    private func tabButton(_ tag: Int, _ title: String, _ symbol: String) -> some View {
        let active = selectedTab == tag
        return Button {
            if tag == MainTabTag.home { homeBrowseTab = .films }
            selectedTab = tag
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 42, height: 27)
                    .background(active ? FilmilaColors.accent.opacity(0.12) : Color.clear, in: Capsule())
                Text(title)
                    .font(.caption2.weight(active ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(active ? FilmilaColors.accent : FilmilaColors.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func finishAuthentication() {
        if let destination = filmLogin.finish(
            signedIn: auth.session != nil,
            visible: visibleFilmID,
            hasOtherDestination: presentedFilm != nil || deepLinkHandler.pendingRoute != nil
        ) {
            presentedFilm = PresentedFilm(id: destination)
        }
        consumeRoute()
    }

    private func authContent(_ destination: AuthSheetDestination) -> some View {
        NavigationStack {
            Group {
                switch destination {
                case .login:
                    LoginView(authService: auth)
                case .register:
                    RegisterView(authService: auth)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.localized("common_cancel")) {
                        authSheet = nil
                        linkedFilmAuth = nil
                    }
                    .foregroundStyle(FilmilaColors.textPrimary)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func consumeRoute() {
        guard authSheet == nil, linkedFilmAuth == nil,
              let route = deepLinkHandler.pendingRoute else { return }
        switch route {
        case .paymentCancelled, .paymentCallback, .paymentComplete(nil):
            deepLinkHandler.pendingRoute = nil
            return
        default: break
        }
        // Dismiss first. The cover's onDismiss consumes the pending destination.
        if presentedFilm != nil {
            presentedFilm = nil
            return
        }
        deepLinkHandler.pendingRoute = nil
        isDrawerOpen = false
        switch route {
        case let .filmDetail(id), let .paymentComplete(.some(id)):
            selectedTab = MainTabTag.home
            presentedFilm = PresentedFilm(id: id)
        case .paymentCancelled, .paymentCallback, .paymentComplete(nil):
            break
        case .profile:
            selectedTab = MainTabTag.profile
        case let .search(query):
            selectedTab = MainTabTag.search
            externalSearchQuery = query ?? ""
        }
    }

    private func handleBrowseDestination(_ destination: BrowseMenuDestination) {
        switch destination {
        case .films:
            homeBrowseTab = .films
            selectedTab = MainTabTag.home
        case .collections:
            homeBrowseTab = .collections
            selectedTab = MainTabTag.home
        case .genres:
            homeBrowseTab = .genres
            selectedTab = MainTabTag.home
        case .moods:
            homeBrowseTab = .moods
            selectedTab = MainTabTag.home
        case .themes:
            comingSoonTitle = language.localized("shell_browse_themes")
        case .myList:
            presentedFilm = nil
            selectedTab = MainTabTag.watchlist
        case .community:
            selectedTab = MainTabTag.community
        case .submitFilm:
            // Submissions are paused until the new agreements and finance system are ready.
            // Fail closed even if another caller requests the legacy destination.
            break
        case .about:
            comingSoonTitle = language.localized("shell_about_filmila")
        case .partners:
            comingSoonTitle = language.localized("shell_partners")
        case .help:
            comingSoonTitle = language.localized("shell_help_center")
        case .profile:
            selectedTab = MainTabTag.profile
        }
    }
}

private struct ProfileTabContent: View {
    @EnvironmentObject private var auth: AuthService

    var onLogIn: () -> Void
    var onCreateAccount: () -> Void

    var body: some View {
        Group {
            if auth.session == nil {
                ProfileLoggedOutView(onLogIn: onLogIn, onCreateAccount: onCreateAccount)
            } else {
                ProfileView()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct ProfileLoggedOutView: View {
    @EnvironmentObject private var language: AppLanguageController
    var onLogIn: () -> Void
    var onCreateAccount: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(language.localized("profile_my_account"))
                    .font(.filmilaDisplayMd)
                    .foregroundStyle(FilmilaColors.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                VStack(spacing: 14) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 48, weight: .light))
                        .foregroundStyle(FilmilaColors.cinemaCyan)
                        .accessibilityHidden(true)

                    Text(language.localized("profile_logged_out_title"))
                        .font(.filmilaTitle)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .multilineTextAlignment(.center)

                    Text(language.localized("profile_logged_out_body"))
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(language.localized("auth_sign_in"), action: onLogIn)
                        .buttonStyle(FilmilaPrimaryButtonStyle())

                    Button(language.localized("auth_create_account"), action: onCreateAccount)
                        .font(.filmilaBodyMedium)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .background(FilmilaColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(FilmilaColors.cardBorder, lineWidth: 1)
                }

                Text(language.localized("profile_section_preferences"))
                    .font(.filmilaCaptionMd)
                    .foregroundStyle(FilmilaColors.textSecondary)
                    .accessibilityAddTraits(.isHeader)

                GuestLanguagePicker()
                PushPreferences()
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, Spacing.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(FilmilaColors.background.ignoresSafeArea())
    }
}

#if DEBUG
#Preview {
    let app = PreviewContainer()
    MainTabView(container: app, selectedTab: .constant(0))
        .environment(\.container, app)
        .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
        .environmentObject(AppLanguageController.shared)
        .environmentObject(app.pathMonitor)
        .environmentObject(app.deepLinkHandler)
        .preferredColorScheme(.dark)
}
#endif
