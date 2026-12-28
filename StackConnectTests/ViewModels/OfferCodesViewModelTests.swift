import XCTest
import StackProtocols
import StackCoreRust
@testable import StackConnect

/// App Detail → Offer Codes: subscriptions grouped with their offers.
@MainActor
final class OfferCodesViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var connection: MockAppleOfferCodesConnection!
    private let account = AccountModel(name: "Team", providerType: .apple)
    private lazy var app = AppModel(id: "app-1", name: "Trail Notes", bundleId: "com.example.trail", accountId: account.id)

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        connection = MockAppleOfferCodesConnection()
        keychain.setObject(
            AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "key"),
            forKey: "credentials.\(account.id)"
        )
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        connection = nil
        try await super.tearDown()
    }

    private func makeSUT(account: AccountModel? = nil) -> OfferCodesViewModel {
        let connection = connection!
        return OfferCodesViewModel(
            app: app,
            account: account ?? self.account,
            keychain: keychain,
            analytics: analytics,
            connectionFactory: { _ in connection }
        )
    }

    private func seedTwoSubscriptions() {
        connection.groups = [
            OfferCodeSubscriptionGroupModel(id: "g1", name: "Premium", subscriptions: [.stub(id: "monthly"), .stub(id: "yearly", name: "Premium Yearly")])
        ]
        connection.offersBySubscription = [
            "monthly": [.stub(id: "old", name: "Launch", isActive: false), .stub(id: "friends", name: "Friends")],
            "yearly": []
        ]
    }

    // MARK: - Load

    func testLoadGroupsSubscriptionsWithTheirOffersActiveFirst() async {
        seedTwoSubscriptions()
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(connection.groupRequests, ["app-1"])
        XCTAssertEqual(Set(connection.offerRequests), ["monthly", "yearly"])
        XCTAssertEqual(sut.uiState.sections.map(\.id), ["monthly", "yearly"])
        XCTAssertEqual(sut.uiState.sections.first?.offers.map(\.id), ["friends", "old"])
        XCTAssertEqual(sut.uiState.sections.last?.offers, [])
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertNil(sut.uiState.error)
        XCTAssertTrue(sut.uiState.canCreate)
    }

    func testAppWithoutSubscriptionsCannotCreate() async {
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.subscriptions.isEmpty)
        XCTAssertFalse(sut.uiState.canCreate)
        sut.presentCreate()
        XCTAssertFalse(sut.uiState.showCreate)
    }

    func testForbiddenAnswerSaysTheRoleCannotManageSubscriptions() async {
        connection.groupsError = StackError.Http(status: 403, message: "FORBIDDEN_ERROR")
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.error, OfferCodeErrorMessage.forbidden)
        XCTAssertTrue(sut.uiState.hasLoaded)
    }

    func testOffersFailureShowsTheError() async {
        seedTwoSubscriptions()
        connection.offersError = StackError.Network(message: "offline")
        let sut = makeSUT()

        await sut.load()

        XCTAssertNotNil(sut.uiState.error)
        XCTAssertTrue(sut.uiState.groups.isEmpty)
    }

    func testMissingCredentialsShowAnError() async {
        keychain.removeObject(forKey: "credentials.\(account.id)")
        let sut = makeSUT()

        await sut.load()

        XCTAssertNotNil(sut.uiState.error)
        XCTAssertTrue(connection.groupRequests.isEmpty)
    }

    func testRefreshTracksItsOutcome() async {
        seedTwoSubscriptions()
        let sut = makeSUT()

        await sut.refresh()

        XCTAssertEqual(analytics.results(of: .refresh), [.success])
    }

    // MARK: - Create / replace

    func testPresentCreateOpensTheForm() async {
        seedTwoSubscriptions()
        let sut = makeSUT()
        await sut.load()

        sut.presentCreate()

        XCTAssertTrue(sut.uiState.showCreate)
    }

    func testViewerCannotCreate() async {
        seedTwoSubscriptions()
        let sut = makeSUT(account: AccountModel(name: "Viewer", providerType: .apple, rules: AccountRules(apps: [.view])))
        await sut.load()

        XCTAssertFalse(sut.uiState.canManage)
        sut.presentCreate()
        XCTAssertFalse(sut.uiState.showCreate)
    }

    func testDidCreateAddsTheOfferAndClosesTheForm() async {
        seedTwoSubscriptions()
        let sut = makeSUT()
        await sut.load()
        sut.uiState.showCreate = true

        sut.didCreate(.stub(id: "new", name: "Beta Friends"), subscriptionId: "yearly")

        XCTAssertFalse(sut.uiState.showCreate)
        XCTAssertEqual(sut.uiState.offersBySubscription["yearly"]?.map(\.id), ["new"])
        XCTAssertNotNil(sut.uiState.toastMessage)
    }

    func testReplaceUpdatesADeactivatedOffer() async {
        seedTwoSubscriptions()
        let sut = makeSUT()
        await sut.load()

        sut.replace(.stub(id: "friends", name: "Friends", isActive: false))

        let offers = sut.uiState.offersBySubscription["monthly"] ?? []
        XCTAssertEqual(offers.first { $0.id == "friends" }?.isActive, false)
    }
}
