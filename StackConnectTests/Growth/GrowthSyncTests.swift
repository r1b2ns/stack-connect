import XCTest
import StackProtocols
@testable import StackConnect

/// The Growth sync leg: scope, what it fetches, what it keeps on failure, and
/// the `accountCategories` gate of the app sync.
@MainActor
final class GrowthSyncTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var adapter: MockGrowthAdapter!
    private var repository: GrowthRepository!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        adapter = MockGrowthAdapter()
        repository = GrowthRepository(storage: storage)
    }

    override func tearDown() async throws {
        repository = nil
        adapter = nil
        storage = nil
        try await super.tearDown()
    }

    private typealias F = GrowthFixtures

    private func run(
        account: AccountModel = F.account(),
        options: GrowthSyncOptions = GrowthSyncOptions(),
        mode: SyncMode = .full,
        adapter: MockGrowthAdapter?? = .none
    ) async -> SyncChange {
        let chosen: MockGrowthAdapter? = adapter ?? self.adapter
        // The sync drops the writes of an account that no longer exists.
        try? await storage.save(account, id: account.id)
        return await GrowthAccountSync(account: account, adapter: chosen, options: options, storage: storage, mode: mode).run()
    }

    // MARK: - Scope

    func testScopedAccountOnlyStoresItsProjectsAndTheirRecords() async throws {
        let alpha = F.project("alpha"), beta = F.project("beta")
        adapter.projectsResult = .success([alpha, beta])
        adapter.documents = [alpha.id: .success(F.document(project: alpha)), beta.id: .success(F.document(project: beta))]
        adapter.metricsResults = [alpha.id: .success([F.series(project: alpha)]), beta.id: .success([F.series(project: beta)])]

        let change = await run(account: F.account(projects: ["alpha"]))

        XCTAssertTrue(change.failedAccountIds.isEmpty)
        let projects = try await repository.projects(accountId: F.accountId)
        XCTAssertEqual(projects.map(\.id), ["acc.alpha"])
        XCTAssertEqual(adapter.calls, ["projects", "flags:alpha", "metrics:alpha"], "Nothing is fetched for a project outside the scope")
        let flags = try await repository.document(for: alpha).flags
        XCTAssertEqual(flags.map(\.key), ["banner", "limit"])
        let betaDocument = try await repository.document(for: beta)
        XCTAssertTrue(betaDocument.flags.isEmpty)
        let series = try await repository.metrics(for: alpha)
        XCTAssertEqual(series.count, 1)
    }

    func testScopeFiltersRecordsOfOtherProjects() {
        let scope = GrowthScope(account: F.account(projects: ["alpha"]))

        XCTAssertTrue(scope.allows(projectId: "acc.alpha"))
        XCTAssertFalse(scope.allows(projectId: "acc.beta"))
        XCTAssertFalse(scope.allows(projectId: "other.alpha"), "Another account's record")
        XCTAssertTrue(GrowthScope(account: F.account()).allows(projectId: "acc.anything"), "No scope: every project")
        XCTAssertTrue(GrowthScope(account: F.account(projects: [])).allows(projectExternalId: "x"), "Empty scope: every project")
    }

    // MARK: - What is fetched

    func testMissingScopesSkipFlagsAndMetrics() async {
        let alpha = F.project("alpha")
        adapter.projectsResult = .success([alpha])

        _ = await run(options: GrowthSyncOptions(includesFlags: false, includesMetrics: false))

        XCTAssertEqual(adapter.calls, ["projects"])
    }

    func testLightweightRunSkipsMetrics() async {
        let alpha = F.project("alpha")
        adapter.projectsResult = .success([alpha])
        adapter.documents = [alpha.id: .success(F.document(project: alpha))]

        _ = await run(mode: .lightweight)

        XCTAssertEqual(adapter.calls, ["projects", "flags:alpha"])
    }

    // MARK: - Failures

    func testFailedFlagsKeepTheProjectsCache() async throws {
        let alpha = F.project("alpha")
        adapter.projectsResult = .success([alpha])
        adapter.documents = [alpha.id: .success(F.document(project: alpha))]
        _ = await run()
        adapter.documents = [alpha.id: .failure(URLError(.notConnectedToInternet))]

        let change = await run()

        XCTAssertTrue(change.failedAccountIds.isEmpty, "A project's flags failing doesn't fail the leg")
        let flags = try await repository.document(for: alpha).flags
        XCTAssertEqual(flags.count, 2, "Cache kept")
    }

    func testFailedProjectsFailTheLegAndKeepTheCache() async throws {
        adapter.projectsResult = .success([F.project("alpha")])
        _ = await run()
        adapter.projectsResult = .failure(URLError(.notConnectedToInternet))

        let change = await run()

        XCTAssertEqual(change.failedAccountIds, [F.accountId])
        let projects = try await repository.projects(accountId: F.accountId)
        XCTAssertEqual(projects.count, 1)
        let metadata: SyncMetadata? = try await storage.fetch(SyncMetadata.self, id: "sync.account.\(F.accountId)")
        XCTAssertNotNil(metadata?.lastError)
    }

    func testMissingCredentialsFailTheLeg() async {
        let change = await run(adapter: .some(nil))

        XCTAssertEqual(change.failedAccountIds, [F.accountId])
        XCTAssertEqual(change.failureCategories, [.invalidCredentials])
    }

    func testRemovedProjectTakesItsRecordsAlong() async throws {
        let alpha = F.project("alpha"), beta = F.project("beta")
        adapter.projectsResult = .success([alpha, beta])
        adapter.documents = [alpha.id: .success(F.document(project: alpha)), beta.id: .success(F.document(project: beta))]
        _ = await run()
        adapter.projectsResult = .success([alpha])

        _ = await run()

        let betaDocument = try await repository.document(for: beta)
        XCTAssertTrue(betaDocument.flags.isEmpty)
        XCTAssertTrue(betaDocument.audiences.isEmpty)
        let alphaDocument = try await repository.document(for: alpha)
        XCTAssertEqual(alphaDocument.flags.count, 2)
    }

    // MARK: - Annotations

    func testAnnotationsSurviveAResync() async throws {
        let alpha = F.project("alpha")
        adapter.projectsResult = .success([alpha])
        _ = await run()
        try await repository.annotate(alpha) { $0.isFavorite = true; $0.menuOrder = ["metrics", "flags"] }

        _ = await run()

        let annotation = try await repository.annotation(for: alpha)
        XCTAssertEqual(annotation?.isFavorite, true)
        XCTAssertEqual(annotation?.menuOrder, ["metrics", "flags"])
    }

    // MARK: - Options

    func testServiceAccountSyncsEverything() {
        let keychain = MockKeyStorable()
        let account = F.account()
        keychain.setObject(FirebaseCredentials(serviceAccountJSON: "{}"), forKey: "credentials.\(account.id)")

        XCTAssertEqual(GrowthSyncOptions.options(for: account, keychain: keychain, auth: MockGoogleAuthService()), GrowthSyncOptions())
    }

    func testGoogleSignInSyncsOnlyWhatItGranted() {
        let keychain = MockKeyStorable()
        let account = GoogleSignInFirebaseFixtures.account()
        GoogleSignInFirebaseFixtures.storeCredentials(for: account, in: keychain)

        let none = GrowthSyncOptions.options(for: account, keychain: keychain, auth: GoogleSignInFirebaseFixtures.auth())
        let remoteConfig = GrowthSyncOptions.options(for: account, keychain: keychain,
                                                     auth: GoogleSignInFirebaseFixtures.auth(extraScopes: [GoogleOAuthScope.cloudPlatform]))

        XCTAssertEqual(none, GrowthSyncOptions(includesFlags: false, includesMetrics: false))
        XCTAssertEqual(remoteConfig, GrowthSyncOptions(includesFlags: true, includesMetrics: false))
    }

    // MARK: - App sync gate

    func testAppSyncCoversFirebaseOnlyWhileTheFlagIsOn() {
        let firebase = F.account()
        let apple = AccountModel(name: "ASC", providerType: .apple)

        XCTAssertFalse(SyncService.isSynced(firebase, featureFlags: .testing(accountCategories: false)))
        XCTAssertTrue(SyncService.isSynced(firebase, featureFlags: .testing(accountCategories: true)))
        XCTAssertTrue(SyncService.isSynced(apple, featureFlags: .testing(accountCategories: false)))
    }

    func testSyncServiceRunsTheGrowthLegWhileTheFlagIsOn() async throws {
        let alpha = F.project("alpha")
        adapter.projectsResult = .success([alpha])
        adapter.documents = [alpha.id: .success(F.document(project: alpha))]
        let account = F.account()
        try await storage.save(account, id: account.id)
        let adapter = self.adapter
        var asked: [String] = []
        let sut = SyncService(
            storage: storage,
            keychain: MockKeyStorable(),
            growthAdapterFactory: { account in
                asked.append(account.id)
                return (adapter as (any GrowthServiceAdapter)?, GrowthSyncOptions())
            },
            widgetSnapshotWriter: { _ in },
            analytics: MockAnalyticsTracker(),
            featureFlags: .testing(accountCategories: true)
        )

        await sut.syncAll().value

        XCTAssertEqual(asked, [account.id])
        XCTAssertEqual(adapter?.calls.first, "projects")
        let projects = try await repository.projects(accountId: account.id)
        XCTAssertEqual(projects.map(\.id), ["acc.alpha"])
        // The review prompt's count covers store accounts only, as before
        // Growth accounts were synced.
        XCTAssertEqual(sut.state.lastRunAccountCount, 0)
    }

    func testSyncServiceSkipsFirebaseWhileTheFlagIsOff() async throws {
        let account = F.account()
        try await storage.save(account, id: account.id)
        var asked = false
        let sut = SyncService(
            storage: storage,
            keychain: MockKeyStorable(),
            growthAdapterFactory: { _ in
                asked = true
                return (nil, GrowthSyncOptions())
            },
            widgetSnapshotWriter: { _ in },
            analytics: MockAnalyticsTracker(),
            featureFlags: .testing(accountCategories: false)
        )

        await sut.syncAll().value

        XCTAssertFalse(asked)
        let projects = try await repository.projects(accountId: account.id)
        XCTAssertTrue(projects.isEmpty)
    }
}
