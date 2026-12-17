import XCTest
@testable import StackConnect

@MainActor
final class AuthenticatorListViewModelTests: XCTestCase {

    private let northwind = AccountModel(id: "asc.northwind", name: "Northwind Labs", providerType: .apple)

    private var store: MockAuthenticatorStore!
    private var pasteboard: MockAuthenticatorPasteboard!
    private var lock: MockAppLock!
    private var preferences: AuthenticatorPreferences!
    private var now = Date(timeIntervalSince1970: 1_111_111_100)

    override func setUp() async throws {
        try await super.setUp()
        store = MockAuthenticatorStore(accounts: [
            AuthenticatorFixtures.account("Apple ID", account: "dana@northwind.example", order: 0, link: "asc.northwind"),
            AuthenticatorFixtures.account("GitHub", account: "northwind-dana", order: 1),
            AuthenticatorFixtures.account("AWS", account: "prod", order: 2),
            AuthenticatorFixtures.account("Expo", account: "dana", order: 3, link: "deleted.account")
        ])
        pasteboard = MockAuthenticatorPasteboard()
        lock = MockAppLock()
        preferences = AuthenticatorFixtures.preferences()
    }

    private func makeSUT() async -> AuthenticatorListViewModel {
        let sut = AuthenticatorListViewModel(
            store: store,
            preferences: preferences,
            lock: lock,
            pasteboard: pasteboard,
            linkableAccounts: MockAuthenticatorLinkableAccounts(accounts: [northwind]),
            notificationCenter: NotificationCenter(),
            now: { [unowned self] in self.now }
        )
        await sut.load()
        return sut
    }

    // MARK: - Grouping

    func testCodesAreGroupedByLinkedAccount() async {
        let sut = await makeSUT()

        XCTAssertEqual(sut.uiState.sections.map(\.kind), [.linked, .other])
        XCTAssertEqual(sut.uiState.sections[0].accounts.map(\.issuer), ["Apple ID"])
        XCTAssertEqual(sut.uiState.sections[1].accounts.map(\.issuer), ["GitHub", "AWS", "Expo"],
                       "A link to an account that no longer exists counts as Other")
        XCTAssertEqual(sut.uiState.linkedAccountName(of: sut.uiState.accounts[0]), "Northwind Labs")
    }

    func testGroupingOffShowsOneSection() async {
        preferences.groupByLinkedAccount = false
        let sut = await makeSUT()

        XCTAssertEqual(sut.uiState.sections.map(\.kind), [.all])
        XCTAssertEqual(sut.uiState.sections[0].accounts.count, 4)
    }

    // MARK: - Search

    func testSearchMatchesIssuerAccountAndLinkedAccount() async {
        let sut = await makeSUT()

        sut.uiState.searchText = "git"
        XCTAssertEqual(sut.uiState.filteredAccounts.map(\.issuer), ["GitHub"])

        sut.uiState.searchText = " PROD "
        XCTAssertEqual(sut.uiState.filteredAccounts.map(\.issuer), ["AWS"])

        sut.uiState.searchText = "northwind labs"
        XCTAssertEqual(sut.uiState.filteredAccounts.map(\.issuer), ["Apple ID"])

        sut.uiState.searchText = "nothing"
        XCTAssertTrue(sut.uiState.sections.isEmpty)
    }

    // MARK: - Delete

    func testDeleteAsksFirstThenRemoves() async {
        let sut = await makeSUT()
        let github = sut.uiState.accounts[1]

        sut.requestDelete(github)
        XCTAssertEqual(sut.uiState.pendingDeletion, github)
        XCTAssertTrue(store.deletedIds.isEmpty, "Nothing is deleted before confirming")

        await sut.delete(github)

        XCTAssertNil(sut.uiState.pendingDeletion)
        XCTAssertEqual(store.deletedIds, [github.id])
        XCTAssertFalse(sut.uiState.accounts.contains(github))
    }

    /// Regression (iOS 26): the confirmation is a popover anchored to the
    /// row that asked, so only that row presents it.
    func testTheDeleteConfirmationIsAnchoredToTheRowThatAsked() async {
        let sut = await makeSUT()
        let first = sut.uiState.accounts[0]
        let github = sut.uiState.accounts[1]
        XCTAssertFalse(sut.uiState.isConfirmingDelete(of: github))

        sut.requestDelete(github)

        XCTAssertTrue(sut.uiState.isConfirmingDelete(of: github))
        XCTAssertFalse(sut.uiState.isConfirmingDelete(of: first), "Other rows don't present it")
        sut.cancelDelete()
        XCTAssertFalse(sut.uiState.isConfirmingDelete(of: github))
    }

    func testTheDeleteConfirmationNamesTheCode() {
        let confirmation = AuthenticatorDeleteCopy.confirmation("GitHub")
        XCTAssertTrue(confirmation.isDestructive)
        XCTAssertEqual(confirmation.confirmTitle, AuthenticatorDeleteCopy.confirm)
        XCTAssertEqual(confirmation.message, AuthenticatorDeleteCopy.message("GitHub"))
        XCTAssertTrue(confirmation.message.contains("GitHub"))
        XCTAssertEqual(confirmation.confirmIdentifier, "authenticator.confirmDelete")
    }

    func testCancelDeleteKeepsTheCode() async {
        let sut = await makeSUT()
        sut.requestDelete(sut.uiState.accounts[1])

        sut.cancelDelete()

        XCTAssertNil(sut.uiState.pendingDeletion)
        XCTAssertTrue(store.deletedIds.isEmpty)
    }

    func testFailedDeleteShowsAnError() async {
        let sut = await makeSUT()
        store.failsDelete = true

        await sut.delete(sut.uiState.accounts[1])

        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertEqual(sut.uiState.accounts.count, 4)
    }

    // MARK: - Reorder

    func testMoveInsideASectionSavesTheNewOrder() async {
        let sut = await makeSUT()

        // Other: GitHub, AWS, Expo → Expo first.
        await sut.move(in: .other, from: IndexSet(integer: 2), to: 0)

        XCTAssertEqual(sut.uiState.sections[1].accounts.map(\.issuer), ["Expo", "GitHub", "AWS"])
        XCTAssertEqual(sut.uiState.accounts.map(\.sortOrder), [0, 1, 2, 3])
        XCTAssertEqual(store.accounts.map(\.issuer), ["Apple ID", "Expo", "GitHub", "AWS"])
    }

    func testMoveWithGroupingOff() async {
        preferences.groupByLinkedAccount = false
        let sut = await makeSUT()

        await sut.move(in: .all, from: IndexSet(integer: 0), to: 4)

        XCTAssertEqual(store.accounts.map(\.issuer), ["GitHub", "AWS", "Expo", "Apple ID"])
    }

    // MARK: - Copy

    func testCopyButtonCopiesTheCurrentCode() async {
        let sut = await makeSUT()

        sut.copyCode(of: sut.uiState.accounts[0])

        // RFC 6238 SHA1 seed at 1111111109 → 07081804 → 6 digits 081804.
        XCTAssertEqual(pasteboard.copiedCodes, ["081804"])
        XCTAssertNotNil(sut.uiState.toastMessage)
    }

    func testNothingIsCopiedWhileLocked() async {
        lock.isLocked = true
        let sut = await makeSUT()

        sut.copyCode(of: sut.uiState.accounts[0])

        XCTAssertTrue(pasteboard.copiedCodes.isEmpty)
        XCTAssertTrue(sut.uiState.isLocked)
    }

    // MARK: - Row tap

    func testRowTapOpensTheDetail() async {
        let sut = await makeSUT()
        let account = sut.uiState.accounts[1]

        XCTAssertEqual(sut.detailRoute(forTapOn: account, isEditing: false), .account(id: account.id))
        XCTAssertTrue(pasteboard.copiedCodes.isEmpty, "Tapping the row no longer copies")
        XCTAssertNil(sut.uiState.toastMessage)
    }

    func testRowTapDoesNothingInEditModeOrWhileLocked() async {
        let sut = await makeSUT()
        let account = sut.uiState.accounts[1]

        XCTAssertNil(sut.detailRoute(forTapOn: account, isEditing: true))

        lock.isLocked = true
        XCTAssertNil(sut.detailRoute(forTapOn: account, isEditing: false))
    }

    // MARK: - Rename

    func testRenameIsPrefilled() async {
        let sut = await makeSUT()
        let github = sut.uiState.accounts[1]

        sut.requestRename(github)

        XCTAssertEqual(sut.uiState.pendingRename?.issuer, "GitHub")
        XCTAssertEqual(sut.uiState.pendingRename?.accountName, "northwind-dana")
        XCTAssertEqual(sut.uiState.pendingRename?.canSave, true)

        sut.cancelRename()
        XCTAssertNil(sut.uiState.pendingRename)
    }

    func testRenameTrimsAndSavesThroughTheStore() async throws {
        let sut = await makeSUT()
        let apple = sut.uiState.accounts[0]
        sut.requestRename(apple)
        var draft = try XCTUnwrap(sut.uiState.pendingRename)
        draft.issuer = "  Apple Developer \n"
        draft.accountName = " dana@example.com "

        let saved = await sut.confirmRename(draft)

        XCTAssertTrue(saved)
        let stored = try XCTUnwrap(store.accounts.first { $0.id == apple.id })
        XCTAssertEqual(stored.issuer, "Apple Developer")
        XCTAssertEqual(stored.accountName, "dana@example.com")
        XCTAssertEqual(stored.linkedAccountId, "asc.northwind", "The link is kept")
        XCTAssertEqual(stored.secret, apple.secret)
        XCTAssertEqual(sut.uiState.accounts[0].issuer, "Apple Developer", "The list shows the new name")
        XCTAssertEqual(store.savedBatches.count, 1)
    }

    func testRenameWithAnEmptyServiceIsRejected() async throws {
        let sut = await makeSUT()
        sut.requestRename(sut.uiState.accounts[1])
        var draft = try XCTUnwrap(sut.uiState.pendingRename)
        draft.issuer = "   "

        XCTAssertFalse(draft.canSave)
        let saved = await sut.confirmRename(draft)

        XCTAssertFalse(saved)
        XCTAssertTrue(store.savedBatches.isEmpty)
        XCTAssertEqual(sut.uiState.accounts[1].issuer, "GitHub")
    }

    func testFailedRenameShowsAnError() async throws {
        store.failsSave = true
        let sut = await makeSUT()
        sut.requestRename(sut.uiState.accounts[1])
        var draft = try XCTUnwrap(sut.uiState.pendingRename)
        draft.issuer = "GitHub Enterprise"

        let saved = await sut.confirmRename(draft)

        XCTAssertFalse(saved)
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertEqual(sut.uiState.accounts[1].issuer, "GitHub")
    }

    // MARK: - Hidden codes

    func testHiddenCodesRevealUntilTheCodeChanges() async {
        preferences.hideCodes = true
        let sut = await makeSUT()
        let account = sut.uiState.accounts[0]
        XCTAssertTrue(sut.isMasked(account, at: now))

        sut.copyCode(of: account)

        XCTAssertFalse(sut.isMasked(account, at: now))
        // 1111111100 is 20 s into its 30 s period: 10 s left.
        XCTAssertFalse(sut.isMasked(account, at: now.addingTimeInterval(9)))
        XCTAssertTrue(sut.isMasked(account, at: now.addingTimeInterval(10)), "Hidden again once a new code shows")
        XCTAssertTrue(sut.isMasked(sut.uiState.accounts[1], at: now), "Other codes stay hidden")
    }

    func testCodesAreVisibleWhenNotHidden() async {
        let sut = await makeSUT()
        XCTAssertFalse(sut.isMasked(sut.uiState.accounts[0], at: now))
    }

    // MARK: - App lock

    /// The Authenticator has no lock of its own: it follows the app lock,
    /// whose lock screen does the unlocking.
    func testFollowsTheAppLock() async {
        let sut = await makeSUT()
        XCTAssertFalse(sut.uiState.isLocked)

        lock.isLocked = true
        XCTAssertTrue(sut.uiState.isLocked)

        lock.isLocked = false
        XCTAssertFalse(sut.uiState.isLocked)
        XCTAssertEqual(lock.unlockCallCount, 0, "The list never prompts on its own")
    }

    func testLockingClearsRevealedCodes() async {
        preferences.hideCodes = true
        let sut = await makeSUT()
        sut.copyCode(of: sut.uiState.accounts[0])

        lock.isLocked = true

        XCTAssertTrue(sut.uiState.revealedUntil.isEmpty)
    }

    // MARK: - Shared countdown

    func testSharedCountdownUsesTheMostCommonPeriod() async {
        store = MockAuthenticatorStore(accounts: [
            AuthenticatorFixtures.account("GitHub", order: 0, period: 60),
            AuthenticatorFixtures.account("AWS", order: 1, period: 60),
            AuthenticatorFixtures.account("Expo", order: 2, period: 30)
        ])
        let sut = await makeSUT()

        XCTAssertEqual(sut.uiState.sharedCountdownPeriod, 60)
    }

    func testSharedCountdownTieGoesToThirtySeconds() {
        let accounts = [
            AuthenticatorFixtures.account("GitHub", order: 0, period: 60),
            AuthenticatorFixtures.account("AWS", order: 1, period: 30)
        ]

        XCTAssertEqual(AuthenticatorListUiState.sharedCountdownPeriod(for: accounts), 30)
        XCTAssertEqual(AuthenticatorListUiState.sharedCountdownPeriod(for: accounts.reversed()), 30,
                       "The tie-break doesn't depend on the list order")
    }

    func testNoSharedCountdownWithoutCodes() async {
        store = MockAuthenticatorStore()
        let sut = await makeSUT()

        XCTAssertNil(sut.uiState.sharedCountdownPeriod)
    }

    func testSharedCountdownFollowsTheVisibleCodes() async {
        store = MockAuthenticatorStore(accounts: [
            AuthenticatorFixtures.account("GitHub", order: 0, period: 30),
            AuthenticatorFixtures.account("AWS", order: 1, period: 30),
            AuthenticatorFixtures.account("Expo", order: 2, period: 60)
        ])
        let sut = await makeSUT()
        XCTAssertEqual(sut.uiState.sharedCountdownPeriod, 30)

        sut.uiState.searchText = "expo"
        XCTAssertEqual(sut.uiState.sharedCountdownPeriod, 60)

        sut.uiState.searchText = "nothing"
        XCTAssertNil(sut.uiState.sharedCountdownPeriod)
    }

    func testOnlyRowsWithAnotherPeriodShowTheirOwnRing() async {
        store = MockAuthenticatorStore(accounts: [
            AuthenticatorFixtures.account("GitHub", order: 0, period: 30),
            AuthenticatorFixtures.account("AWS", order: 1, period: 30),
            AuthenticatorFixtures.account("Expo", order: 2, period: 60)
        ])
        let sut = await makeSUT()

        XCTAssertEqual(sut.uiState.accounts.map { sut.uiState.showsOwnCountdown($0) }, [false, false, true])
    }

    func testAllRowsShareTheCountdownWhenPeriodsMatch() async {
        let sut = await makeSUT()

        XCTAssertEqual(sut.uiState.sharedCountdownPeriod, 30)
        XCTAssertFalse(sut.uiState.accounts.contains { sut.uiState.showsOwnCountdown($0) })
    }
}
