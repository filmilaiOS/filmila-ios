import Foundation

protocol S3SignedURLServiceProtocol: AnyObject {
    func fetchPlaybackURL(filmId: Int) async throws -> URL
    func invalidateCache(filmId: Int)
}

private struct SignedPlaybackURLResponse: Decodable {
    let url: String?
    let playbackUrl: String?
    let signedUrl: String?
    let signedURL: String?

    var resolvedURLString: String? {
        for candidate in [url, playbackUrl, signedUrl, signedURL] {
            guard let candidate, !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            return candidate
        }
        return nil
    }
}

final class S3SignedURLService: S3SignedURLServiceProtocol {
    /// Caps auth + network + decode for each signing endpoint attempt.
    private static let signingRequestTimeout: TimeInterval = 20

    // Never share a protected URL across playback sessions or account changes.
    func invalidateCache(filmId: Int) {}

    /// Requests a time-limited signed playback URL from the Filmila backend (`GET /api/presign-upload?filmId=`).
    /// The catalog `video_url` is a private S3 object key; this endpoint returns a presigned GET URL for AVPlayer.
    /// presigned-playback fallback removed — that route is not deployed on production.
    func fetchPlaybackURL(filmId: Int) async throws -> URL {
        let endpoint = Endpoint.presignUpload(filmId: filmId)
        let diagnosticsTag = "S3SignedURL[presign-upload]"
        do {
            let response: SignedPlaybackURLResponse = try await APIClient.shared.request(
                endpoint,
                timeout: Self.signingRequestTimeout,
                diagnosticsTag: diagnosticsTag
            )

            PlaybackLogger.log("APIClient.request RETURNED endpoint=presign-upload", filmId: filmId)
            guard let raw = response.resolvedURLString else {
                PlaybackLogger.log("API response missing URL fields endpoint=presign-upload", filmId: filmId)
                throw NetworkError.unknown
            }
            guard let url = PlaybackURLNormalizer.url(from: raw) else {
                PlaybackLogger.log(
                    "API response URL failed normalization endpoint=presign-upload",
                    filmId: filmId
                )
                throw NetworkError.unknown
            }
            try Task.checkCancellation()
            PlaybackLogger.log(
                "resolved signed URL endpoint=presign-upload url=\(PlaybackLogger.redactedURL(url))",
                filmId: filmId
            )
            return url
        } catch NetworkError.timeout {
            PlaybackLogger.log(
                "signing request TIMED OUT endpoint=presign-upload",
                filmId: filmId
            )
            throw PlaybackError.signingTimeout
        } catch NetworkError.unauthorized {
            PlaybackLogger.log("API request UNAUTHORIZED endpoint=presign-upload", filmId: filmId)
            throw PlaybackError.signInRequired
        } catch is CancellationError {
            PlaybackLogger.log(
                "signing request CANCELLED (likely timeout) endpoint=presign-upload",
                filmId: filmId
            )
            throw PlaybackError.signingTimeout
        } catch let urlError as URLError where urlError.code == .timedOut {
            PlaybackLogger.logError(
                "signing request URLSession TIMED OUT endpoint=presign-upload",
                error: urlError,
                filmId: filmId
            )
            throw PlaybackError.signingTimeout
        } catch {
            PlaybackLogger.logError(
                "API request FAILED endpoint=presign-upload",
                error: error,
                filmId: filmId
            )
            throw error
        }
    }
}
