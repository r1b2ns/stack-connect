import XCTest
@testable import StackConnect

/// Deleting an account removes its items from every project; the projects
/// and the other accounts' items stay.
@MainActor
final class StackProjectCascadeTests: XCTestCase {

    func testDeletingAnAccountRemovesItsItemsFromEveryProject() async throws {
        let storage = MockPersistentStorable()
        try await StackProjectFixtures.seed(storage)
        let store = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        let contoso = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem, StackProjectFixtures.azureItem])
        let other = try await store.create(name: "Other", items: [StackProjectFixtures.azureItem])

        try await AccountCascadeDeleter.delete(StackProjectFixtures.azure, storage: storage, keychain: MockKeyStorable(),
                                               ciPushSubscriptions: nil, appStorePush: nil, googlePlayRevenue: nil)

        let contosoItems = try await store.project(id: contoso.id)?.items
        let otherItems = try await store.project(id: other.id)?.items
        XCTAssertEqual(contosoItems, [StackProjectFixtures.iosItem])
        XCTAssertEqual(otherItems, [], "the project stays, even when left empty")
    }
}

/// The fake data mode's demo project (flag `projects`).
final class StackProjectFakeDataTests: XCTestCase {

    func testTheDemoProjectLinksAnItemOfEveryStore() {
        let project = FakeDataSeeder.demoProject(clock: FakeClock(), includesGooglePlay: true, codeHosts: Set(CodeHostKind.allCases))

        XCTAssertEqual(project.id, FakeDataSeeder.demoProjectId)
        XCTAssertEqual(project.items.compactMap(\.provider), [.apple, .googlePlay, .firebase, .azureDevOps])
    }

    func testWithoutGooglePlayOrCodeHostsTheDemoProjectSkipsThem() {
        let project = FakeDataSeeder.demoProject(clock: FakeClock(), includesGooglePlay: false, codeHosts: [])

        XCTAssertEqual(project.items.compactMap(\.provider), [.apple, .firebase])
    }
}
