import XCTest
import StackProtocols
import StackCoreRust
@testable import StackConnect

/// TestFlight → Crash / Screenshot Feedback: the testers' feedback list,
/// newest first, searched, deleted, with error and unavailable states.
@MainActor
final class TestFlightFeedbackViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var connection: MockAppleBetaFeedbackConnection!
    private let account = AccountModel(name: "Team", providerType: .apple)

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

    private func makeSUT(kind: BetaFeedbackKind = .crash) -> TestFlightFeedbackViewModel {
        let connection = connection!
        return TestFlightFeedbackViewModel(
            kind: kind,
            appId: "app-1",
            account: account,
            keychain: keychain,
            analytics: analytics,
            connectionFactory: { _ in connection }
        )
    }

    // MARK: - Load

    func testLoadFetchesTheFeedbackOfItsKindNewestFirst() async {
        connection.feedback = [
            .stub(id: "old", hoursAgo: 10),
            .stub(id: "new", hoursAgo: 1),
            .stub(id: "shot", kind: .screenshot, hoursAgo: 0)
        ]
        let sut = makeSUT(kind: .crash)

        await sut.load()

        XCTAssertEqual(connection.fetchRequests, [.init(kind: .crash, appId: "app-1", limit: TestFlightFeedbackViewModel.fetchLimit)])
        XCTAssertEqual(sut.uiState.items.map(\.id), ["new", "old"])
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertNil(sut.uiState.error)
        XCTAssertFalse(sut.uiState.isUnavailable)
    }

    func testScreenshotListLoadsScreenshotFeedback() async {
        connection.feedback = [.stub(id: "crash"), .stub(id: "shot", kind: .screenshot)]
        let sut = makeSUT(kind: .screenshot)

        await sut.load()

        XCTAssertEqual(sut.uiState.items.map(\.id), ["shot"])
        XCTAssertEqual(connection.fetchRequests.first?.kind, .screenshot)
    }

    func testLoadFailureShowsTheError() async {
        connection.fetchError = StackError.Network(message: "offline")
        let sut = makeSUT()

        await sut.load()

        XCTAssertNotNil(sut.uiState.error)
        XCTAssertFalse(sut.uiState.isUnavailable)
        XCTAssertTrue(sut.uiState.items.isEmpty)
        XCTAssertTrue(sut.uiState.hasLoaded)
    }

    func testNotFoundAnswerShowsTheUnavailableState() async {
        connection.fetchError = StackError.Http(status: 404, message: "NOT_FOUND")
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.isUnavailable)
        XCTAssertNil(sut.uiState.error)
    }

    func testUnsupportedCapabilityShowsTheUnavailableState() async {
        connection.fetchError = StackError.Unsupported(message: "no feedback")
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.isUnavailable)
        XCTAssertNil(sut.uiState.error)
    }

    func testMissingCredentialsShowAnError() async {
        keychain.removeObject(forKey: "credentials.\(account.id)")
        let sut = makeSUT()

        await sut.load()

        XCTAssertNotNil(sut.uiState.error)
        XCTAssertTrue(connection.fetchRequests.isEmpty)
    }

    func testRefreshTracksItsOutcome() async {
        connection.feedback = [.stub(id: "a")]
        let sut = makeSUT(kind: .screenshot)

        await sut.refresh()

        XCTAssertEqual(analytics.actions(of: .refresh), [.action(.refresh, on: .testFlightScreenshotFeedback, result: .success)])
    }

    // MARK: - Search

    func testSearchMatchesTesterCommentDeviceAndBuild() async {
        connection.feedback = [
            .stub(id: "maya", hoursAgo: 1, comment: "Map is blank", firstName: "Maya", deviceModel: "iPhone 16", buildNumber: "100"),
            .stub(id: "diego", hoursAgo: 2, comment: "Crash on share", firstName: "Diego", lastName: "Santos",
                  email: "diego@example.com", deviceModel: "iPad Pro", buildNumber: "200")
        ]
        let sut = makeSUT()
        await sut.load()

        sut.uiState.searchQuery = "diego"
        XCTAssertEqual(sut.uiState.filteredItems.map(\.id), ["diego"])

        sut.uiState.searchQuery = "blank"
        XCTAssertEqual(sut.uiState.filteredItems.map(\.id), ["maya"])

        sut.uiState.searchQuery = "ipad"
        XCTAssertEqual(sut.uiState.filteredItems.map(\.id), ["diego"])

        sut.uiState.searchQuery = "100"
        XCTAssertEqual(sut.uiState.filteredItems.map(\.id), ["maya"])

        sut.uiState.searchQuery = ""
        XCTAssertEqual(sut.uiState.filteredItems.count, 2)
    }

    // MARK: - Delete

    func testDeleteRemovesTheFeedbackAndShowsAToast() async {
        let feedback = BetaFeedbackModel.stub(id: "a")
        connection.feedback = [feedback, .stub(id: "b", hoursAgo: 2)]
        let sut = makeSUT()
        await sut.load()

        await sut.deleteFeedback(feedback)

        XCTAssertEqual(connection.deletedIds, ["a"])
        XCTAssertEqual(sut.uiState.items.map(\.id), ["b"])
        XCTAssertNotNil(sut.uiState.toastMessage)
        XCTAssertFalse(sut.uiState.isDeleting)
        XCTAssertEqual(analytics.actions(of: .deleteBetaFeedback), [.action(.deleteBetaFeedback, on: .testFlightCrashFeedback, result: .success)])
    }

    func testDeleteFailureKeepsTheFeedbackAndShowsTheError() async {
        let feedback = BetaFeedbackModel.stub(id: "a")
        connection.feedback = [feedback]
        connection.deleteError = StackError.Http(status: 403, message: "FORBIDDEN")
        let sut = makeSUT()
        await sut.load()

        await sut.deleteFeedback(feedback)

        XCTAssertEqual(sut.uiState.items.map(\.id), ["a"])
        XCTAssertNotNil(sut.uiState.deleteError)
        XCTAssertNil(sut.uiState.toastMessage)
        XCTAssertEqual(analytics.actions(of: .deleteBetaFeedback), [.action(.deleteBetaFeedback, on: .testFlightCrashFeedback, result: .failure)])
    }

    func testRemoveDropsAFeedbackDeletedFromItsDetail() async {
        connection.feedback = [.stub(id: "a"), .stub(id: "b", hoursAgo: 1)]
        let sut = makeSUT()
        await sut.load()

        sut.remove(id: "a")
        sut.remove(id: "unknown")

        XCTAssertEqual(sut.uiState.items.map(\.id), ["b"])
    }

    func testDeleteIsOfferedOnlyWhenTheAccountCanDeleteTestFlight() {
        XCTAssertEqual(makeSUT().uiState.canDelete, account.canDelete(.testFlight))
    }

    // MARK: - Model

    func testTesterDisplayNameFallsBackToEmailThenAnonymous() {
        XCTAssertEqual(BetaFeedbackModel.stub(id: "a").testerDisplayName, "Maya Lindqvist")
        XCTAssertEqual(BetaFeedbackModel.stub(id: "b", firstName: nil, lastName: nil).testerDisplayName, "maya@example.com")
        XCTAssertFalse(BetaFeedbackModel.stub(id: "c", firstName: nil, lastName: nil, email: nil).testerDisplayName.isEmpty)
    }

    func testDeviceSummaryJoinsModelAndOS() {
        XCTAssertEqual(BetaFeedbackModel.stub(id: "a").deviceSummary, "iPhone 16 · iOS 26.1")
        XCTAssertNil(BetaFeedbackModel.stub(id: "b", deviceModel: nil, osVersion: nil).deviceSummary)
    }
}
