import XCTest
import StackProtocols
@testable import StackConnect

/// The unified app list: cache then refresh, scope, annotations seeded once
/// from the legacy fields and every toggle written back to them.
@MainActor
final class StoreAppListViewModelTests: XCTestCase {

    private typealias F = StoresFixtures

    private var storage: MockPersistentStorable!
    private var sync: MockStoresSync!
    private var analytics: MockAnalyticsTracker!
    private var widgetReloads = 0

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        sync = MockStoresSync()
        analytics = MockAnalyticsTracker()
        widgetReloads = 0
    }

    override func tearDown() async throws {
        storage = nil
        sync = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSut(account: AccountModel = F.account()) -> StoreAppListViewModel {
        StoreAppListViewModel(
            account: account,
            storage: storage,
            keychain: MockKeyStorable(),
            analytics: analytics,
            syncFactory: MockStoresSyncFactory(sync: sync),
            statusProvider: MockAccountStatusProvider(),
            reloadWidgets: { [weak self] in self?.widgetReloads += 1 }
        )
    }

    private func legacyAppModel(_ app: StoreApp, favorite: Bool = false, archived: Bool = false) async throws {
        let model = AppModel(id: app.origin.externalId, name: app.name, bundleId: app.identifier, accountId: F.accountId, isArchived: archived, isFavorite: favorite)
        try await storage.save(model, id: app.id)
    }

    // MARK: - Load

    func testLoadRefreshesTheAppsAndShowsThem() async throws {
        let storage = self.storage!
        sync.onCall = { _ in
            try? await NormalizedStore(storage: storage).replace([F.app("1", name: "Beta"), F.app("2", name: "Alpha")], for: F.accountId)
        }
        let sut = makeSut()

        await sut.load()

        XCTAssertEqual(sync.calls, ["apps"])
        XCTAssertEqual(sut.uiState.apps.map(\.name), ["Alpha", "Beta"])
        XCTAssertNil(sut.uiState.error)
        XCTAssertFalse(sut.uiState.isLoading)
    }

    func testScopedAccountListsOnlyItsApps() async throws {
        try await NormalizedStore(storage: storage).replace([F.app("1", identifier: "com.a"), F.app("2", identifier: "com.b")], for: F.accountId)
        let sut = makeSut(account: F.account(bundles: ["com.a"]))

        await sut.loadCache()

        XCTAssertEqual(sut.uiState.apps.map(\.identifier), ["com.a"])
    }

    func testRefreshFailureKeepsTheCache() async throws {
        try await NormalizedStore(storage: storage).replace([F.app("1")], for: F.accountId)
        sync.error = URLError(.timedOut)
        let sut = makeSut()

        await sut.load()
        await sut.refresh()

        XCTAssertEqual(sut.uiState.apps.count, 1)
        XCTAssertNotNil(sut.uiState.error)
        XCTAssertEqual(analytics.trackedEvents.last, .action(.refresh, on: .storeAppList, result: .failure))
    }

    // MARK: - Annotations

    func testLegacyFlagsAreTheSourceOfTruthOnEveryLoad() async throws {
        let favorite = F.app("1"), archived = F.app("2"), plain = F.app("3")
        try await NormalizedStore(storage: storage).replace([favorite, archived, plain], for: F.accountId)
        try await legacyAppModel(favorite, favorite: true)
        try await legacyAppModel(archived, archived: true)
        let sut = makeSut()

        await sut.loadCache()

        XCTAssertTrue(sut.uiState.isFavorite(favorite))
        XCTAssertTrue(sut.uiState.isArchived(archived))
        XCTAssertFalse(sut.uiState.isFavorite(plain))
        XCTAssertEqual(sut.uiState.visibleApps.map(\.id), [favorite.id, plain.id], "Archived hidden")

        // The legacy model stays the source of truth: a later legacy change
        // (per-store screen, flag OFF) wins and is mirrored in the annotation.
        try await legacyAppModel(plain, favorite: true)
        await sut.loadCache()
        XCTAssertTrue(sut.uiState.isFavorite(plain))
        let stored = try await AnnotationStore(storage: storage).annotations(for: StoreApp.self, accountId: F.accountId)
        XCTAssertEqual(stored.count, 3, "Every app with a legacy model gets its annotation mirrored")
        XCTAssertEqual(stored[plain.id]?.isFavorite, true)
    }

    func testPlayAnnotationsAreSeededFromTheCachedList() async throws {
        let account = F.account(provider: .googlePlay)
        let app = F.app("com.acme.app", identifier: "com.acme.app", provider: .googlePlay)
        try await NormalizedStore(storage: storage).replace([app], for: F.accountId)
        var item = GooglePlayAppItem(id: "com.acme.app", packageName: "com.acme.app", title: "Acme", isManuallyAdded: false)
        item.isFavorite = true
        try await storage.save([item], id: GooglePlayAppItem.cacheKey(accountId: F.accountId))
        let sut = makeSut(account: account)

        await sut.loadCache()

        XCTAssertTrue(sut.uiState.isFavorite(app))
    }

    func testTogglesWriteTheAnnotationAndTheLegacyField() async throws {
        let app = F.app("1")
        try await NormalizedStore(storage: storage).replace([app], for: F.accountId)
        try await legacyAppModel(app)
        let sut = makeSut()
        await sut.loadCache()

        await sut.toggleFavorite(app)
        await sut.toggleArchive(app)

        XCTAssertTrue(sut.uiState.isFavorite(app))
        XCTAssertTrue(sut.uiState.isArchived(app))
        let legacy = try await storage.fetch(AppModel.self, id: app.id)
        XCTAssertEqual(legacy?.isFavorite, true, "Turning the flag OFF keeps the favorite")
        XCTAssertEqual(legacy?.isArchived, true, "Turning the flag OFF keeps the archive")
        let annotation = try await AnnotationStore(storage: storage).annotation(for: StoreApp.self, recordId: app.id)
        XCTAssertEqual(annotation?.isFavorite, true)
        XCTAssertEqual(widgetReloads, 1, "Archiving refreshes the widgets")
        XCTAssertTrue(analytics.trackedEvents.contains(.action(.toggleArchive, on: .storeAppList, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(true)])))
    }

    func testPlayTogglesWriteTheCachedList() async throws {
        let account = F.account(provider: .googlePlay)
        let app = F.app("com.acme.app", identifier: "com.acme.app", provider: .googlePlay)
        try await NormalizedStore(storage: storage).replace([app], for: F.accountId)
        try await storage.save([GooglePlayAppItem(id: "com.acme.app", packageName: "com.acme.app", title: nil, isManuallyAdded: false)], id: GooglePlayAppItem.cacheKey(accountId: F.accountId))
        let sut = makeSut(account: account)
        await sut.loadCache()

        await sut.toggleArchive(app)

        let items = try await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: F.accountId))
        XCTAssertEqual(items?.first?.isArchived, true)
    }

    // MARK: - Google Play manual apps

    func testManuallyAddedPlayAppsAreListedAndRemovable() async throws {
        let account = F.account(provider: .googlePlay)
        try await NormalizedStore(storage: storage).replace([F.app("com.acme.app", provider: .googlePlay)], for: F.accountId)
        try await storage.save([
            GooglePlayAppItem(id: "com.acme.app", packageName: "com.acme.app", title: nil, isManuallyAdded: false),
            GooglePlayAppItem(id: "com.manual", packageName: "com.manual", title: "Manual", isManuallyAdded: true)
        ], id: GooglePlayAppItem.cacheKey(accountId: F.accountId))
        let sut = makeSut(account: account)

        await sut.loadCache()

        let manual = try XCTUnwrap(sut.uiState.apps.first { $0.origin.externalId == "com.manual" })
        XCTAssertTrue(sut.uiState.canRemove(manual))
        XCTAssertEqual(sut.uiState.apps.count, 2)
        let stored = try await NormalizedStore(storage: storage).fetchAll(StoreApp.self, accountId: F.accountId)
        XCTAssertEqual(stored.count, 1, "Never stored as a cache record")

        await sut.removeApp(manual)

        XCTAssertEqual(sut.uiState.apps.count, 1)
    }

    func testSearchMatchesNameAndIdentifier() async throws {
        try await NormalizedStore(storage: storage).replace([F.app("1", identifier: "com.zeta", name: "Alpha"), F.app("2", identifier: "com.other", name: "Beta")], for: F.accountId)
        let sut = makeSut()
        await sut.loadCache()

        sut.uiState.searchQuery = "zeta"

        XCTAssertEqual(sut.uiState.visibleApps.map(\.name), ["Alpha"])
    }

    func testRowStatusFallsBackToTheLegacyAppStoreState() async throws {
        let app = F.app("1")
        try await NormalizedStore(storage: storage).replace([app], for: F.accountId)
        try await storage.save(AppModel(id: "1", name: "A", bundleId: app.identifier, accountId: F.accountId, appStoreState: .readyForSale, versionString: "2.0"), id: app.id)
        let sut = makeSut()

        await sut.loadCache()
        XCTAssertEqual(sut.uiState.summaries[app.id]?.status, .live)
        XCTAssertEqual(sut.uiState.summaries[app.id]?.version, "2.0")

        try await NormalizedStore(storage: storage).replace([F.release("v1", app: "1", status: .inReview)], for: F.accountId)
        await sut.loadCache()
        XCTAssertEqual(sut.uiState.summaries[app.id]?.status, .inReview, "The cached releases win")
    }
}
