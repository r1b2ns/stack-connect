import XCTest
@testable import StackConnect

final class AnnotationStoreTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var records: NormalizedStore!
    private var sut: AnnotationStore!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        records = NormalizedStore(storage: storage)
        sut = AnnotationStore(storage: storage)
    }

    override func tearDown() async throws {
        sut = nil
        records = nil
        storage = nil
        try await super.tearDown()
    }

    private typealias F = NormalizedFixtures

    func testUpdateCreatesThenChangesTheAnnotation() async throws {
        let flag = F.flag(account: "a", key: "one")

        try await sut.update(flag) { $0.isFavorite = true }
        let updated = try await sut.update(flag) { $0.sortIndex = 3 }

        XCTAssertTrue(updated.isFavorite)
        XCTAssertEqual(updated.sortIndex, 3)
        let stored = try await sut.annotation(for: GrowthFlag.self, recordId: flag.id)
        XCTAssertEqual(stored, updated)
        XCTAssertEqual(stored?.storageKey, "growth.flag")
        XCTAssertEqual(stored?.accountId, "a")
    }

    func testAnnotationsAreKeyedByTypeAndRecordPerAccount() async throws {
        let flag = F.flag(account: "a", key: "one")
        let project = F.project(account: "a")
        try await sut.update(flag) { $0.isArchived = true }
        try await sut.update(project) { $0.isFavorite = true }
        try await sut.update(F.flag(account: "b", key: "one")) { $0.isFavorite = true }

        let flagAnnotations = try await sut.annotations(for: GrowthFlag.self, accountId: "a")
        XCTAssertEqual(Array(flagAnnotations.keys), [flag.id])
        XCTAssertEqual(flagAnnotations[flag.id]?.isArchived, true)
    }

    func testAnnotationsSurviveACachePurge() async throws {
        let flag = F.flag(account: "a", key: "one")
        try await records.replace([flag], for: "a")
        try await sut.update(flag) { $0.isFavorite = true }

        // Stale deletion, schema purge and a full cache drop.
        try await records.replace([GrowthFlag](), for: "a")
        try await storage.saveRecords(
            [PersistedRecord(identifier: flag.id, payload: try JSONEncoder().encode(flag), accountId: "a", schemaVersion: 0)],
            typeName: GrowthFlag.storageKey
        )
        _ = try await records.fetchAll(GrowthFlag.self, accountId: "a")
        try await records.deleteAll(accountId: "a")

        let annotation = try await sut.annotation(for: GrowthFlag.self, recordId: flag.id)
        XCTAssertEqual(annotation?.isFavorite, true)

        // The record comes back on the next sync and still has its annotation.
        try await records.replace([flag], for: "a")
        let annotations = try await sut.annotations(for: GrowthFlag.self, accountId: "a")
        XCTAssertEqual(annotations[flag.id]?.isFavorite, true)
    }

    func testDeleteAndDeleteAll() async throws {
        let one = F.flag(account: "a", key: "one")
        let two = F.flag(account: "a", key: "two")
        let other = F.flag(account: "b", key: "one")
        for flag in [one, two, other] {
            try await sut.update(flag) { $0.isFavorite = true }
        }

        try await sut.delete(for: GrowthFlag.self, recordId: one.id)
        let afterDelete = try await sut.annotations(for: GrowthFlag.self, accountId: "a")
        XCTAssertEqual(Array(afterDelete.keys), [two.id])

        try await sut.deleteAll(accountId: "a")
        let afterDeleteAllA = try await sut.annotations(for: GrowthFlag.self, accountId: "a")
        let afterDeleteAllB = try await sut.annotations(for: GrowthFlag.self, accountId: "b")
        XCTAssertTrue(afterDeleteAllA.isEmpty)
        XCTAssertEqual(afterDeleteAllB.count, 1)
    }
}
