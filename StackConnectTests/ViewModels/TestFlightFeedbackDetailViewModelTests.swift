import XCTest
import StackProtocols
import StackCoreRust
@testable import StackConnect

/// A TestFlight feedback's detail: crash log on demand, expired screenshot
/// URLs refetched once, delete.
@MainActor
final class TestFlightFeedbackDetailViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var connection: MockAppleBetaFeedbackConnection!
    private let account = AccountModel(name: "Team", providerType: .apple)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        connection = MockAppleBetaFeedbackConnection()
        keychain.setObject(
            AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "key"),
            forKey: "credentials.\(account.id)"
        )
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        connection = nil
        try await super.tearDown()
    }

    private func makeSUT(feedback: BetaFeedbackModel) -> TestFlightFeedbackDetailViewModel {
        let connection = connection!
        let now = now
        return TestFlightFeedbackDetailViewModel(
            feedback: feedback,
            appId: "app-1",
            account: account,
            keychain: keychain,
            analytics: analytics,
            connectionFactory: { _ in connection },
            now: { now }
        )
    }

    private func screenshot(_ name: String, expiresIn seconds: TimeInterval) -> BetaFeedbackScreenshotModel {
        BetaFeedbackScreenshotModel(
            url: "https://example.com/\(name).png",
            width: 1179,
            height: 2556,
            expirationDate: now.addingTimeInterval(seconds)
        )
    }

    // MARK: - Crash log

    func testCrashLogStartsNotLoaded() {
        XCTAssertEqual(makeSUT(feedback: .stub(id: "c")).uiState.crashLog, .notLoaded)
    }

    func testLoadCrashLogShowsTheLog() async {
        connection.crashLogs["c"] = "Exception Type: EXC_BAD_ACCESS"
        let sut = makeSUT(feedback: .stub(id: "c"))

        await sut.loadCrashLog()

        XCTAssertEqual(connection.crashLogRequests, ["c"])
        XCTAssertEqual(sut.uiState.crashLog, .loaded("Exception Type: EXC_BAD_ACCESS"))
        XCTAssertEqual(analytics.actions(of: .loadCrashLog), [.action(.loadCrashLog, on: .testFlightCrashFeedbackDetail, result: .success)])
    }

    func testLoadCrashLogWithoutALogShowsEmpty() async {
        let sut = makeSUT(feedback: .stub(id: "c"))

        await sut.loadCrashLog()

        XCTAssertEqual(sut.uiState.crashLog, .empty)
    }

    func testLoadCrashLogFailureShowsTheError() async {
        connection.crashLogError = StackError.Network(message: "offline")
        let sut = makeSUT(feedback: .stub(id: "c"))

        await sut.loadCrashLog()

        guard case .failed(let message) = sut.uiState.crashLog else {
            return XCTFail("Expected a failed crash log, got \(sut.uiState.crashLog)")
        }
        XCTAssertFalse(message.isEmpty)
        XCTAssertEqual(analytics.actions(of: .loadCrashLog), [.action(.loadCrashLog, on: .testFlightCrashFeedbackDetail, result: .failure)])
    }

    func testScreenshotFeedbackNeverLoadsACrashLog() async {
        let sut = makeSUT(feedback: .stub(id: "s", kind: .screenshot))

        await sut.loadCrashLog()

        XCTAssertTrue(connection.crashLogRequests.isEmpty)
        XCTAssertEqual(sut.uiState.crashLog, .notLoaded)
    }

    // MARK: - Expired screenshots

    func testExpiredScreenshotsAreRefetchedOnce() async {
        let expired = BetaFeedbackModel.stub(id: "s", kind: .screenshot, screenshots: [screenshot("old", expiresIn: -60)])
        let fresh = BetaFeedbackModel.stub(id: "s", kind: .screenshot, screenshots: [screenshot("new", expiresIn: 3_600)])
        connection.feedback = [fresh]
        let sut = makeSUT(feedback: expired)

        await sut.reloadIfScreenshotsExpired()
        await sut.reloadIfScreenshotsExpired()

        XCTAssertEqual(connection.fetchRequests.count, 1)
        XCTAssertEqual(connection.fetchRequests.first?.kind, .screenshot)
        XCTAssertEqual(sut.uiState.feedback.screenshots.map(\.url), ["https://example.com/new.png"])
        XCTAssertFalse(sut.uiState.isReloading)
    }

    func testValidScreenshotsAreNotRefetched() async {
        let feedback = BetaFeedbackModel.stub(id: "s", kind: .screenshot, screenshots: [screenshot("a", expiresIn: 3_600)])
        let sut = makeSUT(feedback: feedback)

        await sut.reloadIfScreenshotsExpired()

        XCTAssertTrue(connection.fetchRequests.isEmpty)
        XCTAssertEqual(sut.uiState.feedback, feedback)
    }

    func testFailedRefetchKeepsTheFeedback() async {
        let expired = BetaFeedbackModel.stub(id: "s", kind: .screenshot, screenshots: [screenshot("old", expiresIn: -60)])
        connection.fetchError = StackError.Network(message: "offline")
        let sut = makeSUT(feedback: expired)

        await sut.reloadIfScreenshotsExpired()

        XCTAssertEqual(sut.uiState.feedback, expired)
        XCTAssertFalse(sut.uiState.isReloading)
    }

    // MARK: - Delete

    func testDeleteMarksDeletedAndNotifiesTheList() async {
        let feedback = BetaFeedbackModel.stub(id: "c")
        connection.feedback = [feedback]
        let sut = makeSUT(feedback: feedback)
        let notified = expectation(forNotification: .testFlightFeedbackDeleted, object: nil) { notification in
            notification.object as? String == "c"
        }

        await sut.delete()

        await fulfillment(of: [notified], timeout: 1)
        XCTAssertEqual(connection.deletedIds, ["c"])
        XCTAssertTrue(sut.uiState.didDelete)
        XCTAssertNil(sut.uiState.deleteError)
        XCTAssertEqual(analytics.actions(of: .deleteBetaFeedback), [.action(.deleteBetaFeedback, on: .testFlightCrashFeedbackDetail, result: .success)])
    }

    func testDeleteFailureStaysAndShowsTheError() async {
        let feedback = BetaFeedbackModel.stub(id: "s", kind: .screenshot)
        connection.deleteError = StackError.Http(status: 409, message: "CONFLICT")
        let sut = makeSUT(feedback: feedback)

        await sut.delete()

        XCTAssertFalse(sut.uiState.didDelete)
        XCTAssertNotNil(sut.uiState.deleteError)
        XCTAssertFalse(sut.uiState.isDeleting)
    }

    // MARK: - Facts

    func testDeviceFactsFormatKnownValuesAndSkipUnknownOnes() {
        let facts = BetaFeedbackFacts.device(.stub(id: "c"))
        let labels = facts.map(\.label)

        XCTAssertTrue(labels.contains(String(localized: "Battery")))
        XCTAssertFalse(labels.contains(String(localized: "Paired Apple Watch")))
        XCTAssertEqual(BetaFeedbackFacts.connection("WIFI"), String(localized: "Wi-Fi"))
        XCTAssertEqual(BetaFeedbackFacts.connection("SATELLITE"), "SATELLITE")
        XCTAssertEqual(BetaFeedbackFacts.deviceFamily("IPAD"), "iPad")
    }
}
