import SwiftUI

@main
struct FilmilaApp: App {
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @ObservedObject private var language = AppLanguageController.shared

    @StateObject private var auth: AuthService
    @StateObject private var networkMonitor: NetworkMonitor
    private let container: LiveAppContainer

    init() {
        LanguageBundleOverride.install()
        let container = LiveAppContainer()
        LiveAppContainer.shared = container
        self.container = container
        _auth = StateObject(wrappedValue: container.sharedAuthService)
        _networkMonitor = StateObject(wrappedValue: container.pathMonitor)
    }

    var body: some Scene {
        WindowGroup {
#if DEBUG && FILMILA_ISOLATED_TEST_HOST
            Color.clear
#else
            RootView()
                .environment(\.container, container)
                .environment(\.locale, language.locale)
                .environment(\.layoutDirection, language.layoutDirection)
                .environmentObject(language)
                .environmentObject(auth)
                .environmentObject(networkMonitor)
                .environmentObject(container.deepLinkHandler)
                .preferredColorScheme(.dark)
                .onChange(of: phase) { if $0 == .active { PushNotifications.shared.refresh() } }
                .onChange(of: auth.isLoading) { if !$0 { PushNotifications.shared.refresh() } }
                .onChange(of: auth.session?.user.id) { _ in PushNotifications.shared.refresh() }
                .onOpenURL { url in
                    container.deepLinkHandler.handle(url)
                }
#endif
        }
    }
}
