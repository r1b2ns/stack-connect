import Foundation

// MARK: - Image

/// The bytes of a feedback screenshot and the MIME type its server sent.
struct FeedbackImage: Equatable, Sendable {
    let data: Data
    let mimeType: String?

    /// The file extension for these bytes: from the MIME type, else from
    /// `url`'s path, else `jpg` (what App Store Connect serves).
    func fileExtension(url: URL?) -> String {
        Self.fileExtension(mimeType: mimeType, url: url)
    }

    private static let extensionsByMimeType: [String: String] = [
        "image/jpeg": "jpg",
        "image/jpg": "jpg",
        "image/pjpeg": "jpg",
        "image/png": "png",
        "image/heic": "heic",
        "image/heif": "heif",
        "image/gif": "gif",
        "image/webp": "webp",
        "image/tiff": "tiff"
    ]

    static func fileExtension(mimeType: String?, url: URL?) -> String {
        if let mimeType,
           let ext = extensionsByMimeType[mimeType.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""] {
            return ext
        }
        if let pathExtension = url?.pathExtension.lowercased(), !pathExtension.isEmpty {
            if pathExtension == "jpeg" { return "jpg" }
            if Set(extensionsByMimeType.values).contains(pathExtension) { return pathExtension }
        }
        return "jpg"
    }
}

// MARK: - Loading

/// Loads a TestFlight feedback screenshot from its pre-signed URL. Injected
/// into `BetaFeedbackExporter` so tests never touch the network.
protocol FeedbackImageLoading: Sendable {
    func loadImage(from url: URL) async throws -> FeedbackImage
}

/// Loads screenshots as plain URLs: an ephemeral session that never sends
/// cookies, cached credentials or the account's keys (the URLs are signed
/// on their own). In fake data mode the placeholder is rendered locally,
/// without any network.
struct PlainFeedbackImageLoader: FeedbackImageLoading {

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    func loadImage(from url: URL) async throws -> FeedbackImage {
        #if DEBUG
        if FakeDataMode.current.isEnabled {
            guard let png = FakeMedia.pngData(for: url) else {
                throw BetaFeedbackExportError.imageDownloadFailed(statusCode: nil)
            }
            return FeedbackImage(data: png, mimeType: "image/png")
        }
        #endif

        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        let tagged = NetworkAuditRequestTag.tagged(
            request,
            origin: String(localized: "TestFlight feedback · share", comment: "Network audit origin: downloading TestFlight feedback screenshots to share them."),
            purpose: String(localized: "Download the feedback screenshots to share them", comment: "Network audit purpose: TestFlight feedback screenshot download.")
        )
        let (data, response) = try await Self.session.data(for: tagged)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw BetaFeedbackExportError.imageDownloadFailed(statusCode: http.statusCode)
        }
        guard !data.isEmpty else {
            throw BetaFeedbackExportError.imageDownloadFailed(statusCode: nil)
        }
        return FeedbackImage(data: data, mimeType: response.mimeType)
    }
}
