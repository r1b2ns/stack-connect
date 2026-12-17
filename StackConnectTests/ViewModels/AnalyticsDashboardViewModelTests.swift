import XCTest
import APIProviderFirebase
@testable import StackConnect

/// `AnalyticsDashboardViewModel` with a mock `AnalyticsDashboardServicing`:
/// every section lands in the UI state, errors keep today's messages, and
/// pull-to-refresh is tracked with its outcome.
@MainActor
final class AnalyticsDashboardViewModelTests: XCTestCase {

    private var analytics: MockAnalyticsTracker!
    private var service: MockAnalyticsDashboardService!

    private let account = AccountModel(id: "firebase-sa", name: "Firebase", providerType: .firebase)
    private let project = FirebaseProjectModel(id: "demo", displayName: "Demo", projectId: "demo")

    override func setUp() async throws {
        try await super.setUp()
        analytics = MockAnalyticsTracker()
        service = MockAnalyticsDashboardService()
    }

    override func tearDown() async throws {
        analytics = nil
        service = nil
        try await super.tearDown()
    }

    private func makeSUT() -> AnalyticsDashboardViewModel {
        AnalyticsDashboardViewModel(
            project: project,
            account: account,
            keychain: MockKeyStorable(),
            analytics: analytics,
            googleAuth: MockGoogleAuthService(),
            service: service
        )
    }

    private static let snapshot: AnalyticsDashboardSnapshot = {
        var snapshot = AnalyticsDashboardSnapshot(propertyId: "123", propertyDisplayName: "Demo – GA4")
        let day = Date(timeIntervalSince1970: 1_796_688_000)
        snapshot.activeUsers = AnalyticsActiveUsers(
            points: [ActiveUsersPoint(date: day, value: 5, series: .dau)],
            currentDAU: 5, currentWAU: 20, currentMAU: 60
        )
        snapshot.keyMetrics = AnalyticsKeyMetrics(newUsers: 42, averageEngagementTime: 95, totalRevenue: 10.5, currencyCode: "USD")
        snapshot.crashFreeUsersRate = 0.99
        snapshot.topEvents = [.init(name: "screen_view", value: 100)]
        snapshot.keyEvents = [.init(name: "purchase", value: 3)]
        snapshot.retention = [AnalyticsCohort(weekStart: day, users: 10, retention: [1, 0.3, nil])]
        snapshot.countries = [.init(name: "Brazil", value: 7)]
        snapshot.platforms = [.init(name: "iOS", value: 9)]
        snapshot.appVersions = [.init(name: "1.0", value: 8)]
        snapshot.acquisition = [.init(name: "google / organic", value: 4)]
        snapshot.realtime = AnalyticsRealtime(totalUsers: 6, usersPerMinute: Array(repeating: 1, count: 30))
        return snapshot
    }()

    // MARK: - Load

    func testLoadFillsEverySection() async {
        service.result = .success(Self.snapshot)
        let sut = makeSUT()

        await sut.load()

        let state = sut.uiState
        XCTAssertFalse(state.isLoading)
        XCTAssertNil(state.error)
        XCTAssertEqual(service.requestedProjectIds, ["demo"])
        XCTAssertEqual(state.propertyId, "123")
        XCTAssertEqual(state.propertyDisplayName, "Demo – GA4")
        XCTAssertEqual(state.chartPoints.count, 1)
        XCTAssertEqual([state.currentDAU, state.currentWAU, state.currentMAU], [5, 20, 60])
        XCTAssertEqual(state.keyMetrics?.newUsers, 42)
        XCTAssertEqual(state.crashFreeUsersRate, 0.99)
        XCTAssertEqual(state.topEvents.map(\.name), ["screen_view"])
        XCTAssertEqual(state.keyEvents.map(\.name), ["purchase"])
        XCTAssertEqual(state.retention.first?.retention, [1, 0.3, nil])
        XCTAssertEqual(state.countries.map(\.name), ["Brazil"])
        XCTAssertEqual(state.platforms.map(\.name), ["iOS"])
        XCTAssertEqual(state.appVersions.map(\.name), ["1.0"])
        XCTAssertEqual(state.acquisition.map(\.name), ["google / organic"])
        XCTAssertEqual(state.realtime?.totalUsers, 6)
    }

    func testEmptySectionsStayEmptyWithoutAnError() async {
        var snapshot = Self.snapshot
        snapshot.retention = []
        snapshot.realtime = nil
        snapshot.keyMetrics = nil
        service.result = .success(snapshot)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.error)
        XCTAssertTrue(sut.uiState.retention.isEmpty)
        XCTAssertNil(sut.uiState.realtime)
        XCTAssertNil(sut.uiState.keyMetrics)
        XCTAssertEqual(sut.uiState.topEvents.count, 1, "other sections still shown")
    }

    // MARK: - Errors

    func testNoLinkedPropertyShowsTheMessage() async {
        service.result = .failure(AnalyticsDashboardServiceError.noPropertyLinked)
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.error, String(localized: "No Google Analytics property linked to this project."))
        XCTAssertFalse(sut.uiState.isLoading)
    }

    func testServiceDisabledShowsTheActivationLink() async throws {
        let response = try JSONDecoder().decode(ErrorResponse.self, from: Data(ScriptedFirebaseExecutor.serviceDisabledJSON.utf8))
        service.result = .failure(APIProviderFirebase.Error.requestFailure(403, response, nil))
        let sut = makeSUT()

        await sut.load()

        XCTAssertNotNil(sut.uiState.apiActivationURL)
        XCTAssertEqual(sut.uiState.error, String(localized: "The Google Analytics Data API is not enabled for this project. Enable it in the Google Cloud Console to view analytics."))
    }

    // MARK: - Permission denied (regression: 403 on analyticsDetails left only Retry)

    func testPermissionDeniedOffersTheProjectsIAMInsteadOfGooglesText() async throws {
        let response = try JSONDecoder().decode(ErrorResponse.self, from: Data(FirebaseAccessRequestTests.permissionDeniedJSON.utf8))
        let url = URL(string: "https://firebase.googleapis.com/v1beta1/projects/demo/analyticsDetails")
        service.result = .failure(APIProviderFirebase.Error.requestFailure(403, response, url))
        let sut = makeSUT()

        await sut.load()

        let request = try XCTUnwrap(sut.uiState.accessRequest)
        XCTAssertEqual(request.projectId, "demo")
        XCTAssertEqual(request.feature, .analytics)
        XCTAssertEqual(request.consoleLink.url.absoluteString, "https://console.cloud.google.com/iam-admin/iam?project=demo")
        XCTAssertEqual(sut.uiState.error, request.screenMessage)
        XCTAssertFalse(sut.uiState.error?.contains("The caller does not have permission") ?? true)
        XCTAssertNil(sut.uiState.apiActivationURL)
        XCTAssertNil(sut.uiState.googleAccessPrompt)
        XCTAssertTrue(sut.uiState.errorDetails.contains("Google: The caller does not have permission"), "kept for Share Error")
        XCTAssertEqual(sut.uiState.errorCategory, .forbidden)
    }

    func testPermissionDeniedNamesTheServiceAccountThatNeedsAccess() async throws {
        let keychain = MockKeyStorable()
        keychain.setObject(FirebaseCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON()), forKey: "credentials.\(account.id)")
        let response = try JSONDecoder().decode(ErrorResponse.self, from: Data(FirebaseAccessRequestTests.permissionDeniedJSON.utf8))
        service.result = .failure(APIProviderFirebase.Error.requestFailure(403, response, nil))
        let sut = AnalyticsDashboardViewModel(project: project, account: account, keychain: keychain, analytics: analytics,
                                              googleAuth: MockGoogleAuthService(), service: service)

        await sut.load()

        XCTAssertEqual(sut.uiState.accessRequest?.member, GooglePlayTestFixtures.clientEmail)
        XCTAssertTrue(sut.uiState.error?.contains(GooglePlayTestFixtures.clientEmail) == true)
    }

    func testServiceDisabledIsNotAPermissionError() async throws {
        let response = try JSONDecoder().decode(ErrorResponse.self, from: Data(ScriptedFirebaseExecutor.serviceDisabledJSON.utf8))
        service.result = .failure(APIProviderFirebase.Error.requestFailure(403, response, nil))
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.accessRequest)
        XCTAssertEqual(sut.uiState.apiActivationURL, response.activationURL)
    }

    func testOtherAPIErrorsKeepTheirMessage() async throws {
        let notFound = #"{"error":{"code":404,"status":"NOT_FOUND","message":"Project not found"}}"#
        let response = try JSONDecoder().decode(ErrorResponse.self, from: Data(notFound.utf8))
        let error = APIProviderFirebase.Error.requestFailure(404, response, nil)
        service.result = .failure(error)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.accessRequest)
        XCTAssertNil(sut.uiState.apiActivationURL)
        XCTAssertEqual(sut.uiState.error, error.userFacingMessage)
    }

    func testReloadClearsThePermissionState() async throws {
        let response = try JSONDecoder().decode(ErrorResponse.self, from: Data(FirebaseAccessRequestTests.permissionDeniedJSON.utf8))
        service.result = .failure(APIProviderFirebase.Error.requestFailure(403, response, nil))
        let sut = makeSUT()
        await sut.load()
        XCTAssertNotNil(sut.uiState.accessRequest)

        service.result = .success(Self.snapshot)
        await sut.load()

        XCTAssertNil(sut.uiState.accessRequest)
        XCTAssertNil(sut.uiState.error)
        XCTAssertTrue(sut.uiState.errorDetails.isEmpty)
    }

    func testOtherErrorsShowAMessage() async {
        service.result = .failure(URLError(.notConnectedToInternet))
        let sut = makeSUT()

        await sut.load()

        XCTAssertNotNil(sut.uiState.error)
        XCTAssertNil(sut.uiState.googleAccessPrompt)
    }

    func testAnAccountWithoutCredentialsAndNoServiceShowsTheMessage() async {
        let sut = AnalyticsDashboardViewModel(project: project, account: account, keychain: MockKeyStorable(), analytics: analytics, googleAuth: MockGoogleAuthService())

        await sut.load()

        XCTAssertEqual(sut.uiState.error, String(localized: "No credentials found for this account."))
    }

    // MARK: - Refresh

    func testRefreshIsTrackedWithItsOutcome() async {
        service.result = .success(Self.snapshot)
        let sut = makeSUT()

        await sut.refresh()
        service.result = .failure(URLError(.timedOut))
        await sut.refresh()

        XCTAssertEqual(analytics.trackedEvents, [
            .action(.refresh, on: .analyticsDashboard, result: .success),
            .action(.refresh, on: .analyticsDashboard, result: .failure)
        ])
    }

    func testAReloadAfterAnErrorClearsIt() async {
        service.result = .failure(URLError(.timedOut))
        let sut = makeSUT()
        await sut.load()
        XCTAssertNotNil(sut.uiState.error)

        service.result = .success(Self.snapshot)
        await sut.load()

        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.realtime?.totalUsers, 6)
    }
}

/// Scripted `AnalyticsDashboardServicing`.
final class MockAnalyticsDashboardService: AnalyticsDashboardServicing, @unchecked Sendable {

    private let lock = NSLock()
    private var _result: Result<AnalyticsDashboardSnapshot, Error> = .failure(URLError(.unknown))
    private var _requestedProjectIds: [String] = []

    var result: Result<AnalyticsDashboardSnapshot, Error> {
        get { lock.withLock { _result } }
        set { lock.withLock { _result = newValue } }
    }

    var requestedProjectIds: [String] { lock.withLock { _requestedProjectIds } }

    func fetchDashboard(projectId: String) async throws -> AnalyticsDashboardSnapshot {
        let result = lock.withLock {
            _requestedProjectIds.append(projectId)
            return _result
        }
        return try result.get()
    }
}
