import XCTest
import StackProtocols
import StackCoreRust
@testable import StackConnect

/// Offer Codes → New Offer: the free offer form.
@MainActor
final class OfferCodeCreateViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var connection: MockAppleOfferCodesConnection!
    private let account = AccountModel(name: "Team", providerType: .apple)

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

    private func makeSUT(subscriptions: [OfferCodeSubscriptionModel] = [.stub(id: "monthly"), .stub(id: "yearly")]) -> OfferCodeCreateViewModel {
        let connection = connection!
        return OfferCodeCreateViewModel(
            appId: "app-1",
            account: account,
            subscriptions: subscriptions,
            keychain: keychain,
            analytics: analytics,
            connectionFactory: { _ in connection }
        )
    }

    func testDefaultsToTheFirstSubscriptionOneMonthNewSubscribers() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.subscriptionId, "monthly")
        XCTAssertEqual(sut.uiState.duration, .oneMonth)
        XCTAssertEqual(sut.uiState.eligibilities, [.new])
        XCTAssertEqual(sut.uiState.stacking, .stackWithIntroOffers)
        XCTAssertFalse(sut.uiState.canCreate, "a name is required")
    }

    func testValidation() {
        let sut = makeSUT()
        sut.uiState.name = "   "
        XCTAssertFalse(sut.uiState.canCreate)

        sut.uiState.name = "Friends"
        XCTAssertTrue(sut.uiState.canCreate)

        sut.toggle(.new)
        XCTAssertTrue(sut.uiState.eligibilities.isEmpty)
        XCTAssertFalse(sut.uiState.canCreate, "at least one eligibility")

        sut.toggle(.expired)
        sut.uiState.name = String(repeating: "a", count: OfferCodeCreateUiState.nameLimit + 1)
        XCTAssertTrue(sut.uiState.isNameTooLong)
        XCTAssertFalse(sut.uiState.canCreate)
    }

    func testCreateSendsTheFormAndTracksSuccess() async {
        let sut = makeSUT()
        sut.uiState.subscriptionId = "yearly"
        sut.uiState.name = "  Friends  "
        sut.uiState.duration = .threeMonths
        sut.toggle(.expired)
        sut.uiState.stacking = .replaceIntroOffers

        let offer = await sut.create()

        XCTAssertEqual(offer?.id, "created")
        XCTAssertEqual(connection.createdOffers, [.init(
            subscriptionId: "yearly", name: "Friends", eligibilities: [.new, .expired],
            stacking: .replaceIntroOffers, duration: .threeMonths
        )])
        XCTAssertFalse(sut.uiState.isCreating)
        XCTAssertEqual(analytics.taps(of: .create).count, 1)
        XCTAssertEqual(analytics.results(of: .createOfferCode), [.success])
    }

    func testCreateFailureShowsTheForbiddenMessage() async {
        connection.createError = StackError.Http(status: 403, message: "FORBIDDEN_ERROR")
        let sut = makeSUT()
        sut.uiState.name = "Friends"

        let offer = await sut.create()

        XCTAssertNil(offer)
        XCTAssertEqual(sut.uiState.error, OfferCodeErrorMessage.forbidden)
        XCTAssertEqual(analytics.results(of: .createOfferCode), [.failure])
    }

    func testInvalidFormDoesNotCallTheApi() async {
        let sut = makeSUT()

        let offer = await sut.create()

        XCTAssertNil(offer)
        XCTAssertTrue(connection.createdOffers.isEmpty)
    }
}
