import XCTest
import StackProtocols
@testable import StackConnect

/// TestFlight → All Builds: every build of an app across platforms, paged,
/// grouped by version, filtered by platform and searched by version.
@MainActor
final class AllBuildsViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var connection: MockAppleBuildsConnection!
    private let account = AccountModel(name: "Team", providerType: .apple)

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        connection = MockAppleBuildsConnection()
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

    private func makeSUT() -> AllBuildsViewModel {
        let connection = connection!
        return AllBuildsViewModel(
            appId: "app-1",
            account: account,
            keychain: keychain,
            analytics: analytics,
            connectionFactory: { _ in connection }
        )
    }

    /// `count` builds of `version` on `platform`, numbered from `firstNumber`,
    /// uploaded `startHoursAgo` and one hour apart going back.
    private func builds(
        version: String?,
        platform: String = "IOS",
        count: Int,
        firstNumber: Int,
        startHoursAgo: Double
    ) -> [BuildModel] {
        (0..<count).map { index in
            let number = firstNumber - index
            return BuildModel(
                id: "\(platform)-\(version ?? "none")-\(number)",
                version: String(number),
                marketingVersion: version,
                processingState: "VALID",
                uploadedDate: Date(timeIntervalSince1970: 1_800_000_000 - (startHoursAgo + Double(index)) * 3_600),
                platform: platform
            )
        }
    }

    // MARK: - Initial load

    func testLoadFetchesTheFirstPageOfEveryPlatform() async {
        connection.builds = builds(version: "2.0.0", count: 3, firstNumber: 30, startHoursAgo: 0)
            + builds(version: "2.0.0", platform: "MAC_OS", count: 2, firstNumber: 20, startHoursAgo: 0.5)
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(connection.pageRequests, [.init(platform: nil, limit: AllBuildsViewModel.pageSize, token: nil)])
        XCTAssertEqual(sut.uiState.builds.count, 5)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertFalse(sut.uiState.hasMorePages)
        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.knownPlatforms, ["IOS", "MAC_OS"])
        XCTAssertTrue(sut.uiState.showsPlatformInRows)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)
    }

    func testLoadFailureShowsTheErrorAndRefreshTracksFailure() async {
        connection.fetchError = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Server is down"])
        let sut = makeSUT()

        await sut.load()

        XCTAssertNotNil(sut.uiState.error)
        XCTAssertTrue(sut.uiState.builds.isEmpty)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)

        await sut.refresh()
        XCTAssertEqual(analytics.actions(of: .refresh), [.action(.refresh, on: .allBuilds, result: .failure)])
    }

    func testRefreshAfterAFailureClearsTheErrorAndTracksSuccess() async {
        connection.fetchError = NSError(domain: "test", code: 1)
        let sut = makeSUT()
        await sut.load()
        XCTAssertNotNil(sut.uiState.error)

        connection.fetchError = nil
        connection.builds = builds(version: "1.0.0", count: 2, firstNumber: 2, startHoursAgo: 0)
        await sut.refresh()

        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.builds.count, 2)
        XCTAssertEqual(analytics.actions(of: .refresh), [.action(.refresh, on: .allBuilds, result: .success)])
    }

    func testLoadWithoutCredentialsShowsAnErrorAndNeverFetches() async {
        keychain = MockKeyStorable()
        let sut = makeSUT()

        await sut.load()

        XCTAssertNotNil(sut.uiState.error)
        XCTAssertTrue(connection.pageRequests.isEmpty)
    }

    // MARK: - Paging

    func testLoadMoreAppendsTheNextPageUntilTheLast() async {
        connection.builds = builds(version: "3.0.0", count: 30, firstNumber: 300, startHoursAgo: 0)
            + builds(version: "2.0.0", count: 10, firstNumber: 200, startHoursAgo: 100)
        let sut = makeSUT()

        await sut.load()
        XCTAssertEqual(sut.uiState.builds.count, 25)
        XCTAssertTrue(sut.uiState.hasMorePages)

        await sut.loadMore()
        XCTAssertEqual(sut.uiState.builds.count, 40)
        XCTAssertFalse(sut.uiState.hasMorePages)
        XCTAssertFalse(sut.uiState.isLoadingMore)
        XCTAssertEqual(connection.pageRequests.map(\.token), [nil, "25"])
        XCTAssertEqual(Set(sut.uiState.builds.map(\.id)).count, 40)

        await sut.loadMore()
        XCTAssertEqual(connection.pageRequests.count, 2, "No request once the last page is in")
    }

    func testLoadMoreFailureKeepsTheLoadedBuildsAndShowsAToast() async {
        connection.builds = builds(version: "3.0.0", count: 30, firstNumber: 300, startHoursAgo: 0)
        let sut = makeSUT()
        await sut.load()

        connection.fetchError = NSError(domain: "test", code: 1)
        await sut.loadMore()

        XCTAssertEqual(sut.uiState.builds.count, 25)
        XCTAssertTrue(sut.uiState.hasMorePages)
        XCTAssertNotNil(sut.uiState.toastMessage)
        XCTAssertNil(sut.uiState.error)
    }

    // MARK: - Grouping

    func testBuildsAreGroupedByVersionHighestFirstNewestBuildFirst() async {
        connection.builds = builds(version: "2.9.0", count: 2, firstNumber: 290, startHoursAgo: 10)
            + builds(version: "2.10.0", count: 2, firstNumber: 210, startHoursAgo: 0)
            + builds(version: "2.10.0", platform: "MAC_OS", count: 1, firstNumber: 211, startHoursAgo: 0.5)
            + builds(version: nil, count: 1, firstNumber: 5, startHoursAgo: 50)
        let sut = makeSUT()

        await sut.load()

        let sections = sut.uiState.versionSections
        XCTAssertEqual(sections.map(\.version), ["2.10.0", "2.9.0", nil])
        XCTAssertEqual(sections[0].builds.map(\.id), ["IOS-2.10.0-210", "MAC_OS-2.10.0-211", "IOS-2.10.0-209"])
        XCTAssertEqual(sections[1].builds.map(\.version), ["290", "289"])
        XCTAssertEqual(sections[2].builds.count, 1)
    }

    // MARK: - Platform filter

    func testSelectingAPlatformReloadsThatPlatformAndKeepsTheFilterOptions() async {
        connection.builds = builds(version: "2.0.0", count: 3, firstNumber: 30, startHoursAgo: 0)
            + builds(version: "2.0.0", platform: "MAC_OS", count: 2, firstNumber: 20, startHoursAgo: 0.5)
            + builds(version: "1.0.0", platform: "VISION_OS", count: 1, firstNumber: 10, startHoursAgo: 5)
        let sut = makeSUT()
        await sut.load()
        XCTAssertEqual(sut.uiState.platformFilters, [nil, "IOS", "MAC_OS", "VISION_OS"])

        await sut.selectPlatform("MAC_OS")

        XCTAssertEqual(sut.uiState.selectedPlatform, "MAC_OS")
        XCTAssertEqual(connection.pageRequests.last, .init(platform: "MAC_OS", limit: AllBuildsViewModel.pageSize, token: nil))
        XCTAssertEqual(Set(sut.uiState.builds.compactMap(\.platform)), ["MAC_OS"])
        XCTAssertEqual(sut.uiState.platformFilters, [nil, "IOS", "MAC_OS", "VISION_OS"])
        XCTAssertFalse(sut.uiState.showsPlatformInRows)
        XCTAssertEqual(analytics.taps(of: .filter), [.buttonTap(.filter, on: .allBuilds)])

        await sut.selectPlatform("MAC_OS")
        XCTAssertEqual(connection.pageRequests.count, 2, "Reselecting the same platform does nothing")

        await sut.selectPlatform(nil)
        XCTAssertEqual(connection.pageRequests.last?.platform, nil)
        XCTAssertEqual(sut.uiState.builds.count, 6)
    }

    func testSinglePlatformAppShowsNoFilterStrip() async {
        connection.builds = builds(version: "2.0.0", count: 3, firstNumber: 30, startHoursAgo: 0)
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.platformFilters.isEmpty)
        XCTAssertFalse(sut.uiState.showsPlatformInRows)
    }

    // MARK: - Search

    func testSearchMatchesTheVersionOrTheBuildNumberWithoutLoadingMore() async {
        connection.builds = builds(version: "3.1.0", count: 3, firstNumber: 312, startHoursAgo: 0)
            + builds(version: "3.0.0", count: 3, firstNumber: 302, startHoursAgo: 10)
        let sut = makeSUT()
        await sut.load()

        sut.uiState.searchQuery = "3.0"
        XCTAssertEqual(sut.uiState.versionSections.map(\.version), ["3.0.0"])
        XCTAssertEqual(sut.uiState.filteredBuilds.count, 3)

        sut.uiState.searchQuery = " 311 "
        XCTAssertEqual(sut.uiState.filteredBuilds.map(\.version), ["311"])
        XCTAssertEqual(sut.uiState.versionSections.map(\.version), ["3.1.0"])

        sut.uiState.searchQuery = "9.9"
        XCTAssertTrue(sut.uiState.versionSections.isEmpty)
        XCTAssertEqual(connection.pageRequests.count, 1)
    }

    // MARK: - Expire

    func testExpireMarksTheBuildExpiredAndTracksSuccess() async {
        connection.builds = builds(version: "1.0.0", count: 2, firstNumber: 2, startHoursAgo: 0)
        let sut = makeSUT()
        await sut.load()
        let build = sut.uiState.builds[0]

        await sut.expireBuild(build)

        XCTAssertEqual(connection.expiredIds, [build.id])
        XCTAssertTrue(sut.uiState.builds[0].isExpired)
        XCTAssertFalse(sut.uiState.isExpiringBuild)
        XCTAssertNotNil(sut.uiState.toastMessage)
        XCTAssertEqual(analytics.taps(of: .confirmExpire), [.buttonTap(.confirmExpire, on: .allBuilds)])
        XCTAssertEqual(analytics.actions(of: .expireBuild), [.action(.expireBuild, on: .allBuilds, result: .success)])
    }

    func testExpireFailureShowsTheErrorAndTracksFailure() async {
        connection.builds = builds(version: "1.0.0", count: 1, firstNumber: 1, startHoursAgo: 0)
        connection.expireError = NSError(domain: "test", code: 1)
        let sut = makeSUT()
        await sut.load()

        await sut.expireBuild(sut.uiState.builds[0])

        XCTAssertFalse(sut.uiState.builds[0].isExpired)
        XCTAssertNotNil(sut.uiState.expireError)
        XCTAssertEqual(analytics.actions(of: .expireBuild), [.action(.expireBuild, on: .allBuilds, result: .failure)])
    }

    // MARK: - Permissions / TestFlight entry

    func testOnlyUnexpiredBuildsOfAccountsThatCanDeleteInTestFlightCanBeExpired() {
        let viewer = AccountModel(name: "Viewer", providerType: .apple, rules: AccountRules(testFlight: [.view]))
        let build = BuildModel(id: "b", version: "1")
        let expired = BuildModel(id: "e", version: "1", isExpired: true)

        XCTAssertTrue(build.canBeExpired(by: account))
        XCTAssertFalse(expired.canBeExpired(by: account))
        XCTAssertFalse(build.canBeExpired(by: viewer))
    }

    func testTestFlightShowsAllBuildsWheneverTheAccountCanReadTestFlight() {
        let noAccess = AccountModel(name: "None", providerType: .apple, rules: AccountRules())
        let viewer = AccountModel(name: "Viewer", providerType: .apple, rules: AccountRules(testFlight: [.view]))

        XCTAssertTrue(TestFlightUiState(appId: "app", account: account).showsAllBuilds)
        XCTAssertTrue(TestFlightUiState(appId: "app", account: viewer).showsAllBuilds)
        XCTAssertFalse(TestFlightUiState(appId: "app", account: noAccess).showsAllBuilds)
    }

    func testAllBuildsAnalyticsValuesAreStable() {
        XCTAssertEqual(AnalyticsScreen.allBuilds.rawValue, "all_builds")
        XCTAssertEqual(AnalyticsButton.allBuilds.rawValue, "all_builds")
    }
}
