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
