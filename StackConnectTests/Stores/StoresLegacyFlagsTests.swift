import XCTest
@testable import StackConnect

/// Favorite / archived while the legacy models exist: they are the source of
/// truth on every load (the per-store screens, flag OFF, write only them);
/// the annotation mirrors them and is the fallback without a legacy model.
final class StoresLegacyFlagsTests: XCTestCase {

    private typealias F = StoresFixtures

    private var storage: MockPersistentStorable!
    private var repository: StoresRepository!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        repository = StoresRepository(storage: storage)
    }

    override func tearDown() async throws {
        repository = nil
        storage = nil
        try await super.tearDown()
    }

    private func saveAppModel(_ app: StoreApp, favorite: Bool, archived: Bool = false) async throws {
        let model = AppModel(id: app.origin.externalId, name: app.name, bundleId: app.identifier, accountId: F.accountId, isArchived: archived, isFavorite: favorite)
        try await storage.save(model, id: app.id)
    }

    /// Flag ON: favorite. Flag OFF: the per-store list unfavorites it (legacy
    /// only). Flag ON again: the app is not a favorite.
    func testFlagOnOffOnCycleFollowsTheLegacyModel() async throws {
        let app = F.app("1")
        try await saveAppModel(app, favorite: false)

        // ON
        _ = try await repository.annotations(for: [app], accountId: F.accountId)
        try await repository.setFavorite(true, app: app)
        let model = try await storage.fetch(AppModel.self, id: app.id)
        XCTAssertEqual(model?.isFavorite, true, "Toggles keep writing the legacy model")

        // OFF: the App Store list changes the legacy model only.
        try await saveAppModel(app, favorite: false, archived: true)

        // ON again
        let annotations = try await repository.annotations(for: [app], accountId: F.accountId)
        XCTAssertEqual(annotations[app.id]?.isFavorite, false)
        XCTAssertEqual(annotations[app.id]?.isArchived, true)
        let stored = try await AnnotationStore(storage: storage).annotation(for: StoreApp.self, recordId: app.id)
        XCTAssertEqual(stored?.isFavorite, false, "The drifted annotation is re-saved")
        XCTAssertEqual(stored?.isArchived, true)
    }

    func testGooglePlayCycleFollowsTheCachedList() async throws {
        let app = F.app("com.acme", identifier: "com.acme", provider: .googlePlay)
        let key = GooglePlayAppItem.cacheKey(accountId: F.accountId)
        try await storage.save([GooglePlayAppItem(id: "com.acme", packageName: "com.acme", title: "Acme", isManuallyAdded: false)], id: key)

        try await repository.setArchived(true, app: app)
        var items = try await storage.fetch([GooglePlayAppItem].self, id: key) ?? []
        XCTAssertEqual(items.first?.isArchived, true)

        items[0].isArchived = false
        try await storage.save(items, id: key)

        let annotations = try await repository.annotations(for: [app], accountId: F.accountId)
        XCTAssertEqual(annotations[app.id]?.isArchived, false)
    }

    func testAnAppWithoutLegacyModelKeepsItsAnnotation() async throws {
        let app = F.app("1")
        try await repository.setFavorite(true, app: app)

        let annotations = try await repository.annotations(for: [app], accountId: F.accountId)

        XCTAssertEqual(annotations[app.id]?.isFavorite, true, "The annotation is the fallback")
    }

    func testConcurrentPlayTogglesKeepBothChanges() async throws {
        let one = F.app("com.one", identifier: "com.one", provider: .googlePlay)
        let two = F.app("com.two", identifier: "com.two", provider: .googlePlay)
        let key = GooglePlayAppItem.cacheKey(accountId: F.accountId)
        try await storage.save([
            GooglePlayAppItem(id: "com.one", packageName: "com.one", title: nil, isManuallyAdded: false),
            GooglePlayAppItem(id: "com.two", packageName: "com.two", title: nil, isManuallyAdded: false)
        ], id: key)
        let legacy = StoresLegacyStore(storage: storage)

        async let first: Void = legacy.write(app: one, isFavorite: true)
        async let second: Void = legacy.write(app: two, isArchived: true)
        _ = await (first, second)

        let items = try await storage.fetch([GooglePlayAppItem].self, id: key) ?? []
        XCTAssertEqual(items.first { $0.packageName == "com.one" }?.isFavorite, true)
        XCTAssertEqual(items.first { $0.packageName == "com.two" }?.isArchived, true, "Serialized: neither write overwrites the other")
    }
}
