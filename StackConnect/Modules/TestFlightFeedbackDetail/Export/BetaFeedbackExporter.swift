import Foundation

// MARK: - Errors

enum BetaFeedbackExportError: LocalizedError, Equatable {
    /// A screenshot feedback without any screenshot.
    case noScreenshots
    /// The screenshot to share is no longer part of the feedback.
    case screenshotNotFound
    /// Refetching the feedback (expired screenshot URLs) didn't return it any more.
    case feedbackNotFound
    /// A screenshot URL that can't be parsed.
    case invalidImageURL
    /// A screenshot couldn't be downloaded (HTTP status when there was one).
    case imageDownloadFailed(statusCode: Int?)

    var errorDescription: String? {
        switch self {
        case .noScreenshots:
            return String(localized: "This feedback has no screenshots to share.", comment: "TestFlight feedback share: error when a screenshot feedback has no screenshot.")
        case .screenshotNotFound, .feedbackNotFound:
            return String(localized: "This feedback is no longer available on App Store Connect.", comment: "TestFlight feedback share: error when the feedback or screenshot disappeared after a refresh.")
        case .invalidImageURL, .imageDownloadFailed:
            return String(localized: "The screenshot couldn't be downloaded.", comment: "TestFlight feedback share: error when downloading a screenshot failed.")
        }
    }
}

// MARK: - Result

/// A prepared feedback export: the file handed to the share sheet and the
/// folder to delete once the share sheet closes.
struct BetaFeedbackExport: Sendable {
    let fileURL: URL
    /// The per-export temp folder holding `fileURL`.
    let cleanupURL: URL
    /// The feedback as exported: refetched when its screenshot URLs expired.
    let feedback: BetaFeedbackModel
    /// The crash log written to `crashlog.crash` (crash feedback only).
    let crashLog: String?
}

/// A share request for the share sheet; its temp files are deleted by
/// `cleanUp()` when the share sheet goes away.
struct BetaFeedbackShareItem: Identifiable, Equatable {
    let id = UUID()
    let fileURL: URL
    let cleanupURL: URL

    init(fileURL: URL, cleanupURL: URL) {
        self.fileURL = fileURL
        self.cleanupURL = cleanupURL
    }

    init(_ export: BetaFeedbackExport) {
        self.init(fileURL: export.fileURL, cleanupURL: export.cleanupURL)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: cleanupURL)
    }
}

// MARK: - Exporter

/// Builds the shareable files of a TestFlight feedback, like App Store
/// Connect's web "Download":
///
/// - crash feedback → `CrashFeedback-<build>-<id>.zip` with
///   `crashlog.crash` and `feedback.json`;
/// - screenshot feedback → `ScreenshotFeedback-<build>-<id>.zip` with
///   `screenshot-1.jpg`, … and `feedback.json`;
/// - one screenshot → the image file itself.
///
/// Every export lives in its own folder under
/// `tmp/BetaFeedbackExport/<uuid>/`, deleted with `BetaFeedbackShareItem.cleanUp()`.
/// Screenshots whose signed URLs expired are refetched first.
struct BetaFeedbackExporter: Sendable {

    static let feedbackFileName = "feedback.json"
    static let crashLogFileName = "crashlog.crash"
    static let rootFolderName = "BetaFeedbackExport"

    private let imageLoader: any FeedbackImageLoading
    private let rootDirectory: URL

    init(
        imageLoader: any FeedbackImageLoading = PlainFeedbackImageLoader(),
        rootDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(BetaFeedbackExporter.rootFolderName, isDirectory: true)
    ) {
        self.imageLoader = imageLoader
        self.rootDirectory = rootDirectory
    }

    // MARK: Crash

    /// Zips the crash log and `feedback.json`. `crashLog` `nil` means it
    /// wasn't loaded yet: it is fetched first. A feedback without a crash
    /// log exports `feedback.json` only.
    func exportCrash(
        _ feedback: BetaFeedbackModel,
        crashLog: String?,
        connection: any AppleBetaFeedbackConnecting
    ) async throws -> BetaFeedbackExport {
        let log: String?
        if let crashLog {
            log = crashLog
        } else {
            log = try await connection.fetchCrashLog(feedbackId: feedback.id)
        }

        var files = [Self.feedbackFileName: try Self.feedbackJSON(feedback)]
        if let log, !log.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            files[Self.crashLogFileName] = Data(log.utf8)
        }
        let (zip, folder) = try await makeZip(named: Self.archiveName(for: feedback), files: files)
        return BetaFeedbackExport(fileURL: zip, cleanupURL: folder, feedback: feedback, crashLog: log ?? "")
    }

    // MARK: Screenshots

    /// Zips every screenshot (`screenshot-<n>.<ext>`) and `feedback.json`.
    func exportScreenshots(
        _ feedback: BetaFeedbackModel,
        appId: String,
        connection: any AppleBetaFeedbackConnecting,
        now: Date = Date()
    ) async throws -> BetaFeedbackExport {
        let fresh = try await refreshedIfExpired(feedback, appId: appId, connection: connection, now: now)
        guard !fresh.screenshots.isEmpty else { throw BetaFeedbackExportError.noScreenshots }

        var files: [String: Data] = [:]
        var entries: [FeedbackDocument.Screenshot] = []
        for (index, screenshot) in fresh.screenshots.enumerated() {
            let (image, url) = try await loadImage(screenshot)
            let name = "screenshot-\(index + 1).\(image.fileExtension(url: url))"
            files[name] = image.data
            entries.append(FeedbackDocument.Screenshot(fileName: name, width: screenshot.width, height: screenshot.height))
        }
        files[Self.feedbackFileName] = try Self.feedbackJSON(fresh, screenshots: entries)

        let (zip, folder) = try await makeZip(named: Self.archiveName(for: fresh), files: files)
        return BetaFeedbackExport(fileURL: zip, cleanupURL: folder, feedback: fresh, crashLog: nil)
    }

    /// The screenshot at `index` as an image file
    /// (`ScreenshotFeedback-<build>-<id>-<n>.<ext>`).
    func exportScreenshot(
        at index: Int,
        of feedback: BetaFeedbackModel,
        appId: String,
        connection: any AppleBetaFeedbackConnecting,
        now: Date = Date()
    ) async throws -> BetaFeedbackExport {
        let fresh = try await refreshedIfExpired(feedback, appId: appId, connection: connection, now: now)
        guard fresh.screenshots.indices.contains(index) else { throw BetaFeedbackExportError.screenshotNotFound }

        let (image, url) = try await loadImage(fresh.screenshots[index])
        let name = "\(Self.archiveName(for: fresh))-\(index + 1).\(image.fileExtension(url: url))"
        let folder = rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent(name)
        let data = image.data
        do {
            try await Task.detached {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            }.value
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return BetaFeedbackExport(fileURL: file, cleanupURL: folder, feedback: fresh, crashLog: nil)
    }

    // MARK: Naming

    /// `CrashFeedback-1232-AbC12345` / `ScreenshotFeedback-1232-AbC12345`:
    /// the kind, the build number and the first characters of the id (the
    /// creation date when the id has no usable character).
    static func archiveName(for feedback: BetaFeedbackModel) -> String {
        let prefix = feedback.kind == .crash ? "CrashFeedback" : "ScreenshotFeedback"
        let build = feedback.buildNumber.map(sanitize).flatMap { $0.isEmpty ? nil : $0 }
        let shortId = String(sanitize(feedback.id).filter { $0 != "-" }.prefix(8))
        let suffix = shortId.isEmpty ? feedback.createdDate.map(dateStamp) : shortId
        return [prefix, build, suffix].compactMap { $0 }.joined(separator: "-")
    }

    private static func sanitize(_ text: String) -> String {
        String(text.map { $0.isLetter || $0.isNumber || $0 == "." ? $0 : "-" })
    }

    private static func dateStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    // MARK: feedback.json

    /// `feedback.json`: the submission's metadata with App Store Connect's
    /// attribute names (`betaFeedbackCrashSubmissions` /
    /// `betaFeedbackScreenshotSubmissions`), plus the tester and build
    /// relationships; pretty printed, keys sorted, dates in ISO 8601.
    static func feedbackJSON(
        _ feedback: BetaFeedbackModel,
        screenshots: [FeedbackDocument.Screenshot]? = nil
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(FeedbackDocument(feedback, screenshots: screenshots))
    }

    /// The content of `feedback.json`. Absent values are left out.
    struct FeedbackDocument: Encodable, Equatable {

        struct Tester: Encodable, Equatable {
            let firstName: String?
            let lastName: String?
            let email: String?
        }

        struct Build: Encodable, Equatable {
            let id: String?
            /// The build number, App Store Connect's `builds.version`.
            let version: String?
            let bundleId: String?
            let uploadedDate: Date?
        }

        struct Screenshot: Encodable, Equatable {
            let fileName: String
            let width: Int?
            let height: Int?
        }

        let id: String
        let type: String
        let createdDate: Date?
        let comment: String?
        let email: String?
        let tester: Tester
        let build: Build
        let buildBundleId: String?
        let deviceModel: String?
        let osVersion: String?
        let deviceFamily: String?
        let devicePlatform: String?
        let appPlatform: String?
        let locale: String?
        let timeZone: String?
        let architecture: String?
        let connectionType: String?
        let pairedAppleWatch: String?
        let batteryPercentage: Int?
        let appUptimeInMilliseconds: Int64?
        let diskBytesAvailable: Int64?
        let diskBytesTotal: Int64?
        let screenWidthInPoints: Int?
        let screenHeightInPoints: Int?
        let screenshots: [Screenshot]?

        init(_ feedback: BetaFeedbackModel, screenshots: [Screenshot]?) {
            id = feedback.id
            type = feedback.kind == .crash ? "betaFeedbackCrashSubmissions" : "betaFeedbackScreenshotSubmissions"
            createdDate = feedback.createdDate
            comment = feedback.comment
            email = feedback.email
            tester = Tester(firstName: feedback.testerFirstName, lastName: feedback.testerLastName, email: feedback.email)
            build = Build(id: feedback.buildId, version: feedback.buildNumber, bundleId: feedback.buildBundleId, uploadedDate: feedback.buildUploadedDate)
            buildBundleId = feedback.buildBundleId
            deviceModel = feedback.deviceModel
            osVersion = feedback.osVersion
            deviceFamily = feedback.deviceFamily
            devicePlatform = feedback.devicePlatform
            appPlatform = feedback.appPlatform
            locale = feedback.locale
            timeZone = feedback.timeZone
            architecture = feedback.architecture
            connectionType = feedback.connectionType
            pairedAppleWatch = feedback.pairedAppleWatch
            batteryPercentage = feedback.batteryPercentage
            appUptimeInMilliseconds = feedback.appUptimeInMilliseconds
            diskBytesAvailable = feedback.diskBytesAvailable
            diskBytesTotal = feedback.diskBytesTotal
            screenWidthInPoints = feedback.screenWidthInPoints
            screenHeightInPoints = feedback.screenHeightInPoints
            self.screenshots = screenshots
        }
    }

    // MARK: Private

    /// The feedback with fresh screenshot URLs when any expired: refetched
    /// from App Store Connect (the signed URLs only come with the feedback).
    private func refreshedIfExpired(
        _ feedback: BetaFeedbackModel,
        appId: String,
        connection: any AppleBetaFeedbackConnecting,
        now: Date
    ) async throws -> BetaFeedbackModel {
        guard feedback.hasExpiredScreenshots(now: now) else { return feedback }
        let items = try await connection.fetchBetaFeedback(
            kind: .screenshot,
            appId: appId,
            limit: TestFlightFeedbackViewModel.fetchLimit
        )
        guard let fresh = items.first(where: { $0.id == feedback.id }) else {
            throw BetaFeedbackExportError.feedbackNotFound
        }
        Log.print.info("[BetaFeedbackExport] Refetched expired screenshots of \(feedback.id)")
        return fresh
    }

    private func loadImage(_ screenshot: BetaFeedbackScreenshotModel) async throws -> (FeedbackImage, URL) {
        guard let url = URL(string: screenshot.url) else { throw BetaFeedbackExportError.invalidImageURL }
        return (try await imageLoader.loadImage(from: url), url)
    }

    /// Writes `files` into `<root>/<uuid>/<name>/`, zips that folder with
    /// `FileArchiver` (off the main actor) into `<root>/<uuid>/<name>.zip`
    /// and drops the unzipped copy. Returns the zip and its `<uuid>` folder.
    private func makeZip(named name: String, files: [String: Data]) async throws -> (zip: URL, folder: URL) {
        let folder = rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            let zip = try await Task.detached {
                let fileManager = FileManager.default
                let workDir = folder.appendingPathComponent(name, isDirectory: true)
                try fileManager.createDirectory(at: workDir, withIntermediateDirectories: true)
                for (fileName, data) in files {
                    try data.write(to: workDir.appendingPathComponent(fileName), options: .atomic)
                }
                let archived = try FileArchiver.zipDirectory(workDir)
                let destination = folder.appendingPathComponent("\(name).zip")
                try fileManager.moveItem(at: archived, to: destination)
                try? fileManager.removeItem(at: workDir)
                return destination
            }.value
            return (zip, folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}
