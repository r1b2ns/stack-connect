import XCTest
@testable import StackConnect

/// The privacy lock after a repository's name: shown for private (and
/// internal) repositories, never for public ones, never when the visibility
/// is unknown (a project item missing from its account's cache).
@MainActor
final class StackProjectRepositoryPrivacyTests: XCTestCase {

    private typealias Fixtures = StackProjectFixtures

    private static let publicRepository = CodeRepository(
        host: .github, externalId: "43", fullPath: "octo/website", name: "website",
        defaultBranch: "main", webURL: nil, visibility: .public, lastActivityAt: nil, summary: nil
    )
    private static let publicItem = StackProjectItem.repository(accountId: "gh", host: .github, path: "octo/website")
    private static let missingItem = StackProjectItem.repository(accountId: "gh", host: .github, path: "octo/gone")

    private func makeInventory() -> StackProjectInventory {
        var inventory = Fixtures.inventory()
        inventory.repositories["gh"] = [Fixtures.githubRepository, Self.publicRepository]
        return inventory
    }

    // MARK: - Presentation rule

    func test_showsPrivacyLock_isTrueForPrivateAndInternal_falseForPublic() {
        XCTAssertTrue(CodeRepositoryVisibility.private.showsPrivacyLock)
        XCTAssertTrue(CodeRepositoryVisibility.internal.showsPrivacyLock)
        XCTAssertFalse(CodeRepositoryVisibility.public.showsPrivacyLock)
    }

    func test_showsPrivacyLock_unknownVisibility_showsNothing() {
        let unknown: CodeRepositoryVisibility? = nil
        XCTAssertFalse(unknown.showsPrivacyLock)
    }

    // MARK: - Project detail / editor (resolved items)

    func test_resolve_privateRepository_showsLock() throws {
        let resolved = try XCTUnwrap(makeInventory().resolve(Fixtures.githubItem))
        XCTAssertEqual(resolved.repositoryVisibility, .private)
        XCTAssertTrue(resolved.isPrivateRepository)
    }

    func test_resolve_publicRepository_showsNoLock() throws {
        let resolved = try XCTUnwrap(makeInventory().resolve(Self.publicItem))
        XCTAssertEqual(resolved.repositoryVisibility, .public)
        XCTAssertFalse(resolved.isPrivateRepository)
    }

    func test_resolve_repositoryMissingFromCache_showsNoLock() throws {
        let resolved = try XCTUnwrap(makeInventory().resolve(Self.missingItem))
        XCTAssertTrue(resolved.isMissingFromCache)
        XCTAssertNil(resolved.repositoryVisibility)
        XCTAssertFalse(resolved.isPrivateRepository)
    }

    func test_resolve_nonRepositoryItems_showNoLock() throws {
        let inventory = makeInventory()
        for item in [Fixtures.iosItem, Fixtures.androidItem, Fixtures.firebaseItem] {
            let resolved = try XCTUnwrap(inventory.resolve(item))
            XCTAssertNil(resolved.repositoryVisibility, "\(item)")
            XCTAssertFalse(resolved.isPrivateRepository, "\(item)")
        }
    }

    // MARK: - Item picker (candidates)

    func test_candidates_carryRepositoryVisibility() {
        let candidates = makeInventory().candidates(of: Fixtures.github)
        let byItem = Dictionary(uniqueKeysWithValues: candidates.map { ($0.item, $0) })
        XCTAssertEqual(byItem[Fixtures.githubItem]?.isPrivateRepository, true)
        XCTAssertEqual(byItem[Self.publicItem]?.isPrivateRepository, false)
    }

    func test_candidates_nonRepositoryItems_showNoLock() {
        let inventory = makeInventory()
        let candidates = inventory.candidates(of: Fixtures.appStore)
            + inventory.candidates(of: Fixtures.googlePlay)
            + inventory.candidates(of: Fixtures.firebase)
        XCTAssertFalse(candidates.isEmpty)
        XCTAssertTrue(candidates.allSatisfy { !$0.isPrivateRepository && $0.repositoryVisibility == nil })
    }

    // MARK: - Onboarding Link Items rows

    func test_onboardingItemSections_flagPrivateRepositoriesOnly() {
        let rows = OnboardingFlowViewModel.itemSections(of: makeInventory()).flatMap(\.rows)
        let byItem = Dictionary(uniqueKeysWithValues: rows.map { ($0.item, $0) })
        XCTAssertEqual(byItem[Fixtures.githubItem]?.isPrivate, true)
        XCTAssertEqual(byItem[Fixtures.azureItem]?.isPrivate, true)
        XCTAssertEqual(byItem[Self.publicItem]?.isPrivate, false)
        XCTAssertEqual(byItem[Fixtures.iosItem]?.isPrivate, false)
    }
}
