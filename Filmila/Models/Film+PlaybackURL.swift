import Foundation

enum PlaybackURLNormalizer {
    /// Only network HTTPS URLs can be handed to AVPlayer. In particular, a
    /// private catalog object key must never be converted into a fictitious host.
    static func url(from raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""), trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") { trimmed = "https:" + trimmed }
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host, host.contains("."),
              components.user == nil, components.password == nil,
              !host.hasSuffix("."), let url = components.url else { return nil }
        return url
    }

    /// Short-lived S3 and CloudFront signed query params must be refreshed.
    static func isExpiringSignedS3URL(_ url: URL) -> Bool {
        let queryNames = Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.map { $0.name.lowercased() } ?? [])
        let signingFields: Set<String> = [
            "x-amz-signature", "x-amz-algorithm", "x-amz-expires", "x-amz-credential",
            "signature", "key-pair-id", "policy", "expires"
        ]
        if !queryNames.isDisjoint(with: signingFields) { return true }
        guard let host = url.host?.lowercased() else { return false }
        return (host == "amazonaws.com" || host.hasSuffix(".amazonaws.com")) && url.query != nil
    }

    /// Private bucket object keys stored in video_url must be signed before playback.
    static func requiresPlaybackSigning(_ url: URL) -> Bool {
        if isExpiringSignedS3URL(url) { return true }
        guard let host = url.host?.lowercased() else { return true }
        return host == "amazonaws.com" || host.hasSuffix(".amazonaws.com")
    }
}

extension Film {
    /// Stable public stream URL (CDN/HLS manifest), not a private or expiring S3 object key.
    var directPlaybackURL: URL? {
        // Paid titles must pass the backend entitlement/signing boundary.
        guard isFree else { return nil }
        for candidate in [hlsUrl, videoUrl] {
            guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  let url = PlaybackURLNormalizer.url(from: raw),
                  !PlaybackURLNormalizer.requiresPlaybackSigning(url) else { continue }
            return url
        }
        return nil
    }
}
