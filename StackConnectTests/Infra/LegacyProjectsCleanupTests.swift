import XCTest
@testable import StackConnect

/// `LegacyProjectsCleanup`: what the removed Projects feature stored is
/// deleted once, and nothing else.
@MainActor
final class LegacyProjectsCleanupTests: XCTestCase {

    /// Shaped like the removed types' rows; the storage keys rows by type
    /// name, so these are stored exactly as the old ones were.
    private enum Stored {
        struct ProjectModel: Codable { let id: String; let name: String }
        struct ProjectWidgetCacheEntry: Codable { let key: String }
    }

    private var storage: MockPersistentStorable!
    private var defaults: UserDefaults!
    private var appGroupDefaults: UserDefaults!
    private var directory: URL!
    private var defaultsSuites: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        defaults = makeDefaults()
        appGroupDefaults = makeDefaults()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-projects-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        for suite in defaultsSuites { UserDefaults().removePersistentDomain(forName: suite) }
        defaultsSuites = []
        storage = nil
        try await super.tearDown()
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "LegacyProjectsCleanupTests.\(UUID().uuidString)"
        defaultsSuites.append(suite)
        return UserDefaults(suiteName: suite) ?? .standard
    }

    private func makeSUT() -> LegacyProjectsCleanup {
        var sut = LegacyProjectsCleanup(storage: storage)
        sut.defaults = defaults
        sut.appGroupDefaults = appGroupDefaults
        sut.appGroupDirectory = directory
        return sut
    }

    private var snapshotURL: URL { directory.appendingPathComponent(LegacyProjectsCleanup.snapshotFileName) }

    private func seedLegacyData() async throws {
        try await storage.save(Stored.ProjectModel(id: "p1", name: "Trailhead"), id: "project.p1")
        try await storage.save(Stored.ProjectModel(id: "p2", name: "Amperia"), id: "project.p2")
        try await storage.save(Stored.ProjectWidgetCacheEntry(key: "testflight.a.b"), id: "projectwidget.testflight.a.b")
        try Data("{}".utf8).write(to: snapshotURL)
        appGroupDefaults.set(true, forKey: LegacyProjectsCleanup.sharedFlagKey)
    }

    func testTheStandInTypesAreNamedLikeTheRemovedOnes() {
        XCTAssertEqual(String(describing: LegacyProjectsCleanup.Legacy.ProjectModel.self), "ProjectModel")
        XCTAssertEqual(String(describing: LegacyProjectsCleanup.Legacy.ProjectWidgetCacheEntry.self), "ProjectWidgetCacheEntry")
    }

    func testRemovesTheProjectsTheirWidgetCacheSnapshotAndSharedFlag() async throws {
        try await seedLegacyData()

        let ran = await makeSUT().runIfNeeded()

        XCTAssertTrue(ran)
        let projects = try await storage.fetchAll(Stored.ProjectModel.self)
        let caches = try await storage.fetchAll(Stored.ProjectWidgetCacheEntry.self)
        XCTAssertTrue(projects.isEmpty)
        XCTAssertTrue(caches.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshotURL.path))
        XCTAssertNil(appGroupDefaults.object(forKey: LegacyProjectsCleanup.sharedFlagKey))
        XCTAssertTrue(makeSUT().isDone)
    }

    func testKeepsEverythingElse() async throws {
        try await seedLegacyData()
        let account = AccountModel(name: "Team", providerType: .apple)
        try await storage.save(account, id: account.id)
        let app = AppModel(id: "a1", name: "Trailhead", bundleId: "com.northwind.trailhead", accountId: account.id)
        try await storage.save(app, id: app.id)
        let otherFile = directory.appendingPathComponent("FirebaseAnalyticsWidgets.json")
        try Data("{}".utf8).write(to: otherFile)
        appGroupDefaults.set(true, forKey: "sharedFeatureFlag.googlePlayAccounts")

        await makeSUT().runIfNeeded()

        let accounts = try await storage.fetchAll(AccountModel.self)
        let apps = try await storage.fetchAll(AppModel.self)
        XCTAssertEqual(accounts.map(\.id), [account.id])
        XCTAssertEqual(apps.map(\.id), ["a1"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: otherFile.path))
        XCTAssertTrue(appGroupDefaults.bool(forKey: "sharedFeatureFlag.googlePlayAccounts"))
    }

    func testRunsOnlyOnce() async throws {
        let first = await makeSUT().runIfNeeded()
        // Data written after the cleanup (e.g. by the new Projects under
        // another type name) is never touched again.
        try await storage.save(Stored.ProjectModel(id: "p9", name: "Later"), id: "project.p9")

        let second = await makeSUT().runIfNeeded()

        XCTAssertTrue(first)
        XCTAssertFalse(second)
        let projects = try await storage.fetchAll(Stored.ProjectModel.self)
        XCTAssertEqual(projects.map(\.id), ["p9"])
    }

    func testWorksWithoutAnAppGroup() async throws {
        try await storage.save(Stored.ProjectModel(id: "p1", name: "Trailhead"), id: "project.p1")
        var sut = makeSUT()
        sut.appGroupDirectory = nil
        sut.appGroupDefaults = nil

        let ran = await sut.runIfNeeded()

        XCTAssertTrue(ran)
        let projects = try await storage.fetchAll(Stored.ProjectModel.self)
        XCTAssertTrue(projects.isEmpty)
    }
}
