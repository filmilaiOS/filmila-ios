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

    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.removeAll() }
    }

    deinit {
        if let memoryWarningObserver { NotificationCenter.default.removeObserver(memoryWarningObserver) }
    }

    private func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        cache.removeAllObjects()
    }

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
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config)
    }()
}

// Share in-flight work for identical renditions. Decode away from the UI actor.
actor FilmImageLoader {
    static let shared = FilmImageLoader()
    private struct Pending {
        let generation: UUID
        let task: Task<UIImage, Error>
        var consumers: Set<UUID>
    }
    private var pending: [String: Pending] = [:]

    func image(url: URL, pixels: Int) async throws -> UIImage {
        try Task.checkCancellation()
        let key = "\(pixels):\(url.absoluteString)"
        if let cached = FilmilaImageMemoryCache.shared.image(forKey: key) { return cached }
        let consumer = UUID()
        let entry: Pending
        if var existing = pending[key] {
            existing.consumers.insert(consumer)
            pending[key] = existing
            entry = existing
        } else {
            let task = makeTask(url: url, pixels: pixels, key: key)
            entry = Pending(generation: UUID(), task: task, consumers: [consumer])
            pending[key] = entry
        }
        let generation = entry.generation
        defer { release(key: key, generation: generation, consumer: consumer) }
        return try await withTaskCancellationHandler(operation: {
            let result = try await entry.task.value
            try Task.checkCancellation()
            return result
        }, onCancel: {
            Task { await self.release(key: key, generation: generation, consumer: consumer) }
        })
    }

    // A disappearing card relinquishes its own interest; other visible cards
    // continue to share the same download. Do not cancel a newer generation.
    private func release(key: String, generation: UUID, consumer: UUID) {
        guard var entry = pending[key], entry.generation == generation,
              entry.consumers.remove(consumer) != nil else { return }
        if entry.consumers.isEmpty {
            pending[key] = nil
            entry.task.cancel()
        } else {
            pending[key] = entry
        }
    }

    private func makeTask(url: URL, pixels: Int, key: String) -> Task<UIImage, Error> {
        Task<UIImage, Error> {
            try Task.checkCancellation()
            let (data, response) = try await FilmilaImageURLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                throw URLError(.badServerResponse)
            }
            try Task.checkCancellation()
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw URLError(.cannotDecodeContentData)
            }
            try Task.checkCancellation()
            let image = UIImage(cgImage: thumbnail)
            FilmilaImageMemoryCache.shared.insert(image, forKey: key)
            return image
        }
    }
}

// MARK: - View

struct CachedAsyncImage: View {
    /// Remote image URL string (`http` / `https` only).
    let url: String?
    var contentMode: ContentMode = .fill
    var placeholderSymbol = "film.fill"
    var cinematicArtwork = false
    var onArtworkTone: ((Color) -> Void)? = nil

    @Environment(\.displayScale) private var scale
    @State private var loadedImage: UIImage?
    @State private var loadedURL: String?
    @State private var loadedPixelSize = 0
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

    private var currentImage: UIImage? {
        loadedURL == normalizedURLString ? loadedImage : nil
    }

    private var showShimmer: Bool {
        remoteURL != nil && currentImage == nil && !didFail
    }

    var body: some View {
        GeometryReader { geo in
            let target = max(geo.size.width, geo.size.height) * scale
            let pixels = target <= 192 ? 256 : (target <= 640 ? 768 : 2048)
            // Reuse an already decoded rendition synchronously when navigating back.
            let cachedImage = normalizedURLString.flatMap { FilmilaImageMemoryCache.shared.image(forKey: "\(pixels):\($0)") }
            ZStack {
                if let displayedImage = currentImage ?? cachedImage {
                    if cinematicArtwork, displayedImage.size.height > displayedImage.size.width {
                        ZStack {
                            Image(uiImage: displayedImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                                .blur(radius: 24)
                                .opacity(0.42)
                            Image(uiImage: displayedImage)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                        }
                        .clipped()
                    } else {
                        Image(uiImage: displayedImage)
                            .resizable()
                            .aspectRatio(contentMode: contentMode)
                    }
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
            Image(systemName: placeholderSymbol)
                .font(.filmilaIconPlaceholder)
                .foregroundStyle(FilmilaColors.textSecondary.opacity(0.4))
        }
    }

    @MainActor
    private func loadIfNeeded(pixels: Int) async {
        let requestedURL = normalizedURLString
        if loadedURL != requestedURL {
            loadedImage = nil
            loadedPixelSize = 0
            loadedURL = requestedURL
        }
        didFail = false
        guard let remoteURL else { return }
        // Keep an already displayed rendition during size changes.
        if loadedImage != nil, loadedPixelSize >= pixels { return }
        do {
            let image = try await FilmImageLoader.shared.image(url: remoteURL, pixels: pixels)
            try Task.checkCancellation()
            loadedImage = image
            loadedPixelSize = pixels
            if let onArtworkTone { onArtworkTone(FilmilaCinematic.artworkTone(image)) }
        } catch {
            if !Task.isCancelled && loadedImage == nil { didFail = true }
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
