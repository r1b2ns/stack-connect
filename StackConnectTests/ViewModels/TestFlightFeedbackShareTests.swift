import XCTest
import StackProtocols
import StackCoreRust
@testable import StackConnect

/// Sharing a TestFlight feedback from its detail (zip of the crash log, zip
/// of every screenshot, one screenshot) and from the list (zip).
@MainActor
final class TestFlightFeedbackShareTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var connection: MockAppleBetaFeedbackConnection!
    private var loader: MockFeedbackImageLoader!
    private var root: URL!
    private let account = AccountModel(name: "Team", providerType: .apple)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        connection = MockAppleBetaFeedbackConnection()
        loader = MockFeedbackImageLoader()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TestFlightFeedbackShareTests-\(UUID().uuidString)", isDirectory: true)
        keychain.setObject(
            AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "key"),
            forKey: "credentials.\(account.id)"
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        keychain = nil
        analytics = nil
        connection = nil
        loader = nil
        root = nil
        try await super.tearDown()
    }

    private var exporter: BetaFeedbackExporter {
        BetaFeedbackExporter(imageLoader: loader, rootDirectory: root)
    }

    private func makeDetail(feedback: BetaFeedbackModel) -> TestFlightFeedbackDetailViewModel {
        let connection = connection!
        let now = now
        return TestFlightFeedbackDetailViewModel(
            feedback: feedback,
            appId: "app-1",
            account: account,
            keychain: keychain,
            analytics: analytics,
            connectionFactory: { _ in connection },
            exporter: exporter,
            now: { now }
        )
    }

    private func makeList(kind: BetaFeedbackKind) -> TestFlightFeedbackViewModel {
        let connection = connection!
        let now = now
        return TestFlightFeedbackViewModel(
            kind: kind,
            appId: "app-1",
            account: account,
            keychain: keychain,
            analytics: analytics,
            connectionFactory: { _ in connection },
            exporter: exporter,
            now: { now }
        )
    }

    private func screenshot(_ name: String, expiresIn seconds: TimeInterval = 3_600) -> BetaFeedbackScreenshotModel {
        BetaFeedbackScreenshotModel(url: "https://example.com/\(name)", width: 1179, height: 2556, expirationDate: now.addingTimeInterval(seconds))
    }

    // MARK: - Detail: crash

    func testShareLogsFetchesTheLogAndPresentsTheZip() async throws {
        connection.crashLogs["c"] = "Thread 0 Crashed"
        let sut = makeDetail(feedback: .stub(id: "c"))

        await sut.shareLogs()

        let item = try XCTUnwrap(sut.uiState.shareItem)
        XCTAssertEqual(item.fileURL.lastPathComponent, "CrashFeedback-1232-c.zip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.fileURL.path))
        XCTAssertFalse(sut.uiState.isPreparingShare)
        XCTAssertNil(sut.uiState.shareError)
        XCTAssertEqual(connection.crashLogRequests, ["c"])
        XCTAssertEqual(sut.uiState.crashLog, .loaded("Thread 0 Crashed"), "the fetched log is kept")
        XCTAssertEqual(analytics.taps(of: .shareLogs).count, 1)
        XCTAssertEqual(analytics.results(of: .shareCrashFeedback), [.success])
    }

    func testShareLogsReusesALoadedLog() async {
        connection.crashLogs["c"] = "log"
        let sut = makeDetail(feedback: .stub(id: "c"))
        await sut.loadCrashLog()

        await sut.shareLogs()

        XCTAssertEqual(connection.crashLogRequests, ["c"], "fetched once, by loadCrashLog")
        XCTAssertNotNil(sut.uiState.shareItem)
    }

    func testShareLogsFailureShowsAnErrorAndTracksIt() async {
        connection.crashLogError = URLError(.notConnectedToInternet)
        let sut = makeDetail(feedback: .stub(id: "c"))

        await sut.shareLogs()

        XCTAssertNil(sut.uiState.shareItem)
        XCTAssertNotNil(sut.uiState.shareError)
        XCTAssertFalse(sut.uiState.isPreparingShare)
        XCTAssertEqual(analytics.results(of: .shareCrashFeedback), [.failure])
    }

    func testShareWithoutCredentialsFails() async {
        keychain = MockKeyStorable()
        let sut = makeDetail(feedback: .stub(id: "c"))

        await sut.shareLogs()

        XCTAssertNil(sut.uiState.shareItem)
        XCTAssertNotNil(sut.uiState.shareError)
        XCTAssertEqual(analytics.results(of: .shareCrashFeedback), [.failure])
    }

    func testShareDidFinishDeletesTheTempFiles() async throws {
        let sut = makeDetail(feedback: .stub(id: "c"))
        await sut.shareLogs()
        let item = try XCTUnwrap(sut.uiState.shareItem)

        sut.shareDidFinish()

        XCTAssertNil(sut.uiState.shareItem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.cleanupURL.path))
    }

    func testEnsureCrashLogLoadedLoadsOnlyOnce() async {
        connection.crashLogs["c"] = "log"
        let sut = makeDetail(feedback: .stub(id: "c"))

        await sut.ensureCrashLogLoaded()
        await sut.ensureCrashLogLoaded()

        XCTAssertEqual(connection.crashLogRequests, ["c"])
        XCTAssertEqual(sut.uiState.crashLog, .loaded("log"))
    }

    // MARK: - Detail: screenshots

    func testShareAllScreenshotsPresentsTheZip() async throws {
        let sut = makeDetail(feedback: .stub(id: "s", kind: .screenshot, screenshots: [screenshot("a"), screenshot("b")]))

        await sut.shareAllScreenshots()

        let item = try XCTUnwrap(sut.uiState.shareItem)
        XCTAssertEqual(item.fileURL.pathExtension, "zip")
        XCTAssertEqual(loader.requestedURLs.count, 2)
        XCTAssertEqual(analytics.taps(of: .shareAll).count, 1)
        XCTAssertEqual(analytics.results(of: .shareFeedbackScreenshots), [.success])
        XCTAssertEqual(analytics.actions(of: .shareFeedbackScreenshots).first?.parameters[AnalyticsParameterKey.count], .int(2))
    }

    func testShareScreenshotRefetchesExpiredURLsAndKeepsThem() async throws {
        let fresh = BetaFeedbackModel.stub(id: "s", kind: .screenshot, screenshots: [screenshot("new")])
        connection.feedback = [fresh]
        let sut = makeDetail(feedback: .stub(id: "s", kind: .screenshot, screenshots: [screenshot("old", expiresIn: -1)]))

        await sut.shareScreenshot(at: 0)

        let item = try XCTUnwrap(sut.uiState.shareItem)
        XCTAssertEqual(item.fileURL.pathExtension, "jpg")
        XCTAssertEqual(loader.requestedURLs, ["https://example.com/new"])
        XCTAssertEqual(sut.uiState.feedback, fresh)
        XCTAssertEqual(analytics.taps(of: .shareScreenshot).count, 1)
        XCTAssertEqual(analytics.results(of: .shareFeedbackScreenshot), [.success])
    }

    func testShareScreenshotDownloadFailureShowsAnError() async {
        loader.error = BetaFeedbackExportError.imageDownloadFailed(statusCode: 403)
        let sut = makeDetail(feedback: .stub(id: "s", kind: .screenshot, screenshots: [screenshot("a")]))

        await sut.shareScreenshot(at: 0)

        XCTAssertNil(sut.uiState.shareItem)
        XCTAssertEqual(sut.uiState.shareError, BetaFeedbackExportError.imageDownloadFailed(statusCode: 403).errorDescription)
        XCTAssertEqual(analytics.results(of: .shareFeedbackScreenshot), [.failure])
    }

    func testShareLogsIsIgnoredOnAScreenshotFeedback() async {
        let sut = makeDetail(feedback: .stub(id: "s", kind: .screenshot, screenshots: [screenshot("a")]))

        await sut.shareLogs()

        XCTAssertNil(sut.uiState.shareItem)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)
    }

    // MARK: - List

    func testListSharesACrashFeedbackAsAZip() async throws {
        connection.crashLogs["c"] = "log"
        let sut = makeList(kind: .crash)

        await sut.shareFeedback(.stub(id: "c"))

        let item = try XCTUnwrap(sut.uiState.shareItem)
        XCTAssertEqual(item.fileURL.lastPathComponent, "CrashFeedback-1232-c.zip")
        XCTAssertNil(sut.uiState.preparingShareId)
        XCTAssertEqual(connection.crashLogRequests, ["c"])
        XCTAssertEqual(analytics.taps(of: .shareLogs).count, 1)
        XCTAssertEqual(analytics.results(of: .shareCrashFeedback), [.success])
    }

    func testListKeepsTheRefetchedScreenshotURLs() async throws {
        let expired = BetaFeedbackModel.stub(id: "s", kind: .screenshot, screenshots: [screenshot("old", expiresIn: -1)])
        let fresh = BetaFeedbackModel.stub(id: "s", kind: .screenshot, screenshots: [screenshot("new")])
        connection.feedback = [expired]
        let sut = makeList(kind: .screenshot)
        await sut.load()
        connection.feedback = [fresh]

        await sut.shareFeedback(expired)

        XCTAssertNotNil(sut.uiState.shareItem)
        XCTAssertEqual(sut.uiState.items, [fresh])
        XCTAssertEqual(analytics.taps(of: .shareAll).count, 1)
        XCTAssertEqual(analytics.results(of: .shareFeedbackScreenshots), [.success])
    }

    func testListShareFailureShowsAnError() async {
        loader.error = BetaFeedbackExportError.imageDownloadFailed(statusCode: nil)
        let sut = makeList(kind: .screenshot)

        await sut.shareFeedback(.stub(id: "s", kind: .screenshot, screenshots: [screenshot("a")]))

        XCTAssertNil(sut.uiState.shareItem)
        XCTAssertNotNil(sut.uiState.shareError)
        XCTAssertNil(sut.uiState.preparingShareId)
        XCTAssertEqual(analytics.results(of: .shareFeedbackScreenshots), [.failure])
    }

    func testListShareDidFinishDeletesTheTempFiles() async throws {
        let sut = makeList(kind: .crash)
        await sut.shareFeedback(.stub(id: "c"))
        let item = try XCTUnwrap(sut.uiState.shareItem)

        sut.shareDidFinish()

        XCTAssertNil(sut.uiState.shareItem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.cleanupURL.path))
    }
}
