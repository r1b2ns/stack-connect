import XCTest
@testable import StackConnect

final class NormalizedStoreTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var sut: NormalizedStore!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        sut = NormalizedStore(storage: storage)
    }

    override func tearDown() async throws {
        sut = nil
        storage = nil
        try await super.tearDown()
    }

    private typealias F = NormalizedFixtures

    // MARK: - Merge

    func testReplaceStoresRecordsWithAccountAndSchemaColumns() async throws {
        try await sut.replace([F.flag(account: "a", key: "one"), F.flag(account: "a", key: "two")], for: "a")

        let flags = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        XCTAssertEqual(flags.map(\.key), ["one", "two"])
        let rows = await storage.allRecords(typeName: "growth.flag")
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0.accountId == "a" && $0.schemaVersion == GrowthFlag.schemaVersion })
    }

    func testReplaceUpsertsById() async throws {
        try await sut.replace([F.flag(account: "a", key: "one", defaultValue: .bool(false))], for: "a")
        try await sut.replace([F.flag(account: "a", key: "one", defaultValue: .bool(true))], for: "a")

        let flags = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        XCTAssertEqual(flags.count, 1)
        XCTAssertEqual(flags.first?.defaultValue, .bool(true))
    }

    func testDuplicateIdsInOneBatchKeepTheLast() async throws {
        let stored = try await sut.replace(
            [F.flag(account: "a", key: "one", defaultValue: .bool(false)), F.flag(account: "a", key: "one", defaultValue: .string("last"))],
            for: "a"
        )
        XCTAssertEqual(stored.map(\.defaultValue), [.string("last")])
        let fetched = try await sut.fetch(GrowthFlag.self, id: stored[0].id)
        XCTAssertEqual(fetched?.defaultValue, .string("last"))
    }

    // MARK: - Stale deletion

    func testReplaceDeletesRecordsTheServiceNoLongerReturns() async throws {
        try await sut.replace([F.flag(account: "a", key: "one"), F.flag(account: "a", key: "two")], for: "a")
        try await sut.replace([F.flag(account: "a", key: "two")], for: "a")

        let flags = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        XCTAssertEqual(flags.map(\.key), ["two"])
    }

    func testReplacingWithNothingEmptiesTheAccountsType() async throws {
        try await sut.replace([F.flag(account: "a", key: "one")], for: "a")
        try await sut.replace([F.project(account: "a")], for: "a")
        try await sut.replace([GrowthFlag](), for: "a")

        let flags = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        let projects = try await sut.fetchAll(GrowthProject.self, accountId: "a")
        XCTAssertTrue(flags.isEmpty)
        XCTAssertEqual(projects.count, 1, "Other types of the account are untouched")
    }

    // MARK: - Scope

    func testScopeKeepsExcludedRecordsOutOfStorage() async throws {
        let scope = RecordScope<GrowthFlag>.only { $0.key.hasPrefix("public_") }
        let stored = try await sut.replace(
            [F.flag(account: "a", key: "public_one"), F.flag(account: "a", key: "secret")],
            for: "a",
            scope: scope
        )

        XCTAssertEqual(stored.map(\.key), ["public_one"])
        let rows = await storage.allRecords(typeName: "growth.flag")
        XCTAssertEqual(rows.count, 1)
    }

    func testScopeNarrowingDeletesRecordsStoredBefore() async throws {
        try await sut.replace([F.flag(account: "a", key: "public_one"), F.flag(account: "a", key: "secret")], for: "a")
        try await sut.replace(
            [F.flag(account: "a", key: "public_one"), F.flag(account: "a", key: "secret")],
            for: "a",
            scope: .only { $0.key.hasPrefix("public_") }
        )

        let flags = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        XCTAssertEqual(flags.map(\.key), ["public_one"])
    }

    // MARK: - Per-account isolation

    func testAccountsSeeingTheSameProjectKeepSeparateRecords() async throws {
        try await sut.replace([F.flag(account: "a", key: "one")], for: "a")
        try await sut.replace([F.flag(account: "b", key: "one")], for: "b")
        try await sut.replace([GrowthFlag](), for: "a")

        let flagsA = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        let flagsB = try await sut.fetchAll(GrowthFlag.self, accountId: "b")
        XCTAssertTrue(flagsA.isEmpty)
        XCTAssertEqual(flagsB.map(\.origin.accountId), ["b"], "Replacing account a never deletes b's records")
    }

    func testRecordsOfAnotherAccountAreIgnored() async throws {
        let stored = try await sut.replace([F.flag(account: "a", key: "one"), F.flag(account: "b", key: "two")], for: "a")

        XCTAssertEqual(stored.map(\.key), ["one"])
        let flagsB = try await sut.fetchAll(GrowthFlag.self, accountId: "b")
        XCTAssertTrue(flagsB.isEmpty)
    }

    func testDeleteAllRemovesEveryTypeOfTheAccountOnly() async throws {
        try await sut.replace([F.flag(account: "a", key: "one")], for: "a")
        try await sut.replace([F.project(account: "a")], for: "a")
        try await sut.replace([F.audience(account: "a")], for: "a")
        try await sut.replace([F.series(account: "a")], for: "a")
        try await sut.replace([F.flag(account: "b", key: "one")], for: "b")

        try await sut.deleteAll(accountId: "a")

        let flagsA = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        let projectsA = try await sut.fetchAll(GrowthProject.self, accountId: "a")
        let audiencesA = try await sut.fetchAll(Audience.self, accountId: "a")
        let seriesA = try await sut.fetchAll(MetricSeries.self, accountId: "a")
        let flagsB = try await sut.fetchAll(GrowthFlag.self, accountId: "b")
        XCTAssertTrue(flagsA.isEmpty && projectsA.isEmpty && audiencesA.isEmpty && seriesA.isEmpty)
        XCTAssertEqual(flagsB.count, 1)
    }

    // MARK: - Schema version

    func testRowsOfAnotherSchemaVersionAreAbsentAndPurged() async throws {
        let current = F.flag(account: "a", key: "current")
        let old = F.flag(account: "a", key: "old")
        let legacy = F.flag(account: "a", key: "legacy")
        try await sut.replace([current], for: "a")
        try await storage.saveRecords([
            PersistedRecord(identifier: old.id, payload: try JSONEncoder().encode(old), accountId: "a", schemaVersion: GrowthFlag.schemaVersion + 1),
            PersistedRecord(identifier: legacy.id, payload: try JSONEncoder().encode(legacy), accountId: "a", schemaVersion: nil)
        ], typeName: GrowthFlag.storageKey)

        let flags = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        XCTAssertEqual(flags.map(\.key), ["current"])
        let rows = await storage.allRecords(typeName: "growth.flag")
        XCTAssertEqual(rows.map(\.identifier), [current.id], "Stale rows are purged, not migrated")
    }

    func testFetchByIdTreatsAnotherSchemaVersionAsAbsent() async throws {
        let old = F.flag(account: "a", key: "old")
        try await storage.saveRecords(
            [PersistedRecord(identifier: old.id, payload: try JSONEncoder().encode(old), accountId: "a", schemaVersion: 0)],
            typeName: GrowthFlag.storageKey
        )

        let fetched = try await sut.fetch(GrowthFlag.self, id: old.id)
        XCTAssertNil(fetched)
        let rows = await storage.allRecords(typeName: "growth.flag")
        XCTAssertTrue(rows.isEmpty)
    }

    func testUndecodableRowsArePurged() async throws {
        try await storage.saveRecords(
            [PersistedRecord(identifier: "a.broken", payload: Data("{}".utf8), accountId: "a", schemaVersion: GrowthFlag.schemaVersion)],
            typeName: GrowthFlag.storageKey
        )

        let flags = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        XCTAssertTrue(flags.isEmpty)
        let rows = await storage.allRecords(typeName: "growth.flag")
        XCTAssertTrue(rows.isEmpty)
    }

    // MARK: - Host blob bridge

    func testIngestBlobUpsertsAKnownType() async throws {
        let flag = F.flag(account: "a", key: "core")
        let json = String(decoding: try JSONEncoder().encode(flag), as: UTF8.self)

        let ingested = try await sut.ingestBlob(typeName: "growth.flag", json: json)

        XCTAssertTrue(ingested)
        let fetched = try await sut.fetch(GrowthFlag.self, id: flag.id)
        XCTAssertEqual(fetched, flag)
    }

    func testIngestBlobIgnoresUnknownTypesBadJSONAndOtherSchemaVersions() async throws {
        let flag = F.flag(account: "a", key: "core")
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(flag)) as? [String: Any] ?? [:]
        object["schemaVersion"] = GrowthFlag.schemaVersion + 1
        let otherVersion = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)

        let unknown = try await sut.ingestBlob(typeName: "stores.app", json: "{}")
        let broken = try await sut.ingestBlob(typeName: "growth.flag", json: "{")
        let wrongVersion = try await sut.ingestBlob(typeName: "growth.flag", json: otherVersion)

        XCTAssertFalse(unknown)
        XCTAssertFalse(broken)
        XCTAssertFalse(wrongVersion)
        let rows = await storage.allRecords(typeName: "growth.flag")
        XCTAssertTrue(rows.isEmpty)
    }

    func testIngestBlobAcceptsTheCurrentSchemaVersion() async throws {
        let flag = F.flag(account: "a", key: "core")
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(flag)) as? [String: Any] ?? [:]
        object["schemaVersion"] = GrowthFlag.schemaVersion
        let json = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)

        let ingested = try await sut.ingestBlob(typeName: "growth.flag", json: json)

        XCTAssertTrue(ingested)
    }

    func testRemoveStaleKeepsOnlyTheGivenIds() async throws {
        let keep = F.flag(account: "a", key: "keep")
        try await sut.replace([keep, F.flag(account: "a", key: "drop")], for: "a")
        try await sut.replace([F.flag(account: "b", key: "drop")], for: "b")

        try await sut.removeStale(typeName: "growth.flag", accountId: "a", keepingIds: [keep.id])

        let flagsA = try await sut.fetchAll(GrowthFlag.self, accountId: "a")
        let flagsB = try await sut.fetchAll(GrowthFlag.self, accountId: "b")
        XCTAssertEqual(flagsA.map(\.key), ["keep"])
        XCTAssertEqual(flagsB.count, 1)
    }

    func testBlobBridgeRoutesNormalizedTypesToTheStore() async throws {
        let flag = F.flag(account: "a", key: "bridge")
        let json = String(decoding: try JSONEncoder().encode(flag), as: UTF8.self)
        // Blobs of an account that no longer exists are dropped.
        try await storage.save(AccountModel(id: "a", name: "A", providerType: .firebase), id: "a")

        SwiftDataBlobStore(storage: storage).save(typeName: "growth.flag", id: flag.id, json: json)

        let fetched = try await sut.fetch(GrowthFlag.self, id: flag.id)
        XCTAssertEqual(fetched, flag)
    }
}
