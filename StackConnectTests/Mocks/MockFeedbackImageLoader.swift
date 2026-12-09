import Foundation
@testable import StackConnect

/// In-memory `FeedbackImageLoading`: answers each URL with `images[url]`,
/// else `defaultImage`, or throws `error`; records every requested URL.
final class MockFeedbackImageLoader: FeedbackImageLoading, @unchecked Sendable {

    /// Images by URL string.
    var images: [String: FeedbackImage] = [:]
    var defaultImage = FeedbackImage(data: Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02]), mimeType: "image/jpeg")
    /// Thrown by `loadImage` when set.
    var error: Error?

    private let lock = NSLock()
    private var _requestedURLs: [String] = []

    var requestedURLs: [String] { lock.withLock { _requestedURLs } }

    func loadImage(from url: URL) async throws -> FeedbackImage {
        lock.withLock { _requestedURLs.append(url.absoluteString) }
        if let error { throw error }
        return images[url.absoluteString] ?? defaultImage
    }
}
