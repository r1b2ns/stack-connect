import XCTest
import StackCore
@testable import StackConnect

/// One `ProjectStore` for the whole app whose writes never interleave, and
/// the account deletion cascade reaching links this version can't read.
final class ProjectStoreConcurrencyTests: XCTestCase {

    private let iosApp = LinkedItemRef.appStoreApp(accountId: "asc", appId: "1")
    private let playApp = LinkedItemRef.googlePlayApp(accountId: "play", packageName: "com.acme")

    // MARK: - One store

    @MainActor
    func testEveryDefaultIsTheSharedStore() {
        XCTAssertTrue(ProjectStore.live() === ProjectStore.shared)
        XCTAssertTrue(ProjectStore.live() === ProjectStore.live())
        if let appStorage = SwiftDataStorable.shared {
            XCTAssertTrue(ProjectStore.store(for: appStorage) === ProjectStore.shared,
                          "the importer, the cascade and the sidebar share the screens' store")
            XCTAssertFalse(ProjectStore.store(for: appStorage, notificationCenter: NotificationCenter()) === ProjectStore.shared)
        }
        let injected = MockPersistentStorable()
        XCTAssertFalse(ProjectStore.store(for: injected) === ProjectStore.shared, "tests keep their own store")
    }

    // MARK: - Writes don't interleave

    /// An account deletion's `removeLinks(ofAccount:)` racing a screen's
    /// `setDashboard` / `addLinks` on the same store: whatever the order, the
    /// deleted account's links stay removed (before, the screen's write saved
    /// the project it had read, links included).
    func testConcurrentDashboardSaveAndAccountCascadeEndWithTheLinksRemoved() async throws {
        for attempt in 0..<20 {
            let storage = YieldingPersistentStorable()
            let store = ProjectStore(storage: storage, notificationCenter: NotificationCenter())
            let project = try await store.create(name: "P", color: .blue, items: [iosApp, playApp])

            async let dashboard: Void = store.setDashboard([HomeWidgetConfiguration(kind: .inReview)], for: project.id)
            async let renamed: Void = store.rename(id: project.id, to: "Renamed")
            async let removed = store.removeLinks(ofAccount: "asc")
            _ = try await (dashboard, renamed, removed)

            let stored = try await store.project(id: project.id)
            XCTAssertEqual(stored?.links.map(\.item), [playApp], "attempt \(attempt): the deleted account's link came back")
            XCTAssertEqual(stored?.dashboard.map(\.kind), [.inReview], "attempt \(attempt)")
            XCTAssertEqual(stored?.name, "Renamed", "attempt \(attempt)")
        }
    }

    func testAddLinksRacingTheCascadeKeepsBothChanges() async throws {
        for attempt in 0..<20 {
            let storage = YieldingPersistentStorable()
            let store = ProjectStore(storage: storage, notificationCenter: NotificationCenter())
            let project = try await store.create(name: "P", color: .blue, items: [iosApp])
            let firebase = LinkedItemRef.firebaseProject(accountId: "fb", projectId: "acme")

            async let added = store.addLinks([firebase], to: project.id)
            async let removed = store.removeLinks(ofAccount: "asc")
            _ = try await (added, removed)

            let stored = try await store.project(id: project.id)
            XCTAssertEqual(stored?.links.map(\.item), [firebase], "attempt \(attempt)")
        }
    }

    // MARK: - Unknown links

    func testTheCascadeRemovesUnknownLinksOfTheAccount() async throws {
        let storage = MockPersistentStorable()
        let store = ProjectStore(storage: storage, notificationCenter: NotificationCenter())
        let ofAccount = try Self.unknownLink(accountId: "asc")
        let ofOther = try Self.unknownLink(accountId: "other")
        let project = ProjectModel(name: "P", links: [ProjectLink(item: ofAccount), ProjectLink(item: iosApp), ProjectLink(item: ofOther)])
        try await storage.save(project, id: project.storageId)

        let removed = try await store.removeLinks(ofAccount: "asc")

        XCTAssertEqual(removed, 2)
        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.links.map(\.item), [ofOther], "another account's unknown link stays")
    }

    private static func unknownLink(accountId: String) throws -> LinkedItemRef {
        let raw = try JSONSerialization.data(withJSONObject: ["type": "futureThing", "accountId": accountId], options: [.sortedKeys])
        let item = try JSONDecoder().decode(LinkedItemRef.self, from: raw)
        guard case .unknown = item else { throw XCTSkip("futureThing decoded as a known link") }
        return item
    }
}

/// `MockPersistentStorable` that yields before every read and write, so
/// operations racing on one store get every chance to interleave.
private actor YieldingPersistentStorable: PersistentStorable {

    private let base = MockPersistentStorable()

    private func pause() async {
        for _ in 0..<3 { await Task.yield() }
    }

    func save<T: Codable>(_ item: T, id: String) async throws {
        await pause()
        try await base.save(item, id: id)
    }

    func fetch<T: Codable>(_ type: T.Type, id: String) async throws -> T? {
        let value = try await base.fetch(type, id: id)
        await pause()
        return value
    }

    func fetchAll<T: Codable>(_ type: T.Type) async throws -> [T] {
        let values = try await base.fetchAll(type)
        await pause()
        return values
    }

    func delete<T: Codable>(_ type: T.Type, id: String) async throws {
        await pause()
        try await base.delete(type, id: id)
    }

    func deleteAll<T: Codable>(_ type: T.Type) async throws {
        try await base.deleteAll(type)
    }

    func saveRecords(_ records: [PersistedRecord], typeName: String) async throws {
        try await base.saveRecords(records, typeName: typeName)
    }

    func fetchRecords(typeName: String, accountId: String) async throws -> [PersistedRecord] {
        try await base.fetchRecords(typeName: typeName, accountId: accountId)
    }

    func fetchRecord(typeName: String, id: String) async throws -> PersistedRecord? {
        try await base.fetchRecord(typeName: typeName, id: id)
    }

    func deleteRecords(typeName: String, accountId: String, exceptIds: Set<String>) async throws {
        try await base.deleteRecords(typeName: typeName, accountId: accountId, exceptIds: exceptIds)
    }

    func deleteRecords(typeName: String, ids: Set<String>) async throws {
        try await base.deleteRecords(typeName: typeName, ids: ids)
    }

    func deleteAllRecords(accountId: String) async throws {
        try await base.deleteAllRecords(accountId: accountId)
    }
}
