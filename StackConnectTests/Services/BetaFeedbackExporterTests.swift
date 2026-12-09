import XCTest
@testable import StackConnect

/// The TestFlight feedback export, like App Store Connect's web "Download":
/// crash → `crashlog.crash` + `feedback.json`, screenshots → images +
/// `feedback.json`, zipped; one screenshot → the image file.
@MainActor
final class BetaFeedbackExporterTests: XCTestCase {

    private var root: URL!
    private var loader: MockFeedbackImageLoader!
    private var connection: MockAppleBetaFeedbackConnection!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BetaFeedbackExporterTests-\(UUID().uuidString)", isDirectory: true)
        loader = MockFeedbackImageLoader()
        connection = MockAppleBetaFeedbackConnection()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        root = nil
        loader = nil
        connection = nil
        try await super.tearDown()
    }

    private func makeSUT() -> BetaFeedbackExporter {
        BetaFeedbackExporter(imageLoader: loader, rootDirectory: root)
    }

    private func screenshot(_ name: String, expiresIn seconds: TimeInterval = 3_600) -> BetaFeedbackScreenshotModel {
        BetaFeedbackScreenshotModel(
            url: "https://example.com/\(name)",
            width: 1179,
            height: 2556,
            expirationDate: now.addingTimeInterval(seconds)
        )
    }

    /// The file names stored in a zip: they sit uncompressed in its headers.
    private func zipContains(_ zip: URL, _ fileName: String) throws -> Bool {
        let data = try Data(contentsOf: zip)
        return data.range(of: Data(fileName.utf8)) != nil
    }

    private func assertIsZip(_ url: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(url.pathExtension, "zip", file: file, line: line)
        let data = try Data(contentsOf: url)
        XCTAssertEqual(Array(data.prefix(2)), [0x50, 0x4B], "PK signature", file: file, line: line)
    }

    private func json(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Naming

    func testArchiveNameHasKindBuildAndShortId() {
        XCTAssertEqual(BetaFeedbackExporter.archiveName(for: .stub(id: "AbCdEf123456789", buildNumber: "1232")), "CrashFeedback-1232-AbCdEf12")
        XCTAssertEqual(BetaFeedbackExporter.archiveName(for: .stub(id: "x1", kind: .screenshot, buildNumber: nil)), "ScreenshotFeedback-x1")
    }

    func testFileExtensionComesFromTheMimeTypeThenTheURL() {
        XCTAssertEqual(FeedbackImage.fileExtension(mimeType: "image/png", url: URL(string: "https://e.com/a.jpg")), "png")
        XCTAssertEqual(FeedbackImage.fileExtension(mimeType: "image/jpeg; charset=binary", url: nil), "jpg")
        XCTAssertEqual(FeedbackImage.fileExtension(mimeType: "application/octet-stream", url: URL(string: "https://e.com/a.HEIC")), "heic")
        XCTAssertEqual(FeedbackImage.fileExtension(mimeType: nil, url: URL(string: "https://e.com/a.jpeg")), "jpg")
        XCTAssertEqual(FeedbackImage.fileExtension(mimeType: nil, url: URL(string: "https://e.com/signed?x=1")), "jpg")
    }

    // MARK: - feedback.json

    func testFeedbackJSONMirrorsAppStoreConnectAttributes() throws {
        let data = try BetaFeedbackExporter.feedbackJSON(.stub(id: "c1", comment: "Boom"))
        let object = try json(data)

        XCTAssertEqual(object["id"] as? String, "c1")
        XCTAssertEqual(object["type"] as? String, "betaFeedbackCrashSubmissions")
        XCTAssertEqual(object["createdDate"] as? String, "2027-01-15T08:00:00Z")
        XCTAssertEqual(object["comment"] as? String, "Boom")
        XCTAssertEqual(object["email"] as? String, "maya@example.com")
        XCTAssertEqual(object["buildBundleId"] as? String, "com.example.app")
        XCTAssertEqual(object["deviceModel"] as? String, "iPhone 16")
        XCTAssertEqual(object["osVersion"] as? String, "26.1")
        XCTAssertEqual(object["deviceFamily"] as? String, "IPHONE")
        XCTAssertEqual(object["devicePlatform"] as? String, "IOS")
        XCTAssertEqual(object["appPlatform"] as? String, "IOS")
        XCTAssertEqual(object["locale"] as? String, "en_US")
        XCTAssertEqual(object["timeZone"] as? String, "Europe/Berlin")
        XCTAssertEqual(object["architecture"] as? String, "arm64e")
        XCTAssertEqual(object["connectionType"] as? String, "WIFI")
        XCTAssertEqual(object["batteryPercentage"] as? Int, 80)
        XCTAssertEqual(object["appUptimeInMilliseconds"] as? Int, 120_000)
        XCTAssertEqual(object["diskBytesAvailable"] as? Int, 50_000_000_000)
        XCTAssertEqual(object["diskBytesTotal"] as? Int, 128_000_000_000)
        XCTAssertEqual(object["screenWidthInPoints"] as? Int, 393)
        XCTAssertEqual(object["screenHeightInPoints"] as? Int, 852)
        XCTAssertNil(object["pairedAppleWatch"], "absent values are left out")
        XCTAssertNil(object["screenshots"])

        let tester = try XCTUnwrap(object["tester"] as? [String: Any])
        XCTAssertEqual(tester["firstName"] as? String, "Maya")
        XCTAssertEqual(tester["lastName"] as? String, "Lindqvist")
        XCTAssertEqual(tester["email"] as? String, "maya@example.com")

        let build = try XCTUnwrap(object["build"] as? [String: Any])
        XCTAssertEqual(build["id"] as? String, "build-1232")
        XCTAssertEqual(build["version"] as? String, "1232")
        XCTAssertEqual(build["bundleId"] as? String, "com.example.app")
    }

    func testFeedbackJSONIsPrettyPrintedWithSortedKeys() throws {
        let text = try XCTUnwrap(String(data: BetaFeedbackExporter.feedbackJSON(.stub(id: "c1")), encoding: .utf8))

        XCTAssertTrue(text.hasPrefix("{\n  \"appPlatform\""), text)
        // Top-level keys: the lines indented by exactly two spaces.
        let topLevelKeys = text.split(separator: "\n")
            .filter { $0.hasPrefix("  \"") }
            .compactMap { $0.split(separator: "\"").dropFirst().first.map(String.init) }
        XCTAssertTrue(topLevelKeys.contains("id"))
        XCTAssertTrue(topLevelKeys.contains("type"))
        XCTAssertEqual(topLevelKeys, topLevelKeys.sorted())
    }

    // MARK: - Crash

    func testCrashExportZipsTheLogAndFeedbackJSON() async throws {
        let export = try await makeSUT().exportCrash(.stub(id: "crash1"), crashLog: "Exception Type: EXC_CRASH", connection: connection)

        XCTAssertEqual(export.fileURL.lastPathComponent, "CrashFeedback-1232-crash1.zip")
        XCTAssertEqual(export.fileURL.deletingLastPathComponent(), export.cleanupURL)
        XCTAssertEqual(export.cleanupURL.deletingLastPathComponent().standardizedFileURL, root.standardizedFileURL)
        try assertIsZip(export.fileURL)
        XCTAssertTrue(try zipContains(export.fileURL, "CrashFeedback-1232-crash1/crashlog.crash"))
        XCTAssertTrue(try zipContains(export.fileURL, "CrashFeedback-1232-crash1/feedback.json"))
        XCTAssertTrue(connection.crashLogRequests.isEmpty, "a loaded log is not fetched again")
        XCTAssertEqual(export.crashLog, "Exception Type: EXC_CRASH")

        // Only the zip is left in the export folder.
        let contents = try FileManager.default.contentsOfDirectory(atPath: export.cleanupURL.path)
        XCTAssertEqual(contents, ["CrashFeedback-1232-crash1.zip"])
    }

    func testCrashExportFetchesTheLogWhenMissing() async throws {
        connection.crashLogs["crash1"] = "Thread 0 Crashed"

        let export = try await makeSUT().exportCrash(.stub(id: "crash1"), crashLog: nil, connection: connection)

        XCTAssertEqual(connection.crashLogRequests, ["crash1"])
        XCTAssertEqual(export.crashLog, "Thread 0 Crashed")
        XCTAssertTrue(try zipContains(export.fileURL, "crashlog.crash"))
    }

    func testCrashExportWithoutALogHasOnlyFeedbackJSON() async throws {
        let export = try await makeSUT().exportCrash(.stub(id: "crash1"), crashLog: nil, connection: connection)

        XCTAssertEqual(export.crashLog, "")
        XCTAssertTrue(try zipContains(export.fileURL, "feedback.json"))
        XCTAssertFalse(try zipContains(export.fileURL, "crashlog.crash"))
    }

    func testCrashExportFailsWhenTheLogCantBeFetched() async {
        connection.crashLogError = URLError(.notConnectedToInternet)

        do {
            _ = try await makeSUT().exportCrash(.stub(id: "crash1"), crashLog: nil, connection: connection)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
    }

    // MARK: - Screenshots

    func testScreenshotExportZipsEveryImageAndFeedbackJSON() async throws {
        let feedback = BetaFeedbackModel.stub(id: "shot1", kind: .screenshot, screenshots: [screenshot("a"), screenshot("b")])
        loader.images["https://example.com/b"] = FeedbackImage(data: Data([0x89, 0x50, 0x4E, 0x47]), mimeType: "image/png")

        let export = try await makeSUT().exportScreenshots(feedback, appId: "app-1", connection: connection, now: now)

        XCTAssertEqual(export.fileURL.lastPathComponent, "ScreenshotFeedback-1232-shot1.zip")
        try assertIsZip(export.fileURL)
        XCTAssertTrue(try zipContains(export.fileURL, "ScreenshotFeedback-1232-shot1/screenshot-1.jpg"))
        XCTAssertTrue(try zipContains(export.fileURL, "ScreenshotFeedback-1232-shot1/screenshot-2.png"))
        XCTAssertTrue(try zipContains(export.fileURL, "ScreenshotFeedback-1232-shot1/feedback.json"))
        XCTAssertEqual(loader.requestedURLs, ["https://example.com/a", "https://example.com/b"])
        XCTAssertTrue(connection.fetchRequests.isEmpty, "valid URLs are not refetched")
    }

    func testScreenshotFeedbackJSONListsTheFilesWithTheirSize() throws {
        let entries = [BetaFeedbackExporter.FeedbackDocument.Screenshot(fileName: "screenshot-1.jpg", width: 1179, height: 2556)]
        let object = try json(BetaFeedbackExporter.feedbackJSON(.stub(id: "s", kind: .screenshot), screenshots: entries))

        XCTAssertEqual(object["type"] as? String, "betaFeedbackScreenshotSubmissions")
        let screenshots = try XCTUnwrap(object["screenshots"] as? [[String: Any]])
        XCTAssertEqual(screenshots.count, 1)
        XCTAssertEqual(screenshots[0]["fileName"] as? String, "screenshot-1.jpg")
        XCTAssertEqual(screenshots[0]["width"] as? Int, 1179)
        XCTAssertEqual(screenshots[0]["height"] as? Int, 2556)
    }

    func testImageLoadingFailureFailsTheExportAndLeavesNoFiles() async throws {
        loader.error = BetaFeedbackExportError.imageDownloadFailed(statusCode: 403)
        let feedback = BetaFeedbackModel.stub(id: "shot1", kind: .screenshot, screenshots: [screenshot("a")])

        do {
            _ = try await makeSUT().exportScreenshots(feedback, appId: "app-1", connection: connection, now: now)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? BetaFeedbackExportError, .imageDownloadFailed(statusCode: 403))
        }
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        XCTAssertTrue(leftovers.isEmpty, "\(leftovers)")
    }

    func testFeedbackWithoutScreenshotsCantBeExported() async {
        do {
            _ = try await makeSUT().exportScreenshots(.stub(id: "s", kind: .screenshot), appId: "app-1", connection: connection, now: now)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? BetaFeedbackExportError, .noScreenshots)
        }
    }

    func testExpiredScreenshotURLsAreRefetchedBeforeDownloading() async throws {
        let expired = BetaFeedbackModel.stub(id: "shot1", kind: .screenshot, screenshots: [screenshot("old", expiresIn: -60)])
        let fresh = BetaFeedbackModel.stub(id: "shot1", kind: .screenshot, screenshots: [screenshot("new")])
        connection.feedback = [fresh]

        let export = try await makeSUT().exportScreenshots(expired, appId: "app-1", connection: connection, now: now)

        XCTAssertEqual(connection.fetchRequests, [.init(kind: .screenshot, appId: "app-1", limit: TestFlightFeedbackViewModel.fetchLimit)])
        XCTAssertEqual(loader.requestedURLs, ["https://example.com/new"])
        XCTAssertEqual(export.feedback, fresh)
    }

    func testExpiredFeedbackThatIsGoneFails() async {
        let expired = BetaFeedbackModel.stub(id: "shot1", kind: .screenshot, screenshots: [screenshot("old", expiresIn: -60)])

        do {
            _ = try await makeSUT().exportScreenshot(at: 0, of: expired, appId: "app-1", connection: connection, now: now)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? BetaFeedbackExportError, .feedbackNotFound)
        }
        XCTAssertTrue(loader.requestedURLs.isEmpty)
    }

    // MARK: - One screenshot

    func testOneScreenshotIsExportedAsItsImageFile() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D])
        loader.images["https://example.com/b"] = FeedbackImage(data: png, mimeType: "image/png")
        let feedback = BetaFeedbackModel.stub(id: "shot1", kind: .screenshot, screenshots: [screenshot("a"), screenshot("b")])

        let export = try await makeSUT().exportScreenshot(at: 1, of: feedback, appId: "app-1", connection: connection, now: now)

        XCTAssertEqual(export.fileURL.lastPathComponent, "ScreenshotFeedback-1232-shot1-2.png")
        XCTAssertEqual(try Data(contentsOf: export.fileURL), png)
        XCTAssertEqual(loader.requestedURLs, ["https://example.com/b"])
    }

    func testOneScreenshotOutOfRangeFails() async {
        let feedback = BetaFeedbackModel.stub(id: "shot1", kind: .screenshot, screenshots: [screenshot("a")])

        do {
            _ = try await makeSUT().exportScreenshot(at: 3, of: feedback, appId: "app-1", connection: connection, now: now)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? BetaFeedbackExportError, .screenshotNotFound)
        }
    }

    // MARK: - Clean up

    func testShareItemCleanUpDeletesTheExportFolder() async throws {
        let export = try await makeSUT().exportCrash(.stub(id: "crash1"), crashLog: "log", connection: connection)
        XCTAssertTrue(FileManager.default.fileExists(atPath: export.fileURL.path))

        BetaFeedbackShareItem(export).cleanUp()

        XCTAssertFalse(FileManager.default.fileExists(atPath: export.cleanupURL.path))
    }
}
