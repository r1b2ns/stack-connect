import XCTest
import StackProtocols
@testable import StackConnect

/// The Home "support the project" card: visibility follows
/// `TipJarPromptService`, and tapping or closing it retires it and tracks it.
@MainActor
final class HomeViewModelTipCardTests: XCTestCase {

    private let suiteName = "HomeViewModelTipCardTests.\(UUID().uuidString)"
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: suiteName) ?? .standard

    private var analytics: MockAnalyticsTracker!
    private var tipCard: TipJarPromptService!
    private var supporter: StubSupporterStatus!

    override func setUp() async throws {
        try await super.setUp()
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        tipCard = nil
        supporter = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT(isForced: Bool = false, supporterState: SupporterState = .notSupporter) -> HomeViewModel {
        supporter = StubSupporterStatus(supporterState)
        tipCard = TipJarPromptService(defaults: defaults, isEnabled: true, isForced: isForced, supporterStatus: supporter)
        return HomeViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            preferences: MockKeyStorable(),
            syncService: .shared,
            teamUsersFetcherFactory: { _ in nil },
            analytics: analytics,
            tipCard: tipCard
        )
    }

    private func makeCardEligible() {
        tipCard.evaluateAfterSync(syncSucceeded: true, launchCount: 10, reviewRequestedThisLaunch: false)
    }

    // MARK: - Visibility

    func testCardIsHiddenByDefault() {
        let sut = makeSUT()
        XCTAssertFalse(sut.uiState.showTipCard)
    }

    func testCardShowsOnceEligible() {
        let sut = makeSUT()

        makeCardEligible()

        XCTAssertTrue(sut.uiState.showTipCard)
    }

    func testForcedCardShowsRightAway() {
        let sut = makeSUT(isForced: true)
        XCTAssertTrue(sut.uiState.showTipCard)
    }

    func testCardStaysHiddenWhenIneligible() {
        let sut = makeSUT()

        tipCard.evaluateAfterSync(syncSucceeded: true, launchCount: 9, reviewRequestedThisLaunch: false)

        XCTAssertFalse(sut.uiState.showTipCard)
    }

    func testCompletedTipHidesTheCard() {
        let sut = makeSUT()
        makeCardEligible()

        tipCard.recordCompletedTip()

        XCTAssertFalse(sut.uiState.showTipCard)
    }

    // MARK: - Actions

    func testDismissHidesRetiresAndTracks() {
        let sut = makeSUT()
        makeCardEligible()

        sut.dismissTipCard()

        XCTAssertFalse(sut.uiState.showTipCard)
        XCTAssertTrue(tipCard.hasRetiredCard)
        XCTAssertEqual(analytics.taps(of: .dismissTipCard), [.buttonTap(.dismissTipCard, on: .home)])
        XCTAssertTrue(analytics.taps(of: .openTipCard).isEmpty)
    }

    func testOpenHidesRetiresAndTracks() {
        let sut = makeSUT()
        makeCardEligible()

        sut.openTipCard()

        XCTAssertFalse(sut.uiState.showTipCard)
        XCTAssertTrue(tipCard.hasRetiredCard)
        XCTAssertEqual(analytics.taps(of: .openTipCard), [.buttonTap(.openTipCard, on: .home)])
        XCTAssertTrue(analytics.taps(of: .dismissTipCard).isEmpty)
    }

    func testRetiredCardDoesNotComeBackOnALaterSync() {
        let sut = makeSUT()
        makeCardEligible()
        sut.dismissTipCard()

        makeCardEligible()

        XCTAssertFalse(sut.uiState.showTipCard)
    }

    // MARK: - Active subscription

    func testSubscriberDoesNotSeeTheCard() {
        let sut = makeSUT(supporterState: .supporter)

        makeCardEligible()

        XCTAssertFalse(sut.uiState.showTipCard)
        XCTAssertTrue(analytics.actions(of: .tipCardShown).isEmpty)
    }

    func testCardIsHiddenWhileTheSubscriptionIsUnknown() {
        let sut = makeSUT(supporterState: .unknown)

        makeCardEligible()

        XCTAssertFalse(sut.uiState.showTipCard)
    }

    func testNonSubscriberSeesTheCardAndItIsTrackedOnce() {
        let sut = makeSUT(supporterState: .notSupporter)

        makeCardEligible()

        XCTAssertTrue(sut.uiState.showTipCard)
        XCTAssertEqual(analytics.actions(of: .tipCardShown).count, 1)
    }

    func testCardShowsAgainWhenTheSubscriptionEnds() {
        let sut = makeSUT(supporterState: .supporter)
        makeCardEligible()
        XCTAssertFalse(sut.uiState.showTipCard)

        supporter.state = .notSupporter

        XCTAssertTrue(sut.uiState.showTipCard)
    }

    func testSubscribingHidesTheCard() {
        let sut = makeSUT(supporterState: .notSupporter)
        makeCardEligible()

        supporter.state = .supporter

        XCTAssertFalse(sut.uiState.showTipCard)
        XCTAssertFalse(tipCard.hasRetiredCard)
    }

    func testForcedCardShowsToASubscriber() {
        let sut = makeSUT(isForced: true, supporterState: .supporter)
        XCTAssertTrue(sut.uiState.showTipCard)
    }
}
