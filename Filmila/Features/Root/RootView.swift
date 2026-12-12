import SwiftUI

struct RootView: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var language: AppLanguageController
    @Environment(\.container) private var container
    @EnvironmentObject private var network: NetworkMonitor
    @Environment(\.scenePhase) private var phase
    @State private var didRunAuthBootstrap = false

    var body: some View {
        Group {
            if auth.isLoading {
                SplashView()
            } else {
                // Always mount MainTabView so deep links and payment callbacks are consumed
                // even when logged out; auth is presented from the drawer / My List sheets.
                MainTabView(container: container)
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
        .task {
            let shouldBootstrap = await MainActor.run {
                if didRunAuthBootstrap { return false }
                didRunAuthBootstrap = true
                return true
            }
            guard shouldBootstrap else {
#if DEBUG
                print("[FilmilaAuth] RootView bootstrap skipped (already ran)")
#endif
                return
            }
#if DEBUG
            print("[FilmilaAuth] RootView starting one-shot auth bootstrap instance=\(ObjectIdentifier(auth))")
#endif
            await auth.restoreSession()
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
