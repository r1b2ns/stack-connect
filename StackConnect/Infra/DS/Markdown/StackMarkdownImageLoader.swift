import SwiftUI
import UIKit

/// Loads and caches the images of rendered Markdown: absolute addresses
/// over `URLSession` (cached by `URLCache` too), repository files through
/// `repositoryData` (the host's API, so private repositories work). One
/// load per source at a time; decoded images kept in memory (`NSCache`).
final class StackMarkdownImageLoader: @unchecked Sendable {

    typealias RepositoryData = @Sendable (String) async throws -> Data

    /// Images over this aren't decoded (8 MB).
    static let maxBytes = 8 * 1_024 * 1_024

    /// Remote images only (text outside a repository).
    static let shared = StackMarkdownImageLoader()

    private let session: URLSession
    private let repositoryData: RepositoryData?
    /// Repository files are cached per loader (one repository and ref);
    /// remote ones in the shared cache.
    private let cache: NSCache<NSString, UIImage>
    private let lock = NSLock()
    private var inFlight: [StackMarkdownImageSource: Task<UIImage?, Never>] = [:]

    private static let remoteCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1_024 * 1_024
        return cache
    }()

    init(session: URLSession = .shared, repositoryData: RepositoryData? = nil) {
        self.session = session
        self.repositoryData = repositoryData
        if repositoryData == nil {
            cache = Self.remoteCache
        } else {
            cache = NSCache()
            cache.totalCostLimit = 48 * 1_024 * 1_024
        }
    }

    /// The image already loaded, if any (no work).
    func cachedImage(for source: StackMarkdownImageSource) -> UIImage? {
        cache.object(forKey: Self.key(source))
    }

    /// The image, loaded once; `nil` when it can't be (offline, not an
    /// image UIKit decodes, e.g. an SVG, too large).
    func image(for source: StackMarkdownImageSource) async -> UIImage? {
        if let cached = cachedImage(for: source) { return cached }
        let task: Task<UIImage?, Never> = lock.withLock {
            if let running = inFlight[source] { return running }
            let task = Task { [weak self] () -> UIImage? in
                guard let self else { return nil }
                return await self.load(source)
            }
            inFlight[source] = task
            return task
        }
        let image = await task.value
        lock.withLock { inFlight[source] = nil }
        return image
    }

    private func load(_ source: StackMarkdownImageSource) async -> UIImage? {
        let data: Data?
        switch source {
        case .remote(let url):
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            data = try? await session.data(for: request).0
        case .repository(let path):
            data = try? await repositoryData?(path)
        }
        guard let data, data.count <= Self.maxBytes, let image = UIImage(data: data) else {
            if case .remote(let url) = source {
                Log.print.info("[Markdown] Image not shown: \(url.host() ?? "?", privacy: .public)")
            }
            return nil
        }
        cache.setObject(image, forKey: Self.key(source), cost: data.count)
        return image
    }

    private static func key(_ source: StackMarkdownImageSource) -> NSString {
        switch source {
        case .remote(let url):          return "remote:\(url.absoluteString)" as NSString
        case .repository(let path):     return "repository:\(path)" as NSString
        }
    }
}

// MARK: - Environment

private struct StackMarkdownImageLoaderKey: EnvironmentKey {
    static let defaultValue = StackMarkdownImageLoader.shared
}

extension EnvironmentValues {
    /// Where rendered Markdown loads its images (`StackMarkdownView`).
    var stackMarkdownImageLoader: StackMarkdownImageLoader {
        get { self[StackMarkdownImageLoaderKey.self] }
        set { self[StackMarkdownImageLoaderKey.self] = newValue }
    }
}
