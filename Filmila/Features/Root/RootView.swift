import SwiftUI

struct RootView: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var language: AppLanguageController
    @Environment(\.container) private var container
    @EnvironmentObject private var network: NetworkMonitor
    @Environment(\.scenePhase) private var phase
    @State private var bootstrapTask: Task<Void, Never>?
    @State private var selectedTab = 0

    var body: some View {
        Group {
            if auth.isLoading {
                SplashView()
            } else {
                // Always mount MainTabView so deep links and payment callbacks are consumed
                // even when logged out; auth is presented from the drawer / My List sheets.
                MainTabView(container: container, selectedTab: $selectedTab)
                    .id(language.code)
            }
        }
        .safeAreaInset(edge: .top) {
            if auth.needsRestoreRetry {
                Button(String(localized: "session_retry")) { Task { await auth.restoreSession() } }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(FilmilaColors.surface)
            }
        }
        .onChange(of: network.isConnected) { connected in
            if connected && auth.needsRestoreRetry { Task { await auth.restoreSession() } }
        }
        .onChange(of: phase) { value in
            if value == .active && auth.needsRestoreRetry { Task { await auth.restoreSession() } }
        }
        .onAppear { startBootstrap() }
        .onChange(of: phase) { value in
            if value == .active && auth.isLoading { startBootstrap() }
        }
    }

    private func startBootstrap() {
        guard auth.isLoading, bootstrapTask == nil else { return }
        // A view-scoped .task can be cancelled during cold-launch scene transitions.
        bootstrapTask = Task { @MainActor in
            await auth.restoreSession()
            bootstrapTask = nil
        }
    }
}

#if DEBUG
#Preview {
    let container = PreviewContainer()
    RootView()
        .environment(\.container, container)
        .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
        .environmentObject(AppLanguageController.shared)
        .environmentObject(container.pathMonitor)
        .environmentObject(container.deepLinkHandler)
        .preferredColorScheme(.dark)
}
#endif
