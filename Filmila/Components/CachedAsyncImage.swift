import SwiftUI
import UIKit
import ImageIO

// MARK: - Memory cache (serialized access around NSCache for explicit thread safety)

final class FilmilaImageMemoryCache: @unchecked Sendable {
    static let shared = FilmilaImageMemoryCache()

    private let lock = NSLock()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 100
        c.totalCostLimit = 50 * 1024 * 1024
        return c
    }()

    private init() {}

    func image(forKey key: String) -> UIImage? {
        lock.lock()
        defer { lock.unlock() }
        return cache.object(forKey: key as NSString)
    }

    func insert(_ image: UIImage, forKey key: String) {
        let cost = Self.estimatedByteCost(for: image)
        lock.lock()
        defer { lock.unlock() }
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    private static func estimatedByteCost(for image: UIImage) -> Int {
        if let cg = image.cgImage {
            return cg.bytesPerRow * cg.height
        }
        let w = Int(image.size.width * image.scale)
        let h = Int(image.size.height * image.scale)
        return max(1, w * h * 4)
    }
}

// MARK: - URLSession + on-disk URLCache (persists between launches)

enum FilmilaImageURLSession {
    static let shared: URLSession = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        let diskDir = caches[0].appendingPathComponent("FilmilaImageURLCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)

        let urlCache = URLCache(
            memoryCapacity: 12 * 1024 * 1024,
            diskCapacity: 80 * 1024 * 1024,
            directory: diskDir
        )
        let config = URLSessionConfiguration.default
        config.urlCache = urlCache
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()
}

// Share in-flight work for identical renditions. Decode away from the UI actor.
actor FilmImageLoader {
    static let shared = FilmImageLoader()
    private var pending: [String: Task<UIImage, Error>] = [:]

    func image(url: URL, pixels: Int) async throws -> UIImage {
        let key = "\(pixels):\(url.absoluteString)"
        if let cached = FilmilaImageMemoryCache.shared.image(forKey: key) { return cached }
        if let task = pending[key] { return try await task.value }
        let task = Task<UIImage, Error> {
            let (data, response) = try await FilmilaImageURLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                throw URLError(.badServerResponse)
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw URLError(.cannotDecodeContentData)
            }
            let image = UIImage(cgImage: thumbnail)
            FilmilaImageMemoryCache.shared.insert(image, forKey: key)
            return image
        }
        pending[key] = task
        defer { pending[key] = nil }
        return try await task.value
    }
}

// MARK: - View

struct CachedAsyncImage: View {
    /// Remote image URL string (`http` / `https` only).
    let url: String?
    var contentMode: ContentMode = .fill

    @Environment(\.displayScale) private var scale
    @State private var loadedImage: UIImage?
    @State private var didFail = false

    private var normalizedURLString: String? {
        guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private var remoteURL: URL? {
        guard let normalizedURLString,
              let u = URL(string: normalizedURLString),
              let scheme = u.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }
        return u
    }

    private var showPlaceholder: Bool {
        normalizedURLString == nil || remoteURL == nil || didFail
    }

    private var showShimmer: Bool {
        remoteURL != nil && loadedImage == nil && !didFail
    }

    var body: some View {
        GeometryReader { geo in
            let target = max(geo.size.width, geo.size.height) * scale
            let pixels = target <= 192 ? 256 : (target <= 640 ? 768 : 2048)
            ZStack {
                if let loadedImage {
                    Image(uiImage: loadedImage)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                } else if showPlaceholder {
                    placeholder
                } else if showShimmer {
                    LoadingShimmer(width: geo.size.width, height: geo.size.height, cornerRadius: 0)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .task(id: "\(pixels):\(normalizedURLString ?? "")") {
                await loadIfNeeded(pixels: pixels)
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            FilmilaColors.surface
            Image(systemName: "film.fill")
                .font(.filmilaIconPlaceholder)
                .foregroundStyle(FilmilaColors.textSecondary.opacity(0.4))
        }
    }

    @MainActor
    private func loadIfNeeded(pixels: Int) async {
        loadedImage = nil
        didFail = false
        guard let remoteURL else { return }
        do {
            let image = try await FilmImageLoader.shared.image(url: remoteURL, pixels: pixels)
            try Task.checkCancellation()
            loadedImage = image
        } catch {
            if !Task.isCancelled { didFail = true }
        }
    }
}

#if DEBUG
#Preview {
    CachedAsyncImage(url: "https://picsum.photos/400/600")
        .frame(width: 120, height: 180)
        .clipped()
}
#endif
