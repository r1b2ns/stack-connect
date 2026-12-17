import XCTest
import StackProtocols
@testable import StackConnect

/// The one accounts list (from Home's accounts card and Settings › Accounts):
/// one group per store, the search, the statuses, the top rows and per-store
/// "+", the first-account call to action, swipe to delete, the re-import
/// entry and where a row goes.
@MainActor
final class AccountsListViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var statuses: MockAccountStatusProvider!
    private var deletion: AccountDeletionSession!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        statuses = MockAccountStatusProvider()
        deletion = AccountDeletionTestSupport.makeSession(analytics: analytics)
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        statuses = nil
        deletion = nil
        try await super.tearDown()
    }

    private func makeSUT(featureFlags: FeatureFlags = .googlePlayOn) -> AccountsListViewModel {
        AccountsListViewModel(
            storage: storage,
            keychain: keychain,
            analytics: analytics,
            featureFlags: featureFlags,
            statusProvider: statuses,
            notificationCenter: NotificationCenter(),
            deletion: deletion
        )
    }

    private func save(_ accounts: AccountModel...) async throws {
        for account in accounts { try await storage.save(account, id: account.id) }
    }

    // MARK: - Grouping

    func testGroupsEveryStoreInListOrderWithAccountsByName() async throws {
        try await save(
            AccountModel(name: "Zeta", providerType: .firebase),
            AccountModel(name: "beta", providerType: .apple),
            AccountModel(name: "Play", providerType: .googlePlay),
            AccountModel(name: "Alpha", providerType: .apple)
        )
        let sut = makeSUT()

        await sut.loadAccounts()

        XCTAssertEqual(sut.uiState.listing.groups.map(\.provider), [.apple, .googlePlay, .firebase])
        XCTAssertEqual(sut.uiState.listing.groups.first?.accounts.map(\.name), ["Alpha", "beta"])
        XCTAssertEqual(sut.uiState.listing.accounts.map(\.name), ["Alpha", "beta", "Play", "Zeta"])
        XCTAssertTrue(sut.uiState.listing.hasLoaded)
        XCTAssertFalse(sut.uiState.listing.isLoading)
    }

    func testStoresWithoutAccountsHaveNoGroup() async throws {
        try await save(AccountModel(name: "Fire", providerType: .firebase))
        let sut = makeSUT()

        await sut.loadAccounts()

        XCTAssertEqual(sut.uiState.listing.groups.map(\.provider), [.firebase])
    }

    /// Regression: `googlePlayAccounts` only gates new accounts; the list
    /// never reads it, so a stored Google Play account is always listed.
    func testStoredGooglePlayAccountIsListedWhateverTheFlag() async throws {
        try await save(AccountModel(id: "play", name: "Play", providerType: .googlePlay), AccountModel(name: "ASC", providerType: .apple))
        let sut = makeSUT()

        await sut.loadAccounts()

        XCTAssertEqual(sut.uiState.listing.groups.map(\.provider), [.apple, .googlePlay])
        XCTAssertEqual(sut.uiState.listing.groups.last?.accounts.map(\.id), ["play"])
    }

    func testEmptyStateWithoutAccounts() async {
        let sut = makeSUT()

        await sut.loadAccounts()

        XCTAssertTrue(sut.uiState.listing.accounts.isEmpty)
        XCTAssertTrue(sut.uiState.listing.visibleGroups.isEmpty)
        XCTAssertFalse(sut.uiState.listing.showsNoResults, "No accounts is the empty state, not an empty search")
    }

    func testPublishesTheStatusesOfItsAccounts() async throws {
        let account = AccountModel(name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
        try await save(account)
        statuses.statusesById = [account.id: .of(.signInExpired)]
        let sut = makeSUT()

        await sut.loadAccounts()

        XCTAssertEqual(sut.uiState.listing.accountStatuses[account.id]?.level, .disconnected)
    }

    // MARK: - Search

    private func loadedForSearch() async throws -> AccountsListViewModel {
        try await save(
            AccountModel(name: "Acme Apps", providerType: .apple),
            AccountModel(name: "Personal", providerType: .apple, authMethod: .appleIdSignIn),
            AccountModel(name: "Client North", providerType: .googlePlay, authMethod: .googleSignIn),
            AccountModel(name: "acme-prod", providerType: .firebase)
        )
        let sut = makeSUT()
        await sut.loadAccounts()
        return sut
    }

    func testSearchMatchesTheAccountName() async throws {
        let sut = try await loadedForSearch()

        sut.uiState.listing.query = "acme"

        XCTAssertEqual(sut.uiState.listing.visibleGroups.map(\.provider), [.apple, .firebase])
        XCTAssertEqual(sut.uiState.listing.visibleGroups.flatMap(\.accounts).map(\.name), ["Acme Apps", "acme-prod"])
        XCTAssertEqual(sut.uiState.listing.visibleCount, 2)
    }

    func testSearchMatchesTheStore() async throws {
        let sut = try await loadedForSearch()

        sut.uiState.listing.query = "google play"

        XCTAssertEqual(sut.uiState.listing.visibleGroups.flatMap(\.accounts).map(\.name), ["Client North"])
    }

    func testSearchMatchesHowTheAccountIsConnected() async throws {
        let sut = try await loadedForSearch()

        sut.uiState.listing.query = AccountConnection(provider: .apple, kind: .signIn).title

        XCTAssertEqual(sut.uiState.listing.visibleGroups.flatMap(\.accounts).map(\.name), ["Personal"])
    }

    func testSearchWithoutMatchesShowsTheNoResultsStateUntilCleared() async throws {
        let sut = try await loadedForSearch()

        sut.uiState.listing.query = "nothing like this"
        XCTAssertTrue(sut.uiState.listing.showsNoResults)
        XCTAssertTrue(sut.uiState.listing.visibleGroups.isEmpty)

        sut.clearSearch()

        XCTAssertFalse(sut.uiState.listing.showsNoResults)
        XCTAssertEqual(sut.uiState.listing.visibleCount, 4)
    }

    func testABlankQueryKeepsEverything() async throws {
        let sut = try await loadedForSearch()

        sut.uiState.listing.query = "   "

        XCTAssertFalse(sut.uiState.listing.isSearching)
        XCTAssertEqual(sut.uiState.listing.visibleCount, 4)
    }

    // MARK: - Delete

    func testDeleteAccountRemovesItsDataAndReloads() async throws {
        let deleted = AccountModel(name: "Old", providerType: .apple)
        let kept = AccountModel(name: "Kept", providerType: .apple)
        try await save(deleted, kept)
        keychain.set("secret", forKey: "credentials.\(deleted.id)")
        try await storage.save(ReplyTemplateModel(id: "t", accountId: deleted.id, title: "T", body: "B"), id: "t")
        let sut = makeSUT()
        await sut.loadAccounts()

        await sut.deleteAccount(deleted)

        XCTAssertEqual(sut.uiState.listing.accounts.map(\.id), [kept.id])
        XCTAssertNil(keychain.string(forKey: "credentials.\(deleted.id)"))
        let templates = try await storage.fetchAll(ReplyTemplateModel.self)
        XCTAssertTrue(templates.isEmpty)
    }

    func testDeleteAccountTracksTapAndSuccess() async throws {
        let account = AccountModel(name: "ToDelete", providerType: .apple)
        try await save(account)
        let sut = makeSUT()

        sut.requestDelete(account)
        await sut.deleteAccount(account)

        XCTAssertEqual(analytics.taps(of: .delete), [.buttonTap(.delete, on: .accountsList)])
        XCTAssertEqual(analytics.taps(of: .confirmDelete), [.buttonTap(.confirmDelete, on: .accountsList)])
        XCTAssertEqual(analytics.actions(of: .deleteAccount), [
            .action(.deleteAccount, on: .accountsList, result: .success, parameters: [
                AnalyticsParameterKey.kind: .string(ProviderType.apple.rawValue),
                AnalyticsParameterKey.warningCount: .int(0),
                AnalyticsParameterKey.durationBucket: .string(AnalyticsDurationBucket.under5s.rawValue)
            ])
        ])
    }

    func testDeleteAccountTracksFailure() async throws {
        let account = AccountModel(name: "ToDelete", providerType: .apple)
        try await save(account)
        await storage.failDelete(AccountModel.self, id: account.id)
        let sut = makeSUT()
        let closer = AccountDeletionTestSupport.closeOnFailure(deletion)
        defer { closer.cancel() }

        await sut.deleteAccount(account)

        XCTAssertEqual(analytics.results(of: .deleteAccount), [.failure])
        XCTAssertFalse(deletion.uiState.isPresented, "Close took the cover away")
    }

    /// Regression: a deletion ignored because another one runs is neither
    /// tracked as a failure nor deletes anything.
    func testAnIgnoredDeletionIsNotTracked() async throws {
        let account = AccountModel(name: "ToDelete", providerType: .apple)
        try await save(account)
        let busy = BusyAccountDeletionPresenter()
        let sut = AccountsListViewModel(storage: storage, keychain: keychain, analytics: analytics, featureFlags: .googlePlayOn,
                                        statusProvider: statuses, notificationCenter: NotificationCenter(), deletion: busy)

        await sut.deleteAccount(account)

        XCTAssertEqual(busy.deleteCalls, 1)
        XCTAssertTrue(analytics.actions(of: .deleteAccount).isEmpty)
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.count, 1)
    }

    // MARK: - Delete confirmation

    /// The swipe's "Delete" only asks: nothing is deleted and no cover shows.
    func testRequestDeleteAsksForConfirmationWithoutDeleting() async throws {
        let account = AccountModel(name: "ToDelete", providerType: .apple)
        try await save(account)
        let sut = makeSUT()

        sut.requestDelete(account)

        XCTAssertTrue(sut.uiState.showDeleteConfirmation)
        XCTAssertEqual(sut.uiState.pendingDeletion?.id, account.id)
        XCTAssertFalse(deletion.uiState.isPresented)
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.map(\.id), [account.id])
    }

    func testCancelingTheConfirmationDeletesNothingAndShowsNoCover() async throws {
        let account = AccountModel(name: "ToDelete", providerType: .apple)
        try await save(account)
        keychain.set("secret", forKey: "credentials.\(account.id)")
        let sut = makeSUT()

        sut.requestDelete(account)
        sut.cancelDelete()

        XCTAssertFalse(sut.uiState.showDeleteConfirmation)
        XCTAssertNil(sut.uiState.pendingDeletion)
        XCTAssertFalse(deletion.uiState.isPresented)
        XCTAssertEqual(deletion.uiState.phase, .idle)
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.map(\.id), [account.id])
        XCTAssertEqual(keychain.string(forKey: "credentials.\(account.id)"), "secret")
        XCTAssertTrue(analytics.actions(of: .deleteAccount).isEmpty)
    }

    func testConfirmingShowsTheCoverAndDeletes() async throws {
        let account = AccountModel(name: "ToDelete", providerType: .apple)
        try await save(account)
        let sut = makeSUT()

        sut.requestDelete(account)
        await sut.deleteAccount(account)

        XCTAssertTrue(deletion.uiState.isPresented, "The cover stays until Done")
        XCTAssertEqual(deletion.uiState.phase, .finished(.success))
        XCTAssertEqual(deletion.uiState.header.title, AccountDeletionCopy.deletingTitle("ToDelete"))
        XCTAssertFalse(sut.uiState.showDeleteConfirmation)
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertTrue(accounts.isEmpty)
    }

    // MARK: - Re-import deep link

    func testReimportOpensTheWizardOnTheExpiredAccount() async throws {
        let expired = AccountModel(name: "Shared", providerType: .apple, origin: .imported, expirationDate: .distantPast)
        try await save(expired)
        let sut = makeSUT()

        let entry = await sut.reconnectEntry(forAccountId: expired.id)

        XCTAssertEqual(entry, .reconnect(expired))
    }

    func testReimportOfAMissingAccountDoesNothing() async {
        let missing = await makeSUT().reconnectEntry(forAccountId: "missing")

        XCTAssertNil(missing)
    }

    /// Regression: reconnecting a stored Google Play account is not adding
    /// one, so `googlePlayAccounts` OFF no longer blocks its re-import.
    func testReimportOfAStoredGooglePlayAccountReconnectsIt() async throws {
        let play = AccountModel(name: "Play", providerType: .googlePlay, origin: .imported, expirationDate: .distantPast)
        try await save(play)

        let entry = await makeSUT().reconnectEntry(forAccountId: play.id)

        XCTAssertEqual(entry, .reconnect(play))
    }

    // MARK: - Reloads

    func testReloadsOnAStatusChange() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        let sut = makeSUT()
        await sut.loadAccounts()
        try await save(account)

        statuses.sendChange()
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(sut.uiState.listing.accounts.map(\.id), [account.id])
    }

    // MARK: - Stored accounts whatever the flags

    /// Regression: `googlePlayAccounts` OFF only gates new accounts. A stored
    /// Google Play account stays listed.
    func testListsAStoredGooglePlayAccountWhileTheFlagIsOff() async throws {
        try await save(AccountModel(id: "play", name: "Play", providerType: .googlePlay),
                       AccountModel(id: "asc", name: "ASC", providerType: .apple))
        let sut = makeSUT(featureFlags: .googlePlayOff)

        await sut.loadAccounts()

        XCTAssertEqual(sut.uiState.listing.groups.map(\.provider), [.apple, .googlePlay])
    }

    // MARK: - Top rows ("Add Account", "Import StackConnect Export File")

    func testTopRowsShowWithAccountsAndWithout() async throws {
        let sut = makeSUT(featureFlags: flags(appleIdSignIn: false))
        await sut.loadAccounts()
        XCTAssertTrue(sut.uiState.showsTopRows, "No accounts: add or import")
        XCTAssertTrue(sut.uiState.showsAddAccountRow)

        try await save(AccountModel(name: "Team", providerType: .apple))
        await sut.loadAccounts()
        XCTAssertTrue(sut.uiState.showsTopRows, "With accounts too")
        XCTAssertTrue(sut.uiState.showsAddAccountRow)
    }

    func testTopRowsHideWhileSearching() async throws {
        try await save(AccountModel(name: "Team", providerType: .apple))
        let sut = makeSUT()
        await sut.loadAccounts()

        sut.uiState.listing.query = "team"

        XCTAssertFalse(sut.uiState.showsTopRows)
        XCTAssertFalse(sut.uiState.showsAddAccountRow)

        sut.clearSearch()
        XCTAssertTrue(sut.uiState.showsTopRows)
    }

    func testNoAccountsNoteOnlyWithoutAccountsAndWithoutTheCard() async throws {
        let off = makeSUT(featureFlags: flags(appleIdSignIn: false))
        XCTAssertFalse(off.uiState.showsNoAccountsNote, "Not before the accounts were read")
        await off.loadAccounts()
        XCTAssertTrue(off.uiState.showsNoAccountsNote)

        let on = makeSUT(featureFlags: flags(appleIdSignIn: true))
        await on.loadAccounts()
        XCTAssertFalse(on.uiState.showsNoAccountsNote, "The card says it")

        try await save(AccountModel(name: "Team", providerType: .apple))
        await off.loadAccounts()
        XCTAssertFalse(off.uiState.showsNoAccountsNote)
    }

    // MARK: - No-accounts call to action (flag `appleIdSignIn`)

    private func flags(appleIdSignIn: Bool) -> FeatureFlags {
        let suite = "AccountsListViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.set(appleIdSignIn, forKey: FeatureFlag.appleIdSignIn.rawValue)
        defaults.set(true, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }

    func testFlagOnShowsTheCallToActionWithNoAccounts() async {
        let sut = makeSUT(featureFlags: flags(appleIdSignIn: true))
        XCTAssertFalse(sut.uiState.showsFirstAccountPrompt, "Not before the accounts were read")

        await sut.loadAccounts()

        XCTAssertTrue(sut.uiState.showsFirstAccountPrompt)
        XCTAssertTrue(sut.uiState.isFirstAccountPromptEnabled)
    }

    func testFlagOffNeverShowsTheCallToAction() async {
        let sut = makeSUT(featureFlags: flags(appleIdSignIn: false))

        await sut.loadAccounts()

        XCTAssertTrue(sut.uiState.listing.accounts.isEmpty)
        XCTAssertFalse(sut.uiState.isFirstAccountPromptEnabled)
        XCTAssertFalse(sut.uiState.showsFirstAccountPrompt)
    }

    func testCallToActionIsHiddenWithAnAccount() async throws {
        try await save(AccountModel(id: "fire", name: "Fire", providerType: .firebase))
        let sut = makeSUT(featureFlags: flags(appleIdSignIn: true))

        await sut.loadAccounts()

        XCTAssertFalse(sut.uiState.showsFirstAccountPrompt)
    }

    func testCallToActionIsHiddenWhileSearching() async {
        let sut = makeSUT(featureFlags: flags(appleIdSignIn: true))
        await sut.loadAccounts()

        sut.uiState.listing.query = "team"

        XCTAssertFalse(sut.uiState.showsFirstAccountPrompt)
    }

    func testFlagOnHidesTheAddAccountRowUnderTheCallToAction() async {
        let sut = makeSUT(featureFlags: flags(appleIdSignIn: true))

        await sut.loadAccounts()

        XCTAssertTrue(sut.uiState.showsFirstAccountPrompt)
        XCTAssertFalse(sut.uiState.showsAddAccountRow, "The card already adds an account")
        XCTAssertTrue(sut.uiState.showsTopRows, "The import stays")
    }

    func testAddAccountRowIsBackWithAnAccount() async throws {
        try await save(AccountModel(id: "fire", name: "Fire", providerType: .firebase))
        let sut = makeSUT(featureFlags: flags(appleIdSignIn: true))

        await sut.loadAccounts()

        XCTAssertTrue(sut.uiState.showsAddAccountRow)
    }

    func testAddAccountRowIsShownBeforeTheAccountsAreRead() {
        let sut = makeSUT(featureFlags: flags(appleIdSignIn: true))

        XCTAssertTrue(sut.uiState.showsAddAccountRow, "No card yet: nothing to duplicate")
    }

    func testCallToActionTapTracksOnTheAccountsListAndOpensTheTypeStep() {
        let sut = makeSUT(featureFlags: flags(appleIdSignIn: true))

        XCTAssertEqual(sut.addFirstAccount(), .chooseKind)

        XCTAssertEqual(analytics.taps(of: .addAccount), [.buttonTap(.addAccount, on: .accountsList)])
        XCTAssertEqual(analytics.trackedEvents.count, 1)
    }

    // MARK: - Row tap (every entry point)

    func testRowOpensTheContentOfEveryProvider() {
        let apple = AccountModel(name: "ASC", providerType: .apple)
        let play = AccountModel(name: "Play", providerType: .googlePlay)
        let firebase = AccountModel(name: "Fire", providerType: .firebase)
        let sut = makeSUT()

        XCTAssertEqual(sut.destination(for: apple), .content(.appList(apple)))
        XCTAssertEqual(sut.destination(for: play), .content(.googlePlayAppList(play)))
        XCTAssertEqual(sut.destination(for: firebase), .content(.firebaseProjectList(firebase)))
        for host in [ProviderType.github, .gitlab, .azureDevOps] {
            let code = AccountModel(name: host.rawValue, providerType: host)
            XCTAssertEqual(sut.destination(for: code), .content(.codeRepositoryList(code)), host.rawValue)
        }
    }

    func testRowOfAnExpiredAccountShowsTheExpiredAlert() {
        let expired = AccountModel(name: "Shared", providerType: .apple, origin: .imported, expirationDate: .distantPast)

        XCTAssertEqual(makeSUT().destination(for: expired), .expired(expired))
    }
}
