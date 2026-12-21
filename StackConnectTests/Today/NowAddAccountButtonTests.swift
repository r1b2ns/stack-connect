import XCTest
@testable import StackConnect

/// Now's toolbar "+" (Add Account): when it shows, and the wizard it opens
/// (Type step, source `now`).
@MainActor
final class NowAddAccountButtonTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var provider: StubTodayProvider!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        provider = StubTodayProvider()
        provider.cards = [F.card("live", section: .live)]
    }

    private func makeSUT() -> TodayViewModel {
        TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                       connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                       now: { F.now }, syncChangeDebounce: .milliseconds(1))
    }

    // MARK: Visibility

    func testHiddenUntilTheFeedWasRead() {
        let sut = makeSUT()

        XCTAssertFalse(sut.uiState.showsAddAccountButton, "No flash before the no-accounts card")
    }

    func testShownWhileBrowsingWithAccounts() async throws {
        try await storage.save(F.account(), id: "acc")
        let sut = makeSUT()
        await sut.appeared()

        XCTAssertTrue(sut.uiState.showsAddAccountButton)
    }

    func testHiddenWhileTheNoAccountsCardShows() async {
        let sut = makeSUT()
        await sut.appeared()

        XCTAssertTrue(sut.uiState.feed.showsNoAccountsCard)
        XCTAssertFalse(sut.uiState.showsAddAccountButton, "The card already connects an account")
    }

    func testHiddenInEditMode() async throws {
        try await storage.save(F.account(), id: "acc")
        let sut = makeSUT()
        await sut.appeared()

        sut.enterEditMode()
        XCTAssertFalse(sut.uiState.showsAddAccountButton, "Edit mode has its own + (Add widget)")

        sut.exitEditMode()
        XCTAssertTrue(sut.uiState.showsAddAccountButton)
    }

    // MARK: Wizard

    func testCoordinatorOpensTheTypeStepWithTheNowSource() {
        let coordinator = HomeCoordinator()

        coordinator.presentAddAccount(source: .now)

        XCTAssertEqual(coordinator.addAccountEntry, .chooseKind)
        XCTAssertEqual(coordinator.addAccountSource, .now)
        XCTAssertTrue(coordinator.path.isEmpty)
    }

    func testCoordinatorDefaultsToTheHomeSource() {
        let coordinator = HomeCoordinator()
        coordinator.presentAddAccount(source: .now)

        coordinator.presentAddAccount()

        XCTAssertEqual(coordinator.addAccountSource, .home, "Each presentation sets its own source")
    }

    func testNowSourceValueIsStable() {
        XCTAssertEqual(AccountWizardSource.now.rawValue, "now")
    }
}
