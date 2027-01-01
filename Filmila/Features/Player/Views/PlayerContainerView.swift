import SwiftUI
import WebKit
import Supabase

struct PlayerContainerView: View {
    @ObservedObject var networkMonitor: NetworkMonitor

    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm: PlayerViewModel
    @State private var isClosing = false
    @State private var bunnyURL: URL?
    @EnvironmentObject private var auth: AuthService
    @State private var attempt = 0
    @State private var provider: PlaybackProvider?
    @State private var loadFailed = false
    @State private var resolving = true
    @State private var embedDocumentLoaded = false
    @State private var startupStartedAt: TimeInterval = 0
    @EnvironmentObject private var language: AppLanguageController
    private let filmId: Int
    private let isV2: Bool
    private let legacyVideoPath: String?

    init(film: Film, container: AppContainer, networkMonitor: NetworkMonitor) {
        self.networkMonitor = networkMonitor
        self.filmId = film.id
        self.isV2 = film.isV2
        self.legacyVideoPath = film.videoUrl
        _vm = StateObject(wrappedValue: PlayerViewModel(film: film, container: container, networkMonitor: networkMonitor))
    }

    var body: some View {
        let currentAttempt = attempt
        return ZStack {
            FilmilaColors.playerChrome.ignoresSafeArea()

            if !isClosing, provider == .bunny, let bunnyURL, !loadFailed {
                BunnyEmbedView(url: bunnyURL) { url, success in
                    guard currentAttempt == attempt, url == self.bunnyURL, !isClosing else { return }
                    if success {
                        embedDocumentLoaded = true
                        logStartup("Bunny wrapper loaded (not first video frame)")
                    } else {
                        logStartup("Bunny wrapper failed")
                        loadFailed = true
                    }
                }
                .id(currentAttempt)
                .ignoresSafeArea()
                .task(id: bunnyURL) {
                    do { try await Task.sleep(nanoseconds: 25_000_000_000) }
                    catch { return }
                    if !embedDocumentLoaded, currentAttempt == attempt, self.bunnyURL == bunnyURL, !isClosing { loadFailed = true }
                }
            } else if !isClosing, provider == .native {
                VideoPlayerView(service: vm.playerService)
                    .ignoresSafeArea()
                    .allowsHitTesting(!vm.isLoading && !resolving && !loadFailed && !vm.showRetry)
            }

            VStack {
                if !networkMonitor.isConnected {
                    NetworkStatusBanner(monitor: networkMonitor)
                }
                Spacer()
            }
            .animation(.easeInOut(duration: 0.22), value: networkMonitor.isConnected)

            if !isClosing && !loadFailed && (resolving || (provider == .native && vm.isLoading) ||
                (provider == .bunny && !embedDocumentLoaded)) {
                VStack(spacing: Spacing.sm) {
                    ProgressView().tint(FilmilaColors.textPrimary)
                    Text(language.localized("player_preparing"))
                        .font(.filmilaCaption)
                        .foregroundStyle(FilmilaColors.textPrimary)
                }
                .padding(Spacing.lg)
                .background(FilmilaColors.surfaceElevated.opacity(0.92), in: RoundedRectangle(cornerRadius: 14))
                .allowsHitTesting(false)
            }

            if !isClosing && !resolving && (loadFailed || (provider == .native && vm.showRetry)) {
                VStack(spacing: Spacing.md) {
                    Text(vm.errorMessage ?? language.localized("player_error_unavailable"))
                        .font(.filmilaBody)
                        .foregroundStyle(FilmilaColors.textPrimary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.lg)

                    Button(language.localized("player_retry")) {
                        guard !resolving else { return }
                        resolving = true
                        attempt += 1
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(Spacing.lg)
            }
        }
        .overlay(alignment: .topLeading) {
            closeButton
                .padding(.leading, Spacing.sm)
                .padding(.top, Spacing.xs)
                .zIndex(10)
        }
        .task(id: attempt) { await start(run: currentAttempt) }
        .task(id: attempt) {
            do { try await Task.sleep(nanoseconds: 20_000_000_000) }
            catch { return }
            if currentAttempt == attempt, provider == nil, resolving, !isClosing {
                resolving = false
                loadFailed = true
            }
        }
        .onChange(of: networkMonitor.isConnected) { connected in
            // Retry a failed startup on reconnection, not a paused or playing film.
            guard connected, !isClosing, !resolving, loadFailed else { return }
            resolving = true
            attempt += 1
        }
        .onChange(of: auth.session?.user.id) { _ in closePlayer() }
        .onDisappear {
            isClosing = true
            bunnyURL = nil
            vm.cleanup()
        }
    }

    @MainActor
    private func start(run: Int) async {
        guard !isClosing, run == attempt else { return }
        let viewer = auth.session?.user.id
        provider = nil
        loadFailed = false
        embedDocumentLoaded = false
        bunnyURL = nil
        resolving = true
        startupStartedAt = ProcessInfo.processInfo.systemUptime
        logStartup("Provider lookup started")
        vm.playerService.cleanup()
        do {
            let selected: PlaybackProvider
            if isV2 {
                selected = .bunny
            } else {
                let result = try await SupabaseManager.shared.client.from("films")
                    .select("video_provider").eq("id", value: filmId)
                    .eq("status", value: "approved").single().execute()
                selected = try PlaybackProvider.decode(result.data, legacyPath: legacyVideoPath)
            }
            guard !Task.isCancelled, !isClosing, run == attempt, !loadFailed, viewer == auth.session?.user.id else { return }
            provider = selected
            logStartup("Provider resolved: \(selected)")
            switch selected {
            case .bunny:
                let url = try await signedEmbed(viewer: viewer)
                guard !Task.isCancelled, !isClosing, run == attempt, !loadFailed, viewer == auth.session?.user.id else { return }
                bunnyURL = url
                logStartup("Signed Bunny embed received")
            case .native:
                try await vm.startPlayback(viewerID: viewer)
                logStartup("Native player prepared")
            }
            guard !Task.isCancelled, !isClosing, run == attempt, !loadFailed, viewer == auth.session?.user.id else { return }
            resolving = false
        } catch {
            guard !Task.isCancelled, !isClosing, run == attempt, viewer == auth.session?.user.id else { return }
            resolving = false
            loadFailed = true
            PlaybackLogger.logError("Player startup failed", error: error)
        }
    }

    private func logStartup(_ stage: String) {
        let elapsed = ProcessInfo.processInfo.systemUptime - startupStartedAt
        PlaybackLogger.log("\(stage) elapsed=\(String(format: "%.2f", max(0, elapsed)))s", filmId: filmId)
    }

    private func signedEmbed(viewer: UUID?) async throws -> URL {
        let session = try await SupabaseManager.shared.client.auth.session
        guard session.user.id == viewer,
              var components = URLComponents(url: Env.apiBaseURL.appendingPathComponent("api/bunny-playback"),
                                             resolvingAgainstBaseURL: false) else { throw PlaybackError.signInRequired }
        components.queryItems = [URLQueryItem(name: "filmId", value: String(filmId))]
        if isV2 { components.queryItems?.append(URLQueryItem(name: "v2Only", value: "1")) }
        guard let endpoint = components.url, endpoint.scheme == "https" else { throw PlaybackError.streamUnavailable }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 25
        let client = URLSession(configuration: configuration)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PlaybackError.streamUnavailable }
        let result = try JSONDecoder().decode(BunnyResult.self, from: data)
        guard result.provider == "bunny", let url = PlaybackProvider.validEmbed(result.signedUrl)
        else { throw PlaybackError.streamUnavailable }
        return url
    }

    private struct BunnyResult: Decodable {
        let signedUrl: String
        let provider: String
    }

    private var closeButton: some View {
        Button {
            closePlayer()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .font(.filmilaIconClose)
                .foregroundStyle(FilmilaColors.textPrimary.opacity(0.92))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(language.localized("player_close")))
    }

    private func closePlayer() {
        PlaybackLogger.log("PlayerContainerView.closePlayer — cleanup then dismiss", filmId: vm.filmIdForLogging)
        guard !isClosing else { return }
        isClosing = true
        bunnyURL = nil
        dismiss()
        // Releasing AVFoundation is deferred until the closing transition removes its UIKit view.
    }
}

#if DEBUG
#Preview {
    let container = PreviewContainer()
    let film = Film(
        id: 1,
        title: "Preview Playback",
        price: 0,
        status: .approved,
        viewCount: 0,
        createdAt: Date()
    )
    return PlayerContainerView(film: film, container: container, networkMonitor: container.pathMonitor)
        .environment(\.container, container)
        .environmentObject(PreviewContainer.makeSignedInAuthForPreviews())
        .environmentObject(AppLanguageController.shared)
}
#endif

private struct BunnyEmbedView: UIViewRepresentable {
    let url: URL
    let completion: (URL, Bool) -> Void

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .black
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.loadedURL != url else { return }
        context.coordinator.loadedURL = url
        let safeURL = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body{margin:0;width:100%;height:100%;background:black}iframe{width:100%;height:100%;border:0}</style>
        </head><body><iframe src="\(safeURL)" allow="autoplay;fullscreen;picture-in-picture" allowfullscreen></iframe></body></html>
        """
        view.loadHTMLString(html, baseURL: URL(string: "https://www.filmila.com"))
    }
    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.loadedURL = nil
        view.navigationDelegate = nil
        view.stopLoading()
        view.pauseAllMediaPlayback(completionHandler: nil)
        view.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedURL: URL?
        private let completion: (URL, Bool) -> Void

        init(completion: @escaping (URL, Bool) -> Void) { self.completion = completion }

        // This confirms the wrapper document only, not media readiness.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let loadedURL { completion(loadedURL, true) }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            failed()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            failed()
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if let http = navigationResponse.response as? HTTPURLResponse,
               http.url?.host == "player.mediadelivery.net", http.statusCode >= 400 {
                decisionHandler(.cancel)
                failed()
            } else {
                decisionHandler(.allow)
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed() }

        private func failed() {
            if let loadedURL { completion(loadedURL, false) }
        }
    }
}

enum PlaybackProvider: Equatable {
    case bunny, native

    static func decode(_ data: Data, legacyPath: String? = nil) throws -> Self {
        guard let row = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = row["video_provider"] else { throw PlaybackError.streamUnavailable }
        // Legacy catalog rows used a null provider for native playback.
        if value is NSNull, let path = legacyPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !path.isEmpty, !path.hasPrefix("films/bunny/") { return .native }
        guard let name = value as? String else { throw PlaybackError.streamUnavailable }
        switch name {
        case "bunny": return .bunny
        case "s3", "aws", "cloudfront", "hls", "native": return .native
        default: throw PlaybackError.streamUnavailable
        }
    }

    static func validEmbed(_ raw: String, now: Date = Date()) -> URL? {
        guard let parts = URLComponents(string: raw), parts.scheme == "https",
              parts.host == "player.mediadelivery.net", parts.user == nil, parts.password == nil,
              parts.port == nil, parts.path.hasPrefix("/embed/"),
              let items = parts.queryItems,
              let token = items.first(where: { $0.name == "token" })?.value, !token.isEmpty,
              let expiry = items.first(where: { $0.name == "expires" })?.value,
              let seconds = Int(expiry), Double(seconds) > now.timeIntervalSince1970 else { return nil }
        return parts.url
    }
}
