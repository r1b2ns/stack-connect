import Combine
import XCTest
@testable import StackConnect

/// Now's "Sign in again" cards (Needs attention): which account statuses
/// make one, their wording (flag `appleIdSignIn`), the feed following the
/// statuses, and the tap opening the reconnect wizard.
@MainActor
final class NowSignInCardsTests: XCTestCase {

    private typealias F = TodayFixtures

    private func account(
        _ id: String = "acc", name: String = "Northwind", provider: ProviderType = .firebase,
        authMethod: AccountAuthMethod = .googleSignIn, origin: AccountOrigin = .created
    ) -> AccountModel {
        AccountModel(id: id, name: name, providerType: provider, createdAt: F.now, origin: origin, authMethod: authMethod)
    }

    private var appleIdAccount: AccountModel {
        account(name: "Contoso", provider: .apple, authMethod: .appleIdSignIn)
    }

    private func signIn(_ card: TodayCard?) -> TodaySignInRequired? {
        guard case .signInRequired(let item)? = card?.content else { return nil }
        return item
    }

    // MARK: Which statuses make a card

    /// The device case: a Firebase account connected with Google sign-in,
    /// restored from a backup without its login (no credentials here).
    func testGoogleSignInAccountWithoutCredentialsGetsOneCardThatReconnects() throws {
        let firebase = account()

        let cards = TodaySignInCards.cards(accounts: [firebase], statuses: ["acc": .of(.missingCredentials)], namesAppleId: true)

        let card = try XCTUnwrap(cards.first)
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(card.section, .attention)
        XCTAssertEqual(card.priority, TodaySignInCards.priority)
        XCTAssertEqual(card.destination, .reconnectAccount(accountId: "acc"))
        XCTAssertEqual(card.source, TodaySource(provider: .firebase, accountId: "acc"))
        XCTAssertEqual(signIn(card)?.login, .google)
        XCTAssertEqual(signIn(card)?.reason, .missingLogin)
        XCTAssertFalse(card.isDismissible, "Comes back while the account is disconnected: never hidden")
        XCTAssertEqual(card.content.analyticsKind, "sign_in_required")
    }

    func testGoogleSignInExpiredGetsACard() {
        let cards = TodaySignInCards.cards(accounts: [account()], statuses: ["acc": .of(.signInExpired)], namesAppleId: true)

        XCTAssertEqual(cards.map { signIn($0)?.reason }, [.expired])
    }

    func testAppleIdAccountWithoutSessionGetsOneCard() {
        let cards = TodaySignInCards.cards(accounts: [appleIdAccount], statuses: ["acc": .of(.missingCredentials)], namesAppleId: true)

        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(signIn(cards.first)?.login, .appleId)
        XCTAssertEqual(signIn(cards.first)?.reason, .missingLogin)
        XCTAssertEqual(cards.first?.destination, .reconnectAccount(accountId: "acc"))
    }

    func testAppleIdSessionExpiredGetsOneCard() {
        let cards = TodaySignInCards.cards(accounts: [appleIdAccount], statuses: ["acc": .of(.signInExpired)], namesAppleId: true)

        XCTAssertEqual(cards.map { signIn($0)?.reason }, [.expired])
    }

    func testNoCardWhileTheAppSignsInAgainOnItsOwn() {
        let cards = TodaySignInCards.cards(accounts: [appleIdAccount], statuses: ["acc": .of(.signInReconnecting)], namesAppleId: true)

        XCTAssertTrue(cards.isEmpty)
    }

    func testNoCardForAWorkingAccount() {
        XCTAssertTrue(TodaySignInCards.cards(accounts: [account(), appleIdAccount], statuses: [:], namesAppleId: true).isEmpty)
        XCTAssertTrue(TodaySignInCards.cards(accounts: [account()], statuses: ["acc": .of(.pendingAgreements)], namesAppleId: true).isEmpty)
    }

    func testNoCardForKeysTokensOrSharedFiles() {
        let statuses: [String: AccountStatus] = [
            "key": .of(.missingCredentials), "token": .of(.missingCredentials), "shared": .of(.accessExpired, .missingCredentials)
        ]
        let accounts = [
            account("key", provider: .apple, authMethod: .keyFile),
            account("token", provider: .github, authMethod: .accessToken),
            account("shared", provider: .apple, authMethod: .appleIdSignIn, origin: .imported)
        ]

        XCTAssertTrue(TodaySignInCards.cards(accounts: accounts, statuses: statuses, namesAppleId: true).isEmpty)
    }

    func testOneCardPerAffectedAccount() {
        let accounts = [account("a"), account("b", provider: .apple, authMethod: .appleIdSignIn), account("c")]
        let statuses: [String: AccountStatus] = ["a": .of(.missingCredentials), "b": .of(.signInExpired)]

        let cards = TodaySignInCards.cards(accounts: accounts, statuses: statuses, namesAppleId: true)

        XCTAssertEqual(Set(cards.map(\.source.accountId)), ["a", "b"])
        XCTAssertEqual(Set(cards.map(\.id)).count, 2)
    }

    // MARK: Wording

    func testWordingNamesTheAccountAndTheGoogleSignIn() {
        let item = TodaySignInRequired(accountName: "Northwind", login: .google, reason: .missingLogin, namesAppleId: false)

        XCTAssertEqual(TodaySignInCopy.title("Northwind"), "Sign in again to Northwind")
        XCTAssertEqual(TodaySignInCopy.reason(item), "Sign in with Google again to reconnect")
        XCTAssertEqual(TodaySignInCopy.reason(.init(accountName: "N", login: .google, reason: .expired, namesAppleId: false)),
                       "Google sign-in expired")
    }

    func testAppleIdWordingOnlyWithTheFlagOn() {
        let on = { (reason: TodaySignInRequired.Reason) in
            TodaySignInCopy.reason(.init(accountName: "C", login: .appleId, reason: reason, namesAppleId: true))
        }
        let off = { (reason: TodaySignInRequired.Reason) in
            TodaySignInCopy.reason(.init(accountName: "C", login: .appleId, reason: reason, namesAppleId: false))
        }

        XCTAssertEqual(on(.expired), "The Apple ID session expired")
        XCTAssertEqual(on(.missingLogin), "Sign in with your Apple ID again to reconnect")
        XCTAssertEqual(off(.expired), "The sign-in expired")
        XCTAssertEqual(off(.missingLogin), "Sign in again to reconnect")
        XCTAssertFalse(off(.expired).contains("Apple ID"))
        XCTAssertFalse(off(.missingLogin).contains("Apple ID"))
    }

    func testCardCarriesTheFlag() {
        let off = TodaySignInCards.cards(accounts: [appleIdAccount], statuses: ["acc": .of(.signInExpired)], namesAppleId: false)

        XCTAssertEqual(signIn(off.first)?.namesAppleId, false)
        XCTAssertEqual(TodayCardPresentation(card: off[0]).title, "Sign in again to Contoso")
        XCTAssertEqual(TodayCardPresentation(card: off[0]).subtitle, "The sign-in expired")
    }

    // MARK: Feed

    private func makeSUT(storage: MockPersistentStorable, status: MockAccountStatusProvider, namesAppleId: Bool = true) -> TodayViewModel {
        TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                       connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                       accountStatus: status, namesAppleId: { namesAppleId },
                       now: { F.now }, syncChangeDebounce: .milliseconds(1))
    }

    private func attentionCards(_ sut: TodayViewModel) -> [TodayCard] {
        sut.uiState.feed.section(.attention)?.allCards.map(\.card) ?? []
    }

    func testFeedShowsTheCardInNeedsAttentionAndCountsIt() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account(), id: "acc")
        let status = MockAccountStatusProvider()
        status.statusesById = ["acc": .of(.missingCredentials)]
        let sut = makeSUT(storage: storage, status: status)

        await sut.appeared()

        XCTAssertEqual(attentionCards(sut).map(\.destination), [.reconnectAccount(accountId: "acc")])
        XCTAssertEqual(sut.uiState.feed.summary.attentionCount, 1)
    }

    func testCardLeavesOnceTheStatusChanges() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(appleIdAccount, id: "acc")
        let status = MockAccountStatusProvider()
        status.statusesById = ["acc": .of(.signInExpired)]
        let sut = makeSUT(storage: storage, status: status)
        await sut.appeared()
        XCTAssertEqual(attentionCards(sut).count, 1)

        status.statusesById = [:]
        status.sendChange()

        for _ in 0..<200 where !attentionCards(sut).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(attentionCards(sut).isEmpty)
    }

    func testCardAppearsWhenAStatusChangesToDisconnected() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account(), id: "acc")
        let status = MockAccountStatusProvider()
        let sut = makeSUT(storage: storage, status: status)
        await sut.appeared()
        XCTAssertTrue(attentionCards(sut).isEmpty)

        status.statusesById = ["acc": .of(.signInExpired)]
        status.sendChange()

        for _ in 0..<200 where attentionCards(sut).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(attentionCards(sut).count, 1)
    }

    func testFlagOffReachesTheCard() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(appleIdAccount, id: "acc")
        let status = MockAccountStatusProvider()
        status.statusesById = ["acc": .of(.missingCredentials)]
        let sut = makeSUT(storage: storage, status: status, namesAppleId: false)

        await sut.appeared()

        XCTAssertEqual(signIn(attentionCards(sut).first)?.namesAppleId, false)
    }

    // MARK: Sign-in vs sync error (backup restore regression)

    private func failedSync(_ storage: MockPersistentStorable, accountId: String = "acc") async throws {
        try await storage.save(
            SyncMetadata(accountId: accountId, lastSyncedAt: F.now, lastError: "No session", appsSynced: 0),
            id: "sync.account.\(accountId)"
        )
    }

    /// The statuses the app really resolves, over a Keychain that holds
    /// nothing for the account (restored from a backup: no login in it).
    private func restoredStatusService() -> AccountStatusService {
        let keychain = MockKeyStorable()
        return AccountStatusService(
            storage: MockPersistentStorable(),
            keychain: keychain,
            resolver: AccountStatusResolver(
                keychain: keychain,
                signInExpiry: ExpiredSignInResolver(
                    keychain: keychain, appleStatus: MockAppleSessionStatus(), googleStatus: MockGoogleLoginStatus()
                )
            ),
            syncFinished: Empty().eraseToAnyPublisher()
        )
    }

    private func makeFeedSUT(storage: MockPersistentStorable, status: AccountStatusProviding) -> TodayViewModel {
        TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                       connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                       accountStatus: status, namesAppleId: { true },
                       now: { F.now }, syncChangeDebounce: .milliseconds(1))
    }

    func testRestoredAppleIdAccountWithoutSessionShowsOnlyTheSignInCard() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(appleIdAccount, id: "acc")
        try await failedSync(storage)
        let sut = makeFeedSUT(storage: storage, status: restoredStatusService())

        await sut.appeared()

        XCTAssertTrue(sut.uiState.feed.failedAccounts.isEmpty, "Try again can't sign in: no \"Couldn't update\" row")
        let cards = attentionCards(sut)
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(signIn(cards.first)?.login, .appleId)
        XCTAssertEqual(signIn(cards.first)?.reason, .missingLogin)
        XCTAssertEqual(cards.first?.destination, .reconnectAccount(accountId: "acc"))
    }

    func testRestoredGoogleSignInAccountWithoutLoginShowsOnlyTheSignInCard() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account(), id: "acc")
        try await failedSync(storage)
        let sut = makeFeedSUT(storage: storage, status: restoredStatusService())

        await sut.appeared()

        XCTAssertTrue(sut.uiState.feed.failedAccounts.isEmpty)
        let cards = attentionCards(sut)
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(signIn(cards.first)?.login, .google)
        XCTAssertEqual(cards.first?.destination, .reconnectAccount(accountId: "acc"))
    }

    func testExpiredSignInShowsNoSyncFailureRow() async throws {
        for (stored, issue) in [(appleIdAccount, AccountStatusIssue.signInExpired), (account(), .signInExpired)] {
            let storage = MockPersistentStorable()
            try await storage.save(stored, id: "acc")
            try await failedSync(storage)
            let status = MockAccountStatusProvider()
            status.statusesById = ["acc": .of(issue)]
            let sut = makeFeedSUT(storage: storage, status: status)

            await sut.appeared()

            XCTAssertTrue(sut.uiState.feed.failedAccounts.isEmpty)
            XCTAssertEqual(attentionCards(sut).count, 1)
        }
    }

    func testNoSyncFailureRowWhileTheAppSignsInAgainOnItsOwn() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(appleIdAccount, id: "acc")
        try await failedSync(storage)
        let status = MockAccountStatusProvider()
        status.statusesById = ["acc": .of(.signInReconnecting)]
        let sut = makeFeedSUT(storage: storage, status: status)

        await sut.appeared()

        XCTAssertTrue(sut.uiState.feed.failedAccounts.isEmpty)
        XCTAssertTrue(attentionCards(sut).isEmpty)
    }

    func testRealSyncErrorOnAWorkingSignInAccountKeepsTheRetryRow() async throws {
        for stored in [appleIdAccount, account()] {
            let storage = MockPersistentStorable()
            try await storage.save(stored, id: "acc")
            try await failedSync(storage)
            let sut = makeFeedSUT(storage: storage, status: MockAccountStatusProvider())

            await sut.appeared()

            XCTAssertEqual(sut.uiState.feed.failedAccounts.map(\.id), ["acc"], "\(stored.authMethod): a network or server error")
            XCTAssertTrue(attentionCards(sut).isEmpty)
        }
    }

    func testMissingKeyFileKeepsTheRetryRow() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account(provider: .apple, authMethod: .keyFile), id: "acc")
        try await failedSync(storage)
        let status = MockAccountStatusProvider()
        status.statusesById = ["acc": .of(.missingCredentials)]
        let sut = makeFeedSUT(storage: storage, status: status)

        await sut.appeared()

        XCTAssertEqual(sut.uiState.feed.failedAccounts.map(\.id), ["acc"], "No sign-in card for a key file: the row stays")
    }

    // MARK: Top "Sign in again" row

    func testRestoredAppleIdAccountGetsOneTopSignInRowAndNoFailedRow() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(appleIdAccount, id: "acc")
        try await failedSync(storage)
        let sut = makeFeedSUT(storage: storage, status: restoredStatusService())

        await sut.appeared()

        XCTAssertEqual(sut.uiState.feed.signInAccounts.map(\.id), ["acc"])
        XCTAssertEqual(sut.uiState.feed.signInAccounts.first?.name, "Contoso")
        XCTAssertTrue(sut.uiState.feed.failedAccounts.isEmpty)
    }

    func testRestoredGoogleSignInAccountGetsOneTopSignInRowAndNoFailedRow() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account(), id: "acc")
        try await failedSync(storage)
        let sut = makeFeedSUT(storage: storage, status: restoredStatusService())

        await sut.appeared()

        XCTAssertEqual(sut.uiState.feed.signInAccounts.map(\.id), ["acc"])
        XCTAssertEqual(sut.uiState.feed.signInAccounts.first?.provider, .firebase)
        XCTAssertTrue(sut.uiState.feed.failedAccounts.isEmpty)
    }

    func testRestoredAccountWithoutAnySyncYetStillGetsTheTopSignInRow() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(appleIdAccount, id: "acc")
        let sut = makeFeedSUT(storage: storage, status: restoredStatusService())

        await sut.appeared()

        XCTAssertEqual(sut.uiState.feed.signInAccounts.map(\.id), ["acc"])
    }

    func testNoTopSignInRowWhileTheAppSignsInAgainOnItsOwn() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(appleIdAccount, id: "acc")
        try await failedSync(storage)
        let status = MockAccountStatusProvider()
        status.statusesById = ["acc": .of(.signInReconnecting)]
        let sut = makeFeedSUT(storage: storage, status: status)

        await sut.appeared()

        XCTAssertTrue(sut.uiState.feed.signInAccounts.isEmpty)
        XCTAssertTrue(sut.uiState.feed.failedAccounts.isEmpty)
    }

    func testRealSyncErrorOnAWorkingAccountGetsNoTopSignInRow() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account(), id: "acc")
        try await failedSync(storage)
        let sut = makeFeedSUT(storage: storage, status: MockAccountStatusProvider())

        await sut.appeared()

        XCTAssertTrue(sut.uiState.feed.signInAccounts.isEmpty)
        XCTAssertEqual(sut.uiState.feed.failedAccounts.map(\.id), ["acc"])
    }

    func testTopSignInRowOpensTheReconnectWizardFromNow() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account(), id: "acc")
        try await failedSync(storage)
        let sut = makeFeedSUT(storage: storage, status: restoredStatusService())
        await sut.appeared()
        let row = try XCTUnwrap(sut.uiState.feed.signInAccounts.first)

        let destination = sut.signIn(row)

        XCTAssertEqual(destination, .reconnectAccount(accountId: "acc"))
        let coordinator = HomeCoordinator()
        coordinator.open(destination, storage: storage)
        for _ in 0..<200 where coordinator.addAccountEntry == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard case .reconnect(let reconnected)? = coordinator.addAccountEntry else {
            return XCTFail("Expected the reconnect wizard, got \(String(describing: coordinator.addAccountEntry))")
        }
        XCTAssertEqual(reconnected.id, "acc")
        XCTAssertEqual(coordinator.addAccountSource, .now)
    }

    func testSignInRequiredIdsSkipReconnectingAndKeyFiles() {
        let accounts = [
            account("expired"), account("reconnecting", provider: .apple, authMethod: .appleIdSignIn),
            account("key", provider: .apple, authMethod: .keyFile)
        ]
        let statuses: [String: AccountStatus] = [
            "expired": .of(.signInExpired), "reconnecting": .of(.signInReconnecting), "key": .of(.missingCredentials)
        ]

        XCTAssertEqual(TodaySignInCards.signInRequiredAccountIds(accounts: accounts, statuses: statuses), ["expired"])
    }

    // MARK: Tap

    func testTapOpensTheReconnectWizardForTheAccount() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account(), id: "acc")
        let coordinator = HomeCoordinator()

        coordinator.open(.reconnectAccount(accountId: "acc"), storage: storage)

        for _ in 0..<200 where coordinator.addAccountEntry == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard case .reconnect(let reconnected)? = coordinator.addAccountEntry else {
            return XCTFail("Expected the reconnect wizard, got \(String(describing: coordinator.addAccountEntry))")
        }
        XCTAssertEqual(reconnected.id, "acc")
        XCTAssertEqual(coordinator.addAccountSource, .now)
        XCTAssertTrue(coordinator.path.isEmpty)
    }

    func testReconnectRouteNameIsStable() {
        XCTAssertEqual(TodayDestination.reconnectAccount(accountId: "acc").analyticsRoute, "account_reconnect")
    }
}
