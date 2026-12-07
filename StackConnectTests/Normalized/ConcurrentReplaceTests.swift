import XCTest
import SwiftData
@testable import StackConnect

/// Snapshot rewrites must not race: a project-scoped replace is one atomic
/// storage call, and pruning deletes exactly the ids to drop, so a record
/// written concurrently is never re-upserted stale nor deleted.
final class ConcurrentReplaceTests: XCTestCase {

    private typealias N = NormalizedFixtures

    private var container: ModelContainer!
    private var storage: SwiftDataStorable!

    override func setUp() async throws {
        try await super.setUp()
        container = try ModelContainer(for: PersistedItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        storage = SwiftDataStorable(modelContainer: container)
    }

    override func tearDown() async throws {
        storage = nil
        container = nil
        try await super.tearDown()
    }

    /// Two projects saved over and over at the same time: each ends with
    /// exactly its own last flags (with per-call read-modify-write, one
    /// project's save re-upserted the other's stale flags and deleted its new
    /// ones).
    func testConcurrentProjectSavesNeverUndoEachOther() async throws {
        let account = GrowthFixtures.account(id: "a")
        let scope = GrowthScope(account: account)
        let repository = GrowthRepository(storage: storage)
        let rounds = 25

        await withTaskGroup(of: Void.self) { group in
            for project in ["p1", "p2"] {
                group.addTask {
                    for round in 0..<rounds {
                        let flags = [N.flag(account: "a", key: "k\(round)", project: project)]
                        let document = GrowthFlagsDocument(
                            project: N.project(account: "a", id: project),
                            flags: flags,
                            audiences: [],
                            revision: nil
                        )
                        try? await repository.saveDocument(document, scope: scope)
                    }
                }
            }
        }

        let stored = try await NormalizedStore(storage: storage).fetchAll(GrowthFlag.self, accountId: "a")
        let byProject = Dictionary(grouping: stored, by: \.projectId).mapValues { $0.map(\.key) }
        XCTAssertEqual(byProject["a.p1"], ["k\(rounds - 1)"])
        XCTAssertEqual(byProject["a.p2"], ["k\(rounds - 1)"])
    }

    /// The app sync's pruning reads, then deletes: a per-app record the core
    /// writes in between (for an app that is still there) must survive.
    func testPruningNeverDeletesARecordWrittenMeanwhile() async throws {
        let backing = MockPersistentStorable()
        let account = StoresFixtures.account()
        try await backing.save(account, id: account.id)
        let store = NormalizedStore(storage: backing)
        try await store.replace([StoresFixtures.app("1")], for: account.id)
        try await store.replace([StoresFixtures.release("old", app: "1"), StoresFixtures.release("orphan", app: "gone")], for: account.id)
        let fresh = StoresFixtures.release("fresh", app: "1")
        let storage = WriteDuringReadStorage(base: backing, typeName: StoreRelease.storageKey) {
            try await NormalizedStore(storage: backing).ingestBlob(typeName: StoreRelease.storageKey, json: StoresFixtures.json(fresh))
        }

        try await StoresRepository(storage: storage).pruneOrphans(account: account)

        let releases = try await store.fetchAll(StoreRelease.self, accountId: account.id)
        XCTAssertEqual(releases.map(\.origin.externalId), ["fresh", "old"], "The orphan goes, the concurrent write stays")
    }

    /// The whole-type replace of `SwiftDataStorable` is one call: upsert and
    /// stale deletion of the slice only.
    func testReplaceRecordsTouchesOnlyItsSlice() async throws {
        func row(_ id: String, _ slice: String) -> PersistedRecord {
            PersistedRecord(identifier: id, payload: Data(#"{"slice":"\#(slice)"}"#.utf8), accountId: "a", schemaVersion: 1)
        }
        try await storage.saveRecords([row("x1", "x"), row("y1", "y")], typeName: "t")

        try await storage.replaceRecords([row("x2", "x")], typeName: "t", accountId: "a") { record in
            String(data: record.payload, encoding: .utf8)?.contains(#""x""#) == true
        }

        let ids = try await storage.fetchRecords(typeName: "t", accountId: "a").map(\.identifier).sorted()
        XCTAssertEqual(ids, ["x2", "y1"])
    }
}

/// Forwards to `base`; the first read of `typeName` returns its snapshot,
/// then runs `write` (another writer, landing between the read and whatever
/// the caller does next).
private final class WriteDuringReadStorage: PersistentStorable, @unchecked Sendable {
    private let base: MockPersistentStorable
    private let typeName: String
    private let write: @Sendable () async throws -> Void
    private let lock = NSLock()
    private var fired = false

    init(base: MockPersistentStorable, typeName: String, write: @escaping @Sendable () async throws -> Void) {
        self.base = base
        self.typeName = typeName
        self.write = write
    }

    func save<T: Codable>(_ item: T, id: String) async throws { try await base.save(item, id: id) }
    func fetch<T: Codable>(_ type: T.Type, id: String) async throws -> T? { try await base.fetch(type, id: id) }
    func fetchAll<T: Codable>(_ type: T.Type) async throws -> [T] { try await base.fetchAll(type) }
    func delete<T: Codable>(_ type: T.Type, id: String) async throws { try await base.delete(type, id: id) }
    func deleteAll<T: Codable>(_ type: T.Type) async throws { try await base.deleteAll(type) }
    func saveRecords(_ records: [PersistedRecord], typeName: String) async throws { try await base.saveRecords(records, typeName: typeName) }
    func fetchRecord(typeName: String, id: String) async throws -> PersistedRecord? { try await base.fetchRecord(typeName: typeName, id: id) }
    func deleteRecords(typeName: String, accountId: String, exceptIds: Set<String>) async throws {
        try await base.deleteRecords(typeName: typeName, accountId: accountId, exceptIds: exceptIds)
    }
    func deleteRecords(typeName: String, ids: Set<String>) async throws { try await base.deleteRecords(typeName: typeName, ids: ids) }
    func deleteAllRecords(accountId: String) async throws { try await base.deleteAllRecords(accountId: accountId) }

    func fetchRecords(typeName: String, accountId: String) async throws -> [PersistedRecord] {
        let rows = try await base.fetchRecords(typeName: typeName, accountId: accountId)
        let shouldFire: Bool = lock.withLock {
            guard typeName == self.typeName, !fired else { return false }
            fired = true
            return true
        }
        if shouldFire { try await write() }
        return rows
    }
}
