import Combine
import Foundation

@MainActor
final class PlayerViewModel: ObservableObject {
    let playerService: HLSPlayerService

    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var showRetry = false

    private let film: Film
    private let progressRepo: ProgressRepositoryProtocol
    private let networkMonitor: NetworkMonitor
    private var generation = UUID()
    private var cancellables = Set<AnyCancellable>()

    init(film: Film, container: AppContainer, networkMonitor: NetworkMonitor) {
        self.film = film
        self.progressRepo = container.progressRepo
        self.networkMonitor = networkMonitor
        playerService = HLSPlayerService(
            s3Service: container.s3Service,
            progressRepo: container.progressRepo,
            networkMonitor: networkMonitor
        )

        networkMonitor.$isConnected
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] connected in
                self?.playerService.handleNetworkChange(isConnected: connected)
            }
            .store(in: &cancellables)

        playerService.$playbackState
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self, state == self.playerService.playbackState else { return }
                PlaybackLogger.log("PlayerViewModel playbackState → \(state)", filmId: self.film.id)
                switch state {
                case let .failed(message):
                    self.errorMessage = message
                    self.showRetry = true
                case .playing:
                    self.showRetry = false
                    self.errorMessage = nil
                default:
                    break
                }
            }
            .store(in: &cancellables)

        playerService.handleNetworkChange(isConnected: networkMonitor.isConnected)
    }

    func startPlayback(viewerID: UUID?) async throws {
        let run = UUID()
        generation = run
        PlaybackLogger.log(
            "PlayerViewModel.startPlayback START networkConnected=\(networkMonitor.isConnected)",
            filmId: film.id
        )
        isLoading = true
        errorMessage = nil
        showRetry = false
        defer {
            if generation == run { isLoading = false }
            PlaybackLogger.log(
                "PlayerViewModel.startPlayback END isLoading=false showRetry=\(showRetry) errorMessage=\(errorMessage ?? "nil") playerExists=\(playerService.player != nil)",
                filmId: film.id
            )
        }
        do {
            PlaybackLogger.log("fetchProgress START", filmId: film.id)
            let progress = try? await progressRepo.fetchProgress(filmId: film.id)
            PlaybackLogger.log(
                "fetchProgress DONE resumeSeconds=\(progress?.progressSeconds ?? 0)",
                filmId: film.id
            )
            try Task.checkCancellation()
            guard generation == run else { throw CancellationError() }
            try await playerService.preparePlayback(film: film, resumeFrom: progress, viewerID: viewerID)
            guard generation == run else { throw CancellationError() }
            PlaybackLogger.log("preparePlayback returned successfully", filmId: film.id)
        } catch {
            PlaybackLogger.logError("PlayerViewModel.startPlayback FAILED", error: error, filmId: film.id)
            try Task.checkCancellation()
            guard generation == run else { throw CancellationError() }
            playerService.cleanup()
            let message = (error as? PlaybackError)?.errorDescription ?? String(localized: "player_error_unavailable")
            errorMessage = message
            showRetry = true
            throw error
        }
    }

    func cleanup() {
        PlaybackLogger.log("PlayerViewModel.cleanup", filmId: film.id)
        generation = UUID()
        isLoading = false
        cancellables.removeAll()
        playerService.cleanup()
    }

    /// Exposed for container-level diagnostic logging only.
    var filmIdForLogging: Int { film.id }
}
