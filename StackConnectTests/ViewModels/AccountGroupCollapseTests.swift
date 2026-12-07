import XCTest
import StackProtocols
@testable import StackConnect

/// Collapsible store sections of the unified accounts lists (Home › Accounts
/// and Settings › Accounts): all start expanded, a tap on a header collapses
/// or expands its section and is saved per group, and a search forces every
/// section open.
@MainActor
final class AccountGroupCollapseTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var collapseStore: MockAccountGroupCollapseStore!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        collapseStore = MockAccountGroupCollapseStore()
        for account in [
            AccountModel(name: "Alpha", providerType: .apple),
            AccountModel(name: "Play", providerType: .googlePlay),
            AccountModel(name: "Zeta", providerType: .firebase)
        ] {
            try await storage.save(account, id: account.id)
        }
    }

    override func tearDown() async throws {
        storage = nil
        collapseStore = nil
        try await super.tearDown()
    }

    private func makeAccountsList() -> AccountsListViewModel {
        AccountsListViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: .googlePlayOn,
            statusProvider: MockAccountStatusProvider(),
            collapseStore: collapseStore,
            notificationCenter: NotificationCenter()
        )
    }

    private func makeSettingsAccounts() -> SettingsAccountsViewModel {
        SettingsAccountsViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: .googlePlayOn,
            statusProvider: MockAccountStatusProvider(),
            collapseStore: collapseStore,
            notificationCenter: NotificationCenter()
        )
    }

    private func group(_ provider: ProviderType, in state: AccountsListingState) throws -> AccountProviderGroup {
        try XCTUnwrap(state.visibleGroups.first { $0.provider == provider })
    }

    // MARK: - Home › Accounts

    func testEverySectionStartsExpanded() async throws {
        let sut = makeAccountsList()
        await sut.loadAccounts()

        XCTAssertEqual(sut.uiState.visibleGroups.count, 3)
        XCTAssertTrue(sut.uiState.visibleGroups.allSatisfy { sut.uiState.isExpanded($0) })
        XCTAssertTrue(collapseStore.savedIds.isEmpty, "Nothing saved until a header is tapped")
    }

    func testCollapsingASectionSavesItAndLeavesTheOthersExpanded() async throws {
        let sut = makeAccountsList()
        await sut.loadAccounts()

        sut.setGroup(ProviderType.apple.rawValue, expanded: false)

        XCTAssertFalse(sut.uiState.isExpanded(try group(.apple, in: sut.uiState)))
        XCTAssertTrue(sut.uiState.isExpanded(try group(.googlePlay, in: sut.uiState)))
        XCTAssertTrue(sut.uiState.isExpanded(try group(.firebase, in: sut.uiState)))
        XCTAssertEqual(collapseStore.savedIds, [[ProviderType.apple.rawValue]])
    }

    func testExpandingACollapsedSectionSavesIt() async throws {
        collapseStore.stored = [ProviderType.apple.rawValue, ProviderType.firebase.rawValue]
        let sut = makeAccountsList()
        await sut.loadAccounts()

        sut.setGroup(ProviderType.apple.rawValue, expanded: true)

        XCTAssertTrue(sut.uiState.isExpanded(try group(.apple, in: sut.uiState)))
        XCTAssertFalse(sut.uiState.isExpanded(try group(.firebase, in: sut.uiState)))
        XCTAssertEqual(collapseStore.savedIds, [[ProviderType.firebase.rawValue]])
    }

    func testCollapsedSectionsAreRestoredAtLaunch() async throws {
        collapseStore.stored = [ProviderType.googlePlay.rawValue]
        let sut = makeAccountsList()
        await sut.loadAccounts()

        XCTAssertFalse(sut.uiState.isExpanded(try group(.googlePlay, in: sut.uiState)))
        XCTAssertTrue(sut.uiState.isExpanded(try group(.apple, in: sut.uiState)))
    }

    func testRepeatingTheSameStateSavesNothing() async throws {
        let sut = makeAccountsList()
        await sut.loadAccounts()

        sut.setGroup(ProviderType.apple.rawValue, expanded: true)
        sut.setGroup(ProviderType.apple.rawValue, expanded: false)
        sut.setGroup(ProviderType.apple.rawValue, expanded: false)

        XCTAssertEqual(collapseStore.savedIds, [[ProviderType.apple.rawValue]], "Only the real change is saved")
    }

    func testSearchForcesEverySectionOpen() async throws {
        collapseStore.stored = [ProviderType.apple.rawValue]
        let sut = makeAccountsList()
        await sut.loadAccounts()

        sut.uiState.query = "alpha"

        XCTAssertTrue(sut.uiState.isExpanded(try group(.apple, in: sut.uiState)),
                      "A result never hides inside a collapsed section")

        sut.uiState.query = ""
        XCTAssertFalse(sut.uiState.isExpanded(try group(.apple, in: sut.uiState)),
                       "Clearing the search brings the saved state back")
    }

    func testTogglingWhileSearchingIsIgnored() async throws {
        let sut = makeAccountsList()
        await sut.loadAccounts()
        sut.uiState.query = "a"

        sut.setGroup(ProviderType.apple.rawValue, expanded: false)

        XCTAssertTrue(sut.uiState.isExpanded(try group(.apple, in: sut.uiState)))
        XCTAssertTrue(sut.uiState.collapsedGroupIds.isEmpty)
        XCTAssertTrue(collapseStore.savedIds.isEmpty)
    }

    // MARK: - Settings › Accounts

    func testSettingsAccountsCollapsesAndRestoresTheSameWay() async throws {
        collapseStore.stored = [ProviderType.firebase.rawValue]
        let sut = makeSettingsAccounts()
        await sut.loadAccounts()

        XCTAssertFalse(sut.uiState.listing.isExpanded(try group(.firebase, in: sut.uiState.listing)), "Restored")

        sut.setGroup(ProviderType.apple.rawValue, expanded: false)
        XCTAssertFalse(sut.uiState.listing.isExpanded(try group(.apple, in: sut.uiState.listing)))
        XCTAssertEqual(collapseStore.savedIds.last, [ProviderType.apple.rawValue, ProviderType.firebase.rawValue])

        sut.uiState.listing.query = "zeta"
        XCTAssertTrue(sut.uiState.listing.isExpanded(try group(.firebase, in: sut.uiState.listing)), "Search forces it open")
    }

    // MARK: - Store

    func testUserDefaultsStoreRoundTrip() throws {
        let suite = "AccountGroupCollapseTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AccountGroupCollapseStore(defaults: defaults)

        XCTAssertEqual(store.collapsedGroupIds(), [])
        store.saveCollapsedGroupIds(["apple", "firebase"])
        XCTAssertEqual(AccountGroupCollapseStore(defaults: defaults).collapsedGroupIds(), ["apple", "firebase"])
        store.saveCollapsedGroupIds([])
        XCTAssertNil(defaults.object(forKey: AccountGroupCollapseStore.storageKey), "Nothing collapsed: the key is removed")
    }
}

/// In-memory `AccountGroupCollapseStoring` that records every save.
final class MockAccountGroupCollapseStore: AccountGroupCollapseStoring {
    var stored: Set<String> = []
    private(set) var savedIds: [Set<String>] = []

    func collapsedGroupIds() -> Set<String> { stored }

    func saveCollapsedGroupIds(_ ids: Set<String>) {
        stored = ids
        savedIds.append(ids)
    }
}
