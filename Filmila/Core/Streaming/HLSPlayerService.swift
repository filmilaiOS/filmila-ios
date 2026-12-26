import AVFoundation
import Foundation

enum PlaybackState: Equatable {
    case idle
    case loading
    case playing
    case paused
    case stalled
    case failed(String)

    static func == (lhs: PlaybackState, rhs: PlaybackState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.loading, .loading), (.playing, .playing), (.paused, .paused), (.stalled, .stalled):
            return true
        case let (.failed(a), .failed(b)):
            return a == b
        default:
            return false
        }
    }
}

@MainActor
final class HLSPlayerService: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var playbackState: PlaybackState = .idle
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isBuffering: Bool = false

    private(set) var timeObserver: Any?
    private var stallStatusObservation: NSKeyValueObservation?
    private var stalledNotificationToken: NSObjectProtocol?
    private var bufferEmptyObservation: NSKeyValueObservation?
    private var bufferLikelyObservation: NSKeyValueObservation?
    private var timeControlStatusObservation: NSKeyValueObservation?
    private var playerRateObservation: NSKeyValueObservation?
    private var failedToEndNotificationToken: NSObjectProtocol?

    private(set) var currentFilmId: Int?
    private weak var networkMonitor: (any NetworkMonitorProtocol)?

    private let s3Service: S3SignedURLServiceProtocol
    private let progressRepo: ProgressRepositoryProtocol

    private var generation = UUID()
    private var viewerID: UUID?
    private var isPreparing = false
    private var canSaveProgress = false
    private var lastLocalPosition: (filmID: Int, viewerID: UUID, seconds: Int)?
    private var lastSavedSeconds: Int?
    private var preparedFilm: Film?
    private var observedItem: AVPlayerItem?
    private var stallRecoveryCount = 0
    private let maxStallRecoveries = 2
    private var isRecoveringFromStall = false
    /// Stall-recovery-specific: cancellable so `cleanup()` on dismiss does not wait on stuck AVFoundation work.
    private var stallRecoveryTask: Task<Void, Never>?
    /// Stall-recovery-specific: short readiness cap (initial `preparePlayback` keeps the default 45s wait).
    private let stallRecoveryReadyTimeout: TimeInterval = 8

    init(
        s3Service: S3SignedURLServiceProtocol,
        progressRepo: ProgressRepositoryProtocol,
        networkMonitor: any NetworkMonitorProtocol
    ) {
        self.s3Service = s3Service
        self.progressRepo = progressRepo
        self.networkMonitor = networkMonitor
    }

    func preparePlayback(film: Film, resumeFrom: FilmProgress?, viewerID: UUID?) async throws {
        PlaybackLogger.log(
            "preparePlayback START resumeSeconds=\(resumeFrom?.progressSeconds ?? 0)",
            filmId: film.id
        )
        cleanup()
        let run = generation
        self.viewerID = viewerID
        isPreparing = true
        defer { if generation == run { isPreparing = false } }
        preparedFilm = film
        currentFilmId = film.id
        stallRecoveryCount = 0
        playbackState = .loading
        isBuffering = true

        configureAudioSession()

        PlaybackLogger.log("resolvePlaybackURL START forceSignedRefresh=false", filmId: film.id)
        let url = try await resolvePlaybackURL(for: film, forceSignedRefresh: false)
        PlaybackLogger.log("resolvePlaybackURL SUCCESS url=\(PlaybackLogger.redactedURL(url))", filmId: film.id)

        try Task.checkCancellation()
        guard generation == run else { throw CancellationError() }
        let local = lastLocalPosition.flatMap { position in
            position.filmID == film.id && position.viewerID == viewerID ? position.seconds : nil
        }
        let remote = resumeFrom.flatMap { $0.userId == viewerID ? $0.progressSeconds : nil }
        try await startPlayer(with: url, resumeSeconds: local ?? remote ?? 0)
        PlaybackLogger.log("preparePlayback COMPLETE state=\(playbackState)", filmId: film.id)
    }

    private func startPlayer(with url: URL, resumeSeconds: Int) async throws {
        PlaybackLogger.log("startPlayer START url=\(PlaybackLogger.redactedURL(url))", filmId: currentFilmId)
        let run = generation
        let item = await StallRecoveryAssetBuilder.buildPlayerItem(for: url)
        try Task.checkCancellation()
        guard generation == run else { throw CancellationError() }

        let newPlayer = AVPlayer(playerItem: item)
        player = newPlayer
        observedItem = item

        observeStalls(for: item)
        observeBuffering(for: item)
        observeProgress(for: newPlayer)
        observePlayerDiagnostics(for: newPlayer, item: item)

        PlaybackLogger.log(
            "waitForPlayerItemReady START initialStatus=\(PlaybackLogger.playerItemStatus(item.status)) timeout=45s",
            filmId: currentFilmId
        )
        try await waitForPlayerItemReady(item)
        PlaybackLogger.log(
            "waitForPlayerItemReady SUCCESS status=\(PlaybackLogger.playerItemStatus(item.status)) duration=\(CMTimeGetSeconds(item.duration))",
            filmId: currentFilmId
        )

        try Task.checkCancellation()
        guard newPlayer === player else { throw CancellationError() }
        let itemDuration = CMTimeGetSeconds(item.duration)
        if let resume = NativePlaybackResume.seekSeconds(saved: resumeSeconds, duration: itemDuration) {
            PlaybackLogger.log("seeking to resume position \(resumeSeconds)s", filmId: currentFilmId)
            let seekTime = CMTime(seconds: resume, preferredTimescale: 600)
            await newPlayer.seek(to: seekTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }

        PlaybackLogger.log(
            "calling play() rate=\(newPlayer.rate) timeControlStatus=\(PlaybackLogger.timeControlStatus(newPlayer.timeControlStatus))",
            filmId: currentFilmId
        )
        try Task.checkCancellation()
        guard newPlayer === player else { throw CancellationError() }
        canSaveProgress = true
        newPlayer.play()
        // readyToPlay means the item is prepared, not that frames have started rendering.
        // Preserve the buffering state until AVPlayer actually transitions into playback.
        isBuffering = newPlayer.timeControlStatus != .playing
        playbackState = isBuffering ? .loading : .playing
        PlaybackLogger.log(
            "startPlayer COMPLETE rate=\(newPlayer.rate) timeControlStatus=\(PlaybackLogger.timeControlStatus(newPlayer.timeControlStatus))",
            filmId: currentFilmId
        )
    }

    private func observeStalls(for item: AVPlayerItem) {
        PlaybackLogger.log(
            "observeStalls attached initialStatus=\(PlaybackLogger.playerItemStatus(item.status))",
            filmId: currentFilmId
        )
        stallStatusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] observed, change in
            Task { @MainActor in
                guard let self else { return }
                guard observed === self.observedItem else { return }
                let status = observed.status
                PlaybackLogger.log(
                    "AVPlayerItem.status KVO → \(PlaybackLogger.playerItemStatus(status)) (was=\(change.oldValue.map { PlaybackLogger.playerItemStatus($0) } ?? "nil"))",
                    filmId: self.currentFilmId
                )
                if status == .failed, !self.isPreparing {
                    PlaybackLogger.logError(
                        "AVPlayerItem.status failed item.error",
                        error: observed.error,
                        filmId: self.currentFilmId
                    )
                    if let itemError = observed.errorLog()?.events.last {
                        PlaybackLogger.log(
                            "AVPlayerItem errorLog last event status=\(itemError.errorStatusCode)",
                            filmId: self.currentFilmId
                        )
                    }
                    await self.handlePlaybackFailure(item: observed)
                }
            }
        }

        stalledNotificationToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, item === self.observedItem else { return }
                PlaybackLogger.log("notification AVPlayerItemPlaybackStalled", filmId: self.currentFilmId)
                self.scheduleStallRecovery()
            }
        }
    }

    private func observePlayerDiagnostics(for player: AVPlayer, item: AVPlayerItem) {
        timeControlStatusObservation = player.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] observed, change in
            Task { @MainActor in
                guard let self else { return }
                guard observed === self.player else { return }
                let status = observed.timeControlStatus
                if status == .playing {
                    self.isBuffering = false
                    self.playbackState = .playing
                } else if status == .waitingToPlayAtSpecifiedRate, !self.isRecoveringFromStall,
                          self.playbackState != .stalled {
                    self.isBuffering = true
                    self.playbackState = .loading
                } else if status == .paused, !self.isPreparing, !self.isRecoveringFromStall,
                          self.canSaveProgress {
                    if case .failed = self.playbackState { return }
                    self.isBuffering = false
                    self.playbackState = .paused
                    self.saveCurrentProgress()
                }
                PlaybackLogger.log(
                    "AVPlayer.timeControlStatus KVO → \(PlaybackLogger.timeControlStatus(status)) reason=\(PlaybackLogger.waitingReason(observed.reasonForWaitingToPlay)) (was=\(change.oldValue.map { PlaybackLogger.timeControlStatus($0) } ?? "nil"))",
                    filmId: self.currentFilmId
                )
            }
        }

        playerRateObservation = player.observe(\.rate, options: [.new, .initial]) { [weak self] observed, change in
            Task { @MainActor in
                PlaybackLogger.log(
                    "AVPlayer.rate KVO → \(observed.rate) (was=\(change.oldValue ?? -1))",
                    filmId: self?.currentFilmId
                )
            }
        }

        failedToEndNotificationToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                guard let self, item === self.observedItem else { return }
                let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                PlaybackLogger.logError(
                    "notification AVPlayerItemFailedToPlayToEndTime",
                    error: error,
                    filmId: self.currentFilmId
                )
                self.scheduleStallRecovery()
            }
        }
    }

    private func observeBuffering(for item: AVPlayerItem) {
        bufferEmptyObservation = item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] observed, change in
            Task { @MainActor in
                guard let self else { return }
                guard observed === self.observedItem else { return }
                if change.newValue == true {
                    PlaybackLogger.log("AVPlayerItem.isPlaybackBufferEmpty → true", filmId: self.currentFilmId)
                    self.isBuffering = true
                }
            }
        }
        bufferLikelyObservation = item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] observed, change in
            Task { @MainActor in
                guard let self else { return }
                guard observed === self.observedItem else { return }
                if change.newValue == true {
                    PlaybackLogger.log("AVPlayerItem.isPlaybackLikelyToKeepUp → true", filmId: self.currentFilmId)
                    self.isBuffering = false
                }
            }
        }
    }

    private func observeProgress(for player: AVPlayer) {
        let interval = CMTime(seconds: 10, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self, weak player] _ in
            Task { @MainActor in
                guard let self, let player, player === self.player else { return }
                self.progressTick(time: player.currentTime())
            }
        }
    }

    private func progressTick(time: CMTime) {
        guard let player, canSaveProgress, !isRecoveringFromStall else { return }
        let seconds = CMTimeGetSeconds(time)
        guard seconds.isFinite else { return }
        currentTime = seconds

        if let item = player.currentItem {
            let d = CMTimeGetSeconds(item.duration)
            if d.isFinite, d > 0 {
                duration = d
            }
        }

        saveProgress(seconds: seconds)
    }

    private func saveCurrentProgress() {
        guard let player, canSaveProgress, !isRecoveringFromStall else { return }
        saveProgress(seconds: CMTimeGetSeconds(player.currentTime()))
    }

    private func saveProgress(seconds: Double) {
        guard let filmId = currentFilmId, let viewerID,
              seconds.isFinite, seconds >= 1, seconds < Double(Int.max) else { return }
        let secs = Int(floor(seconds))
        guard lastSavedSeconds != secs else { return }
        lastSavedSeconds = secs
        lastLocalPosition = (filmId, viewerID, secs)
        progressRepo.enqueueProgress(filmId: filmId, seconds: secs, viewerID: viewerID)
    }

    private func handlePlaybackFailure(item: AVPlayerItem) async {
        guard observedItem === item else { return }
        guard !isRecoveringFromStall else {
            PlaybackLogger.log("handlePlaybackFailure skipped — already recovering from stall", filmId: currentFilmId)
            return
        }
        PlaybackLogger.logError("handlePlaybackFailure", error: item.error, filmId: currentFilmId)
        scheduleStallRecovery()
    }

    // MARK: - Stall recovery (UI-responsiveness fixes; server-side faststart/HLS is the long-term fix)

    /// Schedules stall recovery on a cancellable task so `cleanup()` / dismiss are not blocked by `await handleStall()`.
    /// When `maxStallRecoveries == 0`, fail immediately — re-fetching the same CloudFront/S3 object cannot fix bitrate/faststart issues.
    func scheduleStallRecovery() {
        guard !isPreparing, preparedFilm != nil else {
            PlaybackLogger.log("scheduleStallRecovery aborted — no preparedFilm")
            return
        }
        if networkMonitor?.isConnected == false {
            if player?.timeControlStatus != .paused || observedItem?.status == .failed {
                playbackState = .stalled
                isBuffering = true
            }
            return
        }
        if maxStallRecoveries == 0 {
            PlaybackLogger.log(
                "scheduleStallRecovery fail-fast — skipping recovery (same URL cannot fix progressive stall)",
                filmId: currentFilmId
            )
            player?.pause()
            playbackState = .failed(String(localized: "player_error_unavailable"))
            isBuffering = false
            return
        }
        if let stallRecoveryTask, !stallRecoveryTask.isCancelled {
            PlaybackLogger.log("scheduleStallRecovery skipped — recovery task already running", filmId: currentFilmId)
            return
        }
        stallRecoveryTask?.cancel()
        let run = generation
        stallRecoveryTask = Task { @MainActor in
            guard generation == run else { return }
            defer { if generation == run { stallRecoveryTask = nil } }
            await performStallRecovery()
        }
    }

    private func performStallRecovery() async {
        guard let film = preparedFilm, let recoveringPlayer = player else {
            PlaybackLogger.log("performStallRecovery aborted — no preparedFilm")
            return
        }
        if Task.isCancelled {
            PlaybackLogger.log("performStallRecovery aborted — task cancelled before start", filmId: film.id)
            return
        }
        guard !isRecoveringFromStall else {
            PlaybackLogger.log("performStallRecovery skipped — already recovering", filmId: film.id)
            return
        }
        guard stallRecoveryCount < maxStallRecoveries else {
            PlaybackLogger.log(
                "performStallRecovery fail-fast — stall retries exhausted (\(maxStallRecoveries))",
                filmId: film.id
            )
            playbackState = .failed(String(localized: "player_error_unavailable"))
            isBuffering = false
            return
        }

        saveCurrentProgress()
        let run = generation
        isRecoveringFromStall = true
        defer {
            if generation == run {
                isRecoveringFromStall = false
            }
        }

        stallRecoveryCount += 1
        PlaybackLogger.log(
            "performStallRecovery attempt \(stallRecoveryCount)/\(maxStallRecoveries) readyTimeout=\(stallRecoveryReadyTimeout)s",
            filmId: film.id
        )
        playbackState = .stalled
        isBuffering = true

        let resumeSeconds = CMTimeGetSeconds(recoveringPlayer.currentTime())

        do {
            try Task.checkCancellation()
            PlaybackLogger.log("performStallRecovery resolvePlaybackURL forceSignedRefresh=true", filmId: film.id)
            let url = try await resolvePlaybackURL(for: film, forceSignedRefresh: true)
            try Task.checkCancellation()
            PlaybackLogger.log("performStallRecovery got URL=\(PlaybackLogger.redactedURL(url))", filmId: film.id)

            // Build asset/item off the main actor — only `replaceCurrentItem` / `play()` touch AVPlayer here.
            let item = await StallRecoveryAssetBuilder.buildPlayerItem(for: url)
            try Task.checkCancellation()

            guard generation == run, recoveringPlayer === player else { throw CancellationError() }
            removeItemObservers()
            observedItem = item
            observeStalls(for: item)
            observeBuffering(for: item)
            if let player { observePlayerDiagnostics(for: player, item: item) }

            player?.replaceCurrentItem(with: item)

            try await StallRecoveryAssetBuilder.waitUntilReady(
                item,
                timeout: stallRecoveryReadyTimeout,
                filmId: film.id
            )
            try Task.checkCancellation()

            if resumeSeconds.isFinite, resumeSeconds > 0, !CMTimeGetSeconds(item.duration).isFinite || resumeSeconds < CMTimeGetSeconds(item.duration) {
                let seekTime = CMTime(seconds: resumeSeconds, preferredTimescale: 600)
                await player?.seek(to: seekTime, toleranceBefore: .zero, toleranceAfter: .zero)
            }

            try Task.checkCancellation()
            guard generation == run, recoveringPlayer === player else { throw CancellationError() }
            recoveringPlayer.play()
            isBuffering = recoveringPlayer.timeControlStatus != .playing
            playbackState = isBuffering ? .loading : .playing
            PlaybackLogger.log("performStallRecovery SUCCESS", filmId: film.id)
        } catch is CancellationError {
            PlaybackLogger.log("performStallRecovery CANCELLED (dismiss/cleanup)", filmId: film.id)
        } catch {
            PlaybackLogger.logError("performStallRecovery FAILED", error: error, filmId: film.id)
            guard !Task.isCancelled, generation == run else { return }
            playbackState = .failed((error as? PlaybackError)?.errorDescription ?? String(localized: "player_error_unavailable"))
            isBuffering = false
        }
    }

    func handleNetworkChange(isConnected: Bool) {
        PlaybackLogger.log(
            "handleNetworkChange isConnected=\(isConnected) playbackState=\(playbackState)",
            filmId: currentFilmId
        )
        if isConnected {
            // AVPlayer resumes its own buffering. Only recover a genuinely stalled
            // item; never call play() merely because the network returned.
            if playbackState == .stalled,
               (player?.timeControlStatus != .paused || observedItem?.status == .failed) {
                scheduleStallRecovery()
            }
        } else {
            // Let buffered media continue without changing the user's play/pause intent.
            saveCurrentProgress()
        }
    }

    func cleanup() {
        PlaybackLogger.log("cleanup START", filmId: currentFilmId)
        saveCurrentProgress()
        generation = UUID()
        viewerID = nil
        canSaveProgress = false
        isPreparing = false
        lastSavedSeconds = nil
        // Cancel recovery first so dismiss never waits on AVFoundation work.
        stallRecoveryTask?.cancel()
        stallRecoveryTask = nil
        isRecoveringFromStall = false

        removeItemObservers()

        if let obs = timeObserver, let player {
            player.removeTimeObserver(obs)
        }
        timeObserver = nil

        player?.pause()
        // Release the player without replaceCurrentItem(with: nil) — that call can block the main
        // thread while tearing down a large progressive download (e.g. 458 MB .mov).
        player = nil
        observedItem = nil
        preparedFilm = nil
        currentFilmId = nil
        stallRecoveryCount = 0
        playbackState = .idle
        currentTime = 0
        duration = 0
        isBuffering = false
        PlaybackLogger.log("cleanup COMPLETE")
    }

    private func resolvePlaybackURL(for film: Film, forceSignedRefresh: Bool) async throws -> URL {
        PlaybackLogger.log(
            "resolvePlaybackURL forceSignedRefresh=\(forceSignedRefresh)",
            filmId: film.id
        )
        if !forceSignedRefresh, let direct = film.directPlaybackURL {
            PlaybackLogger.log("resolvePlaybackURL using direct catalog URL (no signing)", filmId: film.id)
            return direct
        }
        if forceSignedRefresh {
            PlaybackLogger.log("resolvePlaybackURL invalidating signed URL cache", filmId: film.id)
            s3Service.invalidateCache(filmId: film.id)
        }
        PlaybackLogger.log("resolvePlaybackURL fetching signed URL via S3SignedURLService", filmId: film.id)
        return try await s3Service.fetchPlaybackURL(filmId: film.id)
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
            PlaybackLogger.log("AVAudioSession configured category=playback mode=moviePlayback", filmId: currentFilmId)
        } catch {
            PlaybackLogger.logError("AVAudioSession configuration FAILED", error: error, filmId: currentFilmId)
        }
    }

    private func waitForPlayerItemReady(_ item: AVPlayerItem, timeout: TimeInterval = 45) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        var lastLoggedStatus: AVPlayerItem.Status?
        var waitStarted = Date()
        var lastProgressLog = waitStarted
        while Date() < deadline {
            let status = item.status
            if status != lastLoggedStatus {
                PlaybackLogger.log(
                    "waitForPlayerItemReady status=\(PlaybackLogger.playerItemStatus(status)) elapsed=\(String(format: "%.1f", Date().timeIntervalSince(waitStarted)))s",
                    filmId: currentFilmId
                )
                lastLoggedStatus = status
            }
            switch status {
            case .readyToPlay:
                return
            case .failed:
                PlaybackLogger.logError("waitForPlayerItemReady item failed", error: item.error, filmId: currentFilmId)
                throw item.error ?? PlaybackError.streamUnavailable
            default:
                let now = Date()
                if now.timeIntervalSince(lastProgressLog) >= 5 {
                    lastProgressLog = now
                    PlaybackLogger.log(
                        "waitForPlayerItemReady still waiting status=\(PlaybackLogger.playerItemStatus(status)) isPlaybackLikelyToKeepUp=\(item.isPlaybackLikelyToKeepUp) isPlaybackBufferEmpty=\(item.isPlaybackBufferEmpty)",
                        filmId: currentFilmId
                    )
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        PlaybackLogger.log(
            "waitForPlayerItemReady TIMEOUT after \(timeout)s lastStatus=\(PlaybackLogger.playerItemStatus(item.status))",
            filmId: currentFilmId
        )
        throw PlaybackError.loadTimeout
    }

    private func removeItemObservers() {
        stallStatusObservation?.invalidate()
        stallStatusObservation = nil
        if let stalledNotificationToken {
            NotificationCenter.default.removeObserver(stalledNotificationToken)
        }
        stalledNotificationToken = nil
        bufferEmptyObservation?.invalidate()
        bufferEmptyObservation = nil
        bufferLikelyObservation?.invalidate()
        bufferLikelyObservation = nil
        timeControlStatusObservation?.invalidate()
        timeControlStatusObservation = nil
        playerRateObservation?.invalidate()
        playerRateObservation = nil
        if let failedToEndNotificationToken {
            NotificationCenter.default.removeObserver(failedToEndNotificationToken)
        }
        failedToEndNotificationToken = nil
    }
}

// MARK: - Playback asset builder

/// Keeps asset/item construction off the main actor for initial loading and recovery.
private enum StallRecoveryAssetBuilder {
    static func buildPlayerItem(for url: URL) async -> AVPlayerItem {
        await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url, options: [
                AVURLAssetPreferPreciseDurationAndTimingKey: false
            ])
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 30
            return item
        }.value
    }

    static func waitUntilReady(_ item: AVPlayerItem, timeout: TimeInterval, filmId: Int?) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        var lastLoggedStatus: AVPlayerItem.Status?
        let waitStarted = Date()
        while Date() < deadline {
            try Task.checkCancellation()
            let status = item.status
            if status != lastLoggedStatus {
                PlaybackLogger.log(
                    "stallRecovery waitUntilReady status=\(PlaybackLogger.playerItemStatus(status)) elapsed=\(String(format: "%.1f", Date().timeIntervalSince(waitStarted)))s",
                    filmId: filmId
                )
                lastLoggedStatus = status
            }
            switch status {
            case .readyToPlay:
                return
            case .failed:
                PlaybackLogger.logError("stallRecovery waitUntilReady item failed", error: item.error, filmId: filmId)
                throw item.error ?? PlaybackError.streamUnavailable
            default:
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        PlaybackLogger.log(
            "stallRecovery waitUntilReady TIMEOUT after \(timeout)s lastStatus=\(PlaybackLogger.playerItemStatus(item.status))",
            filmId: filmId
        )
        throw PlaybackError.loadTimeout
    }
}

// Keep invalid or end-of-film positions from producing an unplayable initial seek.
enum NativePlaybackResume {
    static func seekSeconds(saved: Int, duration: Double) -> Double? {
        guard saved > 10, duration.isNaN || duration > 0 else { return nil }
        let seconds = Double(saved)
        guard !duration.isFinite || seconds < duration else { return nil }
        return seconds
    }
}
