import AVFoundation
import Foundation
import OSLog

/// Diagnostic logging for the video playback pipeline. Filter Xcode console with `FilmilaPlayback`.
enum PlaybackLogger {
    private static let prefix = "[FilmilaPlayback]"

    private static let logger = Logger(subsystem: "com.filmila.app", category: "Playback")

    static func log(_ message: @autoclosure () -> String, filmId: Int? = nil) {
#if DEBUG
        print("\(prefix) \(message())")
#endif
    }

    static func logError(_ message: String, error: Error?, filmId: Int? = nil) {
        log(message)
        logNSError(context: message, error: error, filmId: filmId)
    }

    static func logNSError(context: String, error: Error?, filmId: Int? = nil) {
        guard let error else { return }
        let code = (error as NSError).code
        logger.error("Playback failure, code \(code, privacy: .public)")
    }

    static func playerItemStatus(_ status: AVPlayerItem.Status) -> String {
        switch status {
        case .unknown: return "unknown"
        case .readyToPlay: return "readyToPlay"
        case .failed: return "failed"
        @unknown default: return "unknown(\(status.rawValue))"
        }
    }

    static func timeControlStatus(_ status: AVPlayer.TimeControlStatus) -> String {
        switch status {
        case .paused: return "paused"
        case .waitingToPlayAtSpecifiedRate: return "waitingToPlayAtSpecifiedRate"
        case .playing: return "playing"
        @unknown default: return "unknown(\(status.rawValue))"
        }
    }

    static func waitingReason(_ reason: AVPlayer.WaitingReason?) -> String {
        reason?.rawValue ?? "nil"
    }

    static func redactedURL(_ url: URL) -> String {
        "<redacted>"
    }
}
