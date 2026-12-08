import XCTest
import StackCore
@testable import StackConnect

// MARK: - Mocks

/// Answers `fetchWidgetSummary` per project id, recording the calls.
final class MockWidgetSummaryFetcher: AnalyticsWidgetSummaryFetching, @unchecked Sendable {

    struct Failure: Error {}

    private let lock = NSLock()
    private var _results: [String: Result<AnalyticsWidgetSummary, Error>] = [:]
    private var _calls: [String] = []
    private var _versionCalls: [String] = []

    var results: [String: Result<AnalyticsWidgetSummary, Error>] {
        get { lock.withLock { _results } }
        set { lock.withLock { _results = newValue } }
    }

    var calls: [String] { lock.withLock { _calls } }
    /// The calls that asked for the crash-free users by version.
    var versionCalls: [String] { lock.withLock { _versionCalls } }

    func fetchWidgetSummary(projectId: String, includesVersionStability: Bool) async throws -> AnalyticsWidgetSummary {
        let result = lock.withLock { () -> Result<AnalyticsWidgetSummary, Error> in
            _calls.append(projectId)
            if includesVersionStability { _versionCalls.append(projectId) }
            return _results[projectId] ?? .success(MockWidgetSummaryFetcher.summary())
        }
        return try result.get()
    }

    static func summary(dau: Int = 10, realtime: Int = 4, crashFree: Double = 0.999) -> AnalyticsWidgetSummary {
        var active = AnalyticsActiveUsers()
        active.points = [ActiveUsersPoint(date: Date(timeIntervalSince1970: 1_800_000_000), value: dau, series: .dau)]
        active.currentDAU = dau
        active.currentWAU = dau * 3
        active.currentMAU = dau * 7
        return AnalyticsWidgetSummary(
            activeUsers: active,
            realtime: AnalyticsRealtime(totalUsers: realtime, usersPerMinute: Array(repeating: 1, count: 30)),
            crashFreeUsersRate: crashFree
        )
    }
}

@MainActor
final class MockWidgetAccessChecker: FirebaseAnalyticsWidgetAccessChecking {
    var accountsNeedingAccess: Set<String> = []

    func access(for account: AccountModel) -> FirebaseAnalyticsWidgetAccess {
        accountsNeedingAccess.contains(account.id) ? .needsAccess : .ready
    }
}

/// A mutable clock for throttling tests.
final class WidgetRefreshTestClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(minutes: Double) { now = now.addingTimeInterval(minutes * 60) }
}

// MARK: - Tests

/// `FirebaseAnalyticsWidgetRefresher`: the project list (no network), the
/// throttled parallel refresh, partial failures, Google sign-ins without the
/// Analytics scope, and what the screens record.
@MainActor
final class FirebaseAnalyticsWidgetRefresherTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var fetcher: MockWidgetSummaryFetcher!
    private var access: MockWidgetAccessChecker!
    private var clock: WidgetRefreshTestClock!
    private var directory: URL!
    private var reloads = 0
    private var factoryCalls: [String] = []

    private let service = AccountModel(id: "fb", name: "Northwind", providerType: .firebase)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        fetcher = MockWidgetSummaryFetcher()
        access = MockWidgetAccessChecker()
        clock = WidgetRefreshTestClock()
        reloads = 0
        factoryCalls = []
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FirebaseAnalyticsWidgetRefresherTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try await storage.save(service, id: service.id)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        storage = nil
        fetcher = nil
        access = nil
        try await super.tearDown()
    }

    private var fileURL: URL { directory.appendingPathComponent(FirebaseAnalyticsWidgetSnapshotStore.fileName) }

    private func makeSUT() -> FirebaseAnalyticsWidgetRefresher {
        FirebaseAnalyticsWidgetRefresher(
            storage: storage,
            keychain: MockKeyStorable(),
            accessChecker: access,
            fetcherFactory: { [unowned self] account in
                self.factoryCalls.append(account.id)
                return self.fetcher
            },
            fileURL: { [directory] in directory?.appendingPathComponent(FirebaseAnalyticsWidgetSnapshotStore.fileName) },
            reloadTimelines: { [unowned self] in self.reloads += 1 },
            now: { [clock] in clock!.now }
        )
    }

    private func target(_ projectId: String, account: AccountModel? = nil) -> HomeWidgetFirebaseTarget {
        HomeWidgetFirebaseTarget(accountId: (account ?? service).id, projectId: projectId, displayName: projectId.capitalized)
    }

    private func stored() -> FirebaseAnalyticsWidgetSnapshot? {
        FirebaseAnalyticsWidgetSnapshotStore.load(from: fileURL)
    }

    private func seed(_ projects: [FirebaseAnalyticsWidgetProject]) throws {
        try FirebaseAnalyticsWidgetSnapshotStore.save(
            FirebaseAnalyticsWidgetSnapshot(generatedAt: clock.now, firebaseAccountCount: 1, projects: projects), to: fileURL
        )
    }

    private func oldMetrics(dau: Int = 1) -> FirebaseAnalyticsWidgetMetrics {
        FirebaseAnalyticsWidgetMetrics(
            updatedAt: clock.now.addingTimeInterval(-3600), realtimeTotal: 1, realtimePerMinute: [1],
            dau: dau, wau: 2, mau: 3, dauSeries: [1, 2], crashFreeRate: 0.9
        )
    }

    // MARK: - Project list

    func testProjectsComeFromScopeGrowthCachePinnedWidgetsAndThePreviousSnapshot() async throws {
        let scoped = AccountModel(id: "scoped", name: "Scoped", providerType: .firebase, appsBundles: ["only-this"], authMethod: .googleSignIn)
        try await storage.save(scoped, id: scoped.id)
        try await GrowthRepository(storage: storage).saveProjects(
            [GrowthProject(origin: RecordOrigin(accountId: service.id, provider: .firebase, externalId: "growth-1"),
                           name: "Growth One", apps: [], region: nil, details: nil)],
            scope: GrowthScope(account: service)
        )
        try seed([
            FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "previous", displayName: "Previous", metrics: oldMetrics()),
            FirebaseAnalyticsWidgetProject(accountId: "deleted", projectId: "gone", displayName: "Gone")
        ])

        let snapshot = await makeSUT().syncProjects(pinned: [target("pinned"), target("outside", account: scoped)])

        XCTAssertEqual(snapshot.firebaseAccountCount, 2)
        XCTAssertEqual(Set(snapshot.projects.map(\.id)), [
            FirebaseAnalyticsWidgetProject.id(accountId: service.id, projectId: "growth-1"),
            FirebaseAnalyticsWidgetProject.id(accountId: service.id, projectId: "pinned"),
            FirebaseAnalyticsWidgetProject.id(accountId: service.id, projectId: "previous"),
            FirebaseAnalyticsWidgetProject.id(accountId: scoped.id, projectId: "only-this")
        ], "a deleted account's projects and a project outside the scope are dropped")
        let growth = try XCTUnwrap(snapshot.project(accountId: service.id, projectId: "growth-1"))
        XCTAssertEqual(growth.displayName, "Growth One")
        XCTAssertEqual(growth.accountName, "Northwind")
        XCTAssertEqual(growth.deepLink.flatMap(URL.init(string:)).flatMap(DeepLink.init(url:)),
                       .analyticsDashboard(accountId: service.id, projectId: "growth-1"))
        XCTAssertNotNil(snapshot.project(accountId: service.id, projectId: "previous")?.metrics, "numbers already fetched are kept")
        XCTAssertEqual(snapshot.projects.map(\.displayName), snapshot.projects.map(\.displayName).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        XCTAssertEqual(stored(), snapshot.withGeneratedAt(stored()?.generatedAt))
        XCTAssertEqual(reloads, 1)
        XCTAssertTrue(fetcher.calls.isEmpty, "the project list never calls the network")
    }

    func testAnUnchangedListIsNotWrittenAgain() async {
        let sut = makeSUT()
        await sut.syncProjects(pinned: [target("p1")])
        await sut.syncProjects(pinned: [target("p1")])

        XCTAssertEqual(reloads, 1)
    }

    func testNoFirebaseAccountIsWrittenSoTheWidgetsCanSaySo() async throws {
        try await storage.delete(AccountModel.self, id: service.id)

        let snapshot = await makeSUT().syncProjects(pinned: [])

        XCTAssertEqual(snapshot.firebaseAccountCount, 0)
        XCTAssertEqual(stored()?.hasNoFirebaseAccount, true)
    }

    func testUnreadableAccountsKeepThePreviousSnapshot() async throws {
        try seed([FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "p1", displayName: "P1")])
        await storage.failFetchAll(AccountModel.self)

        let snapshot = await makeSUT().syncProjects(pinned: [])

        XCTAssertEqual(snapshot.projects.map(\.projectId), ["p1"])
        XCTAssertEqual(snapshot.firebaseAccountCount, 1, "never claims no account on a read error")
    }

    // MARK: - Refresh

    func testRefreshFetchesPinnedAndAlreadyFetchedProjectsOnly() async throws {
        try seed([
            FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "fetched", displayName: "Fetched", metrics: oldMetrics()),
            FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "listed", displayName: "Listed")
        ])

        await makeSUT().refresh(pinned: [target("pinned")])

        XCTAssertEqual(Set(fetcher.calls), ["pinned", "fetched"])
        let snapshot = try XCTUnwrap(stored())
        XCTAssertEqual(snapshot.project(accountId: service.id, projectId: "pinned")?.metrics?.dau, 10)
        XCTAssertEqual(snapshot.project(accountId: service.id, projectId: "pinned")?.metrics?.updatedAt, clock.now)
        XCTAssertNil(snapshot.project(accountId: service.id, projectId: "listed")?.metrics)
        XCTAssertGreaterThanOrEqual(reloads, 1)
    }

    func testEachProjectIsFetchedAtMostEveryFifteenMinutes() async {
        let sut = makeSUT()
        await sut.refresh(pinned: [target("p1")])
        XCTAssertEqual(fetcher.calls, ["p1"])

        clock.advance(minutes: 5)
        await sut.refresh(pinned: [target("p1")])
        XCTAssertEqual(fetcher.calls, ["p1"], "throttled")

        clock.advance(minutes: 11)
        await sut.refresh(pinned: [target("p1")])
        XCTAssertEqual(fetcher.calls, ["p1", "p1"], "15 minutes later it fetches again")
    }

    func testFreshNumbersFromAnotherWriterAreNotFetchedAgain() async throws {
        var fresh = oldMetrics()
        fresh.updatedAt = clock.now.addingTimeInterval(-60)
        try seed([FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "p1", displayName: "P1", metrics: fresh)])

        await makeSUT().refresh(pinned: [target("p1")])

        XCTAssertTrue(fetcher.calls.isEmpty)
    }

    func testAFailingProjectKeepsItsPreviousNumbersAndOthersStillRefresh() async throws {
        try seed([
            FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "failing", displayName: "Failing", metrics: oldMetrics(dau: 77))
        ])
        fetcher.results = ["failing": .failure(MockWidgetSummaryFetcher.Failure())]

        await makeSUT().refresh(pinned: [target("ok"), target("failing")])

        let snapshot = try XCTUnwrap(stored())
        XCTAssertEqual(snapshot.project(accountId: service.id, projectId: "failing")?.metrics, oldMetrics(dau: 77))
        XCTAssertEqual(snapshot.project(accountId: service.id, projectId: "ok")?.metrics?.dau, 10)
        XCTAssertNil(snapshot.project(accountId: service.id, projectId: "failing")?.needsAccess, "a plain failure is no access problem")
    }

    func testCrashFreeUsersByVersionAreStoredAndAFailedReportKeepsThePreviousOnes() async throws {
        let stability = FirebaseVersionStability(
            fetchedAt: clock.now,
            current: [FirebaseVersionStabilityRow(appVersion: "2.5.9", platform: "iOS", activeUsers: 400, crashFreeRate: 0.96)],
            previous: []
        )
        var summary = MockWidgetSummaryFetcher.summary()
        summary.versionStability = stability
        fetcher.results = ["p1": .success(summary)]
        let sut = makeSUT()

        await sut.refresh(pinned: [target("p1")])
        XCTAssertEqual(stored()?.project(accountId: service.id, projectId: "p1")?.versionStability, stability)

        fetcher.results = ["p1": .success(MockWidgetSummaryFetcher.summary())]
        clock.advance(minutes: 16)
        await sut.refresh(pinned: [target("p1")])
        await sut.syncProjects(pinned: [target("p1")])
        XCTAssertEqual(fetcher.calls, ["p1", "p1"])
        XCTAssertEqual(stored()?.project(accountId: service.id, projectId: "p1")?.versionStability, stability,
                       "No per-version report this time: the previous one stays, also through a project list rebuild")
    }

    func testCrashFreeUsersByVersionAreAskedAtMostEverySixHours() async throws {
        var summary = MockWidgetSummaryFetcher.summary()
        summary.versionStability = FirebaseVersionStability(fetchedAt: clock.now, current: [], previous: [])
        fetcher.results = ["p1": .success(summary)]
        let sut = makeSUT()

        await sut.refresh(pinned: [target("p1")])
        XCTAssertEqual(fetcher.versionCalls, ["p1"], "The first refresh asks for it")

        for _ in 0..<4 {
            clock.advance(minutes: 16)
            await sut.refresh(pinned: [target("p1")])
        }
        XCTAssertEqual(fetcher.calls.count, 5, "The numbers refresh every 15 minutes")
        XCTAssertEqual(fetcher.versionCalls, ["p1"], "The per-version report waits its own 6 hours")

        clock.advance(minutes: 6 * 60)
        await sut.refresh(pinned: [target("p1")])
        XCTAssertEqual(fetcher.versionCalls, ["p1", "p1"], "6 hours later it is asked again")
    }

    func testAFailedVersionReportWaitsSixHoursToo() async throws {
        let sut = makeSUT()

        await sut.refresh(pinned: [target("p1")])
        XCTAssertNil(stored()?.project(accountId: service.id, projectId: "p1")?.versionStability, "The report failed (none in the summary)")
        clock.advance(minutes: 16)
        await sut.refresh(pinned: [target("p1")])

        XCTAssertEqual(fetcher.calls, ["p1", "p1"])
        XCTAssertEqual(fetcher.versionCalls, ["p1"], "No retry of the per-version report on every refresh")
    }

    func testAFailedAttemptIsThrottledToo() async {
        fetcher.results = ["p1": .failure(MockWidgetSummaryFetcher.Failure())]
        let sut = makeSUT()

        await sut.refresh(pinned: [target("p1")])
        clock.advance(minutes: 1)
        await sut.refresh(pinned: [target("p1")])

        XCTAssertEqual(fetcher.calls, ["p1"])
    }

    func testAGoogleSignInWithoutAnalyticsAccessIsSkippedSilently() async throws {
        try seed([FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "p1", displayName: "P1", metrics: oldMetrics(dau: 5))])
        access.accountsNeedingAccess = [service.id]

        await makeSUT().refresh(pinned: [target("p1")])

        XCTAssertTrue(fetcher.calls.isEmpty, "no request, and no prompt")
        XCTAssertTrue(factoryCalls.isEmpty, "no credentials read either")
        let project = try XCTUnwrap(stored()?.project(accountId: service.id, projectId: "p1"))
        XCTAssertEqual(project.needsAccess, true)
        XCTAssertEqual(project.metrics?.dau, 5, "the previous numbers stay")
    }

    func testAnExpiredGoogleSignInFoundByTheRequestMarksTheProject() async throws {
        fetcher.results = ["p1": .failure(GoogleAuthError.invalidGrant)]

        await makeSUT().refresh(pinned: [target("p1")])

        XCTAssertEqual(stored()?.project(accountId: service.id, projectId: "p1")?.needsAccess, true)
    }

    func testAccessGrantedAgainClearsTheFlag() async throws {
        try seed([FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "p1", displayName: "P1", needsAccess: true)])

        await makeSUT().refresh(pinned: [target("p1")])

        XCTAssertNil(stored()?.project(accountId: service.id, projectId: "p1")?.needsAccess)
        XCTAssertEqual(fetcher.calls, ["p1"])
    }

    func testOverlappingRefreshesShareOneRun() async {
        let sut = makeSUT()

        async let first: Void = sut.refresh(pinned: [target("p1")])
        async let second: Void = sut.refresh(pinned: [target("p1")])
        _ = await (first, second)

        XCTAssertEqual(fetcher.calls, ["p1"])
    }

    // MARK: - Recording

    func testTheDashboardRecordsItsNumbersAndTheyAreNotFetchedAgain() async throws {
        let sut = makeSUT()

        await sut.record(MockWidgetSummaryFetcher.summary(dau: 321), projectId: "p1", displayName: "Project One", account: service)

        let project = try XCTUnwrap(stored()?.project(accountId: service.id, projectId: "p1"))
        XCTAssertEqual(project.displayName, "Project One")
        XCTAssertEqual(project.metrics?.dau, 321)
        XCTAssertEqual(project.deepLink.flatMap(URL.init(string:)).flatMap(DeepLink.init(url:)),
                       .analyticsDashboard(accountId: service.id, projectId: "p1"))
        XCTAssertEqual(reloads, 1)

        await sut.refresh(pinned: [target("p1")])
        XCTAssertTrue(fetcher.calls.isEmpty, "just recorded: throttled")
    }

    func testTheProjectListReplacesTheAccountsProjectsKeepingTheirNumbers() async throws {
        try seed([
            FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "kept", displayName: "Old name", metrics: oldMetrics(dau: 9)),
            FirebaseAnalyticsWidgetProject(accountId: service.id, projectId: "removed", displayName: "Removed"),
            FirebaseAnalyticsWidgetProject(accountId: "other", projectId: "x", displayName: "Other account")
        ])

        await makeSUT().recordProjects([
            FirebaseProjectModel(id: "kept", displayName: "Kept", projectId: "kept"),
            FirebaseProjectModel(id: "new", displayName: "New", projectId: "new"),
            FirebaseProjectModel(id: "–", displayName: "No id", projectId: "–")
        ], account: service)

        let snapshot = try XCTUnwrap(stored())
        XCTAssertEqual(Set(snapshot.projects.map(\.projectId)), ["kept", "new", "x"])
        XCTAssertEqual(snapshot.project(accountId: service.id, projectId: "kept")?.displayName, "Kept")
        XCTAssertEqual(snapshot.project(accountId: service.id, projectId: "kept")?.metrics?.dau, 9)
    }
}

/// `FirebaseAnalyticsWidgetAccessChecker`: local state only.
@MainActor
final class FirebaseAnalyticsWidgetAccessCheckerTests: XCTestCase {

    private struct NoExpiredSignIns: ExpiredSignInResolving {
        var expired = false
        func expiredSignIns(in accounts: [AccountModel]) -> [ExpiredSignIn] {
            guard expired, let account = accounts.first else { return [] }
            return [ExpiredSignIn(provider: .google(loginId: "user-1"), login: "dev@example.com",
                                  accounts: [ExpiredSignIn.Account(id: account.id, name: account.name, providerType: account.providerType)])]
        }
    }

    private let account = AccountModel(id: "fb", name: "Firebase", providerType: .firebase)

    func testAServiceAccountIsReady() {
        let keychain = MockKeyStorable()
        keychain.setObject(FirebaseCredentials(serviceAccountJSON: "{}"), forKey: "credentials.\(account.id)")
        let sut = FirebaseAnalyticsWidgetAccessChecker(keychain: keychain, googleAuth: MockGoogleAuthService(), signInExpiry: NoExpiredSignIns())

        XCTAssertEqual(sut.access(for: account), .ready)
    }

    func testAGoogleSignInNeedsTheAnalyticsScope() {
        let keychain = MockKeyStorable()
        keychain.setObject(FirebaseCredentials(googleLoginId: "user-1"), forKey: "credentials.\(account.id)")
        let auth = MockGoogleAuthService()
        auth.logins["user-1"] = GoogleLogin(loginId: "user-1", email: nil, grantedScopes: Set(GoogleOAuthScope.signIn))
        let sut = FirebaseAnalyticsWidgetAccessChecker(keychain: keychain, googleAuth: auth, signInExpiry: NoExpiredSignIns())

        XCTAssertEqual(sut.access(for: account), .needsAccess)

        auth.logins["user-1"] = GoogleLogin(loginId: "user-1", email: nil,
                                            grantedScopes: Set(GoogleOAuthScope.signIn + [GoogleSensitiveScopeFeature.analytics.scope]))
        XCTAssertEqual(sut.access(for: account), .ready)
    }

    func testAnExpiredGoogleSignInNeedsAccess() {
        let keychain = MockKeyStorable()
        keychain.setObject(FirebaseCredentials(googleLoginId: "user-1"), forKey: "credentials.\(account.id)")
        let auth = MockGoogleAuthService()
        auth.logins["user-1"] = GoogleLogin(loginId: "user-1", email: nil,
                                            grantedScopes: Set(GoogleOAuthScope.signIn + [GoogleSensitiveScopeFeature.analytics.scope]))
        let sut = FirebaseAnalyticsWidgetAccessChecker(keychain: keychain, googleAuth: auth, signInExpiry: NoExpiredSignIns(expired: true))

        XCTAssertEqual(sut.access(for: account), .needsAccess)
    }
}

private extension FirebaseAnalyticsWidgetSnapshot {
    /// The same snapshot with another write time (the refresher stamps it).
    func withGeneratedAt(_ date: Date?) -> FirebaseAnalyticsWidgetSnapshot {
        var copy = self
        copy.generatedAt = date ?? generatedAt
        return copy
    }
}
