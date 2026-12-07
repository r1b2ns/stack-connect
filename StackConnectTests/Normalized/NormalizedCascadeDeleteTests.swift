import XCTest
@testable import StackConnect

/// `AccountCascadeDeleter` also removes the account's normalized records and
/// record annotations, and only those of that account.
@MainActor
final class NormalizedCascadeDeleteTests: XCTestCase {

    private typealias F = NormalizedFixtures

    func testDeletingAnAccountRemovesItsRecordsAndAnnotations() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let account = AccountModel(name: "Deleted", providerType: .firebase)
        let kept = AccountModel(name: "Kept", providerType: .firebase)
        try await storage.save(account, id: account.id)
        try await storage.save(kept, id: kept.id)

        let records = NormalizedStore(storage: storage)
        let annotations = AnnotationStore(storage: storage)
        for owner in [account.id, kept.id] {
            let flag = F.flag(account: owner, key: "one")
            try await records.replace([flag], for: owner)
            try await records.replace([F.project(account: owner)], for: owner)
            try await annotations.update(flag) { $0.isFavorite = true }
        }

        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain)

        let deletedFlags = try await records.fetchAll(GrowthFlag.self, accountId: account.id)
        let deletedProjects = try await records.fetchAll(GrowthProject.self, accountId: account.id)
        let deletedAnnotations = try await annotations.annotations(for: GrowthFlag.self, accountId: account.id)
        XCTAssertTrue(deletedFlags.isEmpty)
        XCTAssertTrue(deletedProjects.isEmpty)
        XCTAssertTrue(deletedAnnotations.isEmpty)

        let keptFlags = try await records.fetchAll(GrowthFlag.self, accountId: kept.id)
        let keptProjects = try await records.fetchAll(GrowthProject.self, accountId: kept.id)
        let keptAnnotations = try await annotations.annotations(for: GrowthFlag.self, accountId: kept.id)
        XCTAssertEqual(keptFlags.count, 1)
        XCTAssertEqual(keptProjects.count, 1)
        XCTAssertEqual(keptAnnotations.count, 1)
        let deletedAccount = try await storage.fetch(AccountModel.self, id: account.id)
        XCTAssertNil(deletedAccount)
    }

    func testDeletingAnAccountWithoutRecordsStillSucceeds() async throws {
        let storage = MockPersistentStorable()
        let account = AccountModel(name: "Plain", providerType: .apple)
        try await storage.save(account, id: account.id)

        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: MockKeyStorable())

        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertTrue(accounts.isEmpty)
    }
}
