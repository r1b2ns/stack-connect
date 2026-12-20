import XCTest
import StackProtocols
@testable import StackConnect

@MainActor
final class TipJarViewModelTests: XCTestCase {

    private var service: MockTipJarService!
    private var analytics: MockAnalyticsTracker!
    private var tipRecorder: MockTipJarTipRecorder!
    private var sut: TipJarViewModel!

    override func setUp() async throws {
        try await super.setUp()
        service = MockTipJarService()
        analytics = MockAnalyticsTracker()
        tipRecorder = MockTipJarTipRecorder()
        sut = TipJarViewModel(service: service, analytics: analytics, tipRecorder: tipRecorder)
    }

    override func tearDown() async throws {
        sut = nil
        tipRecorder = nil
        analytics = nil
        service = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func loadAllTips() async {
        service.loadResult = .success([.lunch, .coffee, .snack])
        await sut.load()
    }

    private func productIds(of action: AnalyticsAction) -> [AnalyticsValue?] {
        analytics.actions(of: action).map { $0.parameters[AnalyticsParameterKey.productId] }
    }

    // MARK: - Initial state

    func testInitialStateIsLoading() {
        XCTAssertEqual(sut.uiState.phase, .loading)
        XCTAssertTrue(sut.uiState.tips.isEmpty)
        XCTAssertFalse(sut.uiState.isPurchasing)
        XCTAssertFalse(sut.uiState.isShowingThankYou)
        XCTAssertFalse(sut.uiState.isPending)
        XCTAssertNil(sut.uiState.errorMessage)
    }

    // MARK: - Load

    func testLoadSuccessShowsTipsSortedByPrice() async {
        await loadAllTips()

        XCTAssertEqual(sut.uiState.phase, .loaded)
        XCTAssertEqual(sut.uiState.tips.map(\.id), [TipProduct.coffee.id, TipProduct.snack.id, TipProduct.lunch.id])
    }

    func testLoadFailureIsFailed() async {
        service.loadResult = .failure(MockTipJarService.LoadError())

        await sut.load()

        XCTAssertEqual(sut.uiState.phase, .failed)
        XCTAssertTrue(sut.uiState.tips.isEmpty)
    }

    func testLoadWithNoProductsIsEmpty() async {
        service.loadResult = .success([])

        await sut.load()

        XCTAssertEqual(sut.uiState.phase, .empty)
        XCTAssertTrue(sut.uiState.tips.isEmpty)
    }

    func testReloadFailureKeepsTipsAlreadyOnScreen() async {
        await loadAllTips()
        service.loadResult = .failure(MockTipJarService.LoadError())

        await sut.load()

        XCTAssertEqual(sut.uiState.phase, .loaded)
        XCTAssertEqual(sut.uiState.tips.count, 3)
    }

    // MARK: - Retry

    func testRetryAfterFailureLoadsTips() async {
        service.loadResult = .failure(MockTipJarService.LoadError())
        await sut.load()
        XCTAssertEqual(sut.uiState.phase, .failed)

        service.loadResult = .success([.snack, .coffee])
        await sut.retry()

        XCTAssertEqual(sut.uiState.phase, .loaded)
        XCTAssertEqual(sut.uiState.tips.map(\.id), [TipProduct.coffee.id, TipProduct.snack.id])
        XCTAssertEqual(service.loadCallCount, 2)
        XCTAssertEqual(analytics.taps(of: .tryAgain).count, 1)
    }

    func testRetryThatFailsAgainStaysFailed() async {
        service.loadResult = .failure(MockTipJarService.LoadError())
        await sut.load()

        await sut.retry()

        XCTAssertEqual(sut.uiState.phase, .failed)
    }

    func testRetryAfterEmptyLoadsTips() async {
        service.loadResult = .success([])
        await sut.load()
        XCTAssertEqual(sut.uiState.phase, .empty)

        service.loadResult = .success([.lunch, .coffee])
        await sut.retry()

        XCTAssertEqual(sut.uiState.phase, .loaded)
        XCTAssertEqual(sut.uiState.tips.map(\.id), [TipProduct.coffee.id, TipProduct.lunch.id])
        XCTAssertEqual(analytics.taps(of: .tryAgain).count, 1)
    }

    func testRetryAfterEmptyThatFailsIsFailed() async {
        service.loadResult = .success([])
        await sut.load()

        service.loadResult = .failure(MockTipJarService.LoadError())
        await sut.retry()

        XCTAssertEqual(sut.uiState.phase, .failed)
    }

    // MARK: - Purchase outcomes

    func testPurchaseSuccessShowsThankYou() async {
        await loadAllTips()
        service.purchaseOutcome = .success

        await sut.purchase(.snack)

        XCTAssertEqual(service.purchasedProductIDs, [TipProduct.snack.id])
        XCTAssertTrue(sut.uiState.isShowingThankYou)
        XCTAssertNil(sut.uiState.errorMessage)
        XCTAssertFalse(sut.uiState.isPending)
        XCTAssertEqual(analytics.results(of: .purchaseTip), [.success])
        XCTAssertEqual(productIds(of: .purchaseTip), [.string(TipProduct.snack.id)])
    }

    func testDismissThankYouHidesIt() async {
        await loadAllTips()
        await sut.purchase(.coffee)

        sut.dismissThankYou()

        XCTAssertFalse(sut.uiState.isShowingThankYou)
    }

    func testUserCancelledShowsNoErrorAndNoThankYou() async {
        await loadAllTips()
        service.purchaseOutcome = .userCancelled

        await sut.purchase(.coffee)

        XCTAssertNil(sut.uiState.errorMessage)
        XCTAssertFalse(sut.uiState.isShowingThankYou)
        XCTAssertFalse(sut.uiState.isPending)
        XCTAssertEqual(analytics.results(of: .purchaseTip), [.cancelled])
    }

    func testPendingShowsPendingMessage() async {
        await loadAllTips()
        service.purchaseOutcome = .pending

        await sut.purchase(.lunch)

        XCTAssertTrue(sut.uiState.isPending)
        XCTAssertFalse(sut.uiState.isShowingThankYou)
        XCTAssertNil(sut.uiState.errorMessage)
        XCTAssertEqual(analytics.results(of: .purchaseTip), [.pending])
    }

    func testNewPurchaseClearsPreviousPending() async {
        await loadAllTips()
        service.purchaseOutcome = .pending
        await sut.purchase(.lunch)

        service.purchaseOutcome = .success
        await sut.purchase(.coffee)

        XCTAssertFalse(sut.uiState.isPending)
        XCTAssertTrue(sut.uiState.isShowingThankYou)
    }

    func testFailureShowsError() async {
        await loadAllTips()
        service.purchaseOutcome = .failed(.network)

        await sut.purchase(.coffee)

        XCTAssertEqual(sut.uiState.errorMessage, TipJarViewModel.message(for: .network))
        XCTAssertFalse(sut.uiState.isShowingThankYou)
        XCTAssertEqual(analytics.results(of: .purchaseTip), [.failure])
    }

    func testDismissErrorClearsIt() async {
        await loadAllTips()
        service.purchaseOutcome = .failed(.unknown)
        await sut.purchase(.coffee)

        sut.dismissError()

        XCTAssertNil(sut.uiState.errorMessage)
    }

    func testEveryFailureHasAMessage() {
        let failures: [TipPurchaseFailure] = [.productUnavailable, .notAllowed, .network, .verificationFailed, .unknown]
        let messages = failures.map(TipJarViewModel.message(for:))

        XCTAssertFalse(messages.contains(where: \.isEmpty))
        XCTAssertEqual(Set(messages).count, failures.count)
    }

    // MARK: - Home tip card

    func testSuccessfulPurchaseRecordsTheTip() async {
        await loadAllTips()
        service.purchaseOutcome = .success

        await sut.purchase(.coffee)

        XCTAssertEqual(tipRecorder.recordedTipCount, 1)
    }

    func testUnsuccessfulPurchasesRecordNoTip() async {
        await loadAllTips()
        for outcome: TipPurchaseOutcome in [.userCancelled, .pending, .failed(.network)] {
            service.purchaseOutcome = outcome
            await sut.purchase(.coffee)
        }

        XCTAssertEqual(tipRecorder.recordedTipCount, 0)
    }

    func testSuccessfulPurchaseRetiresTheRealCardFlag() async {
        let suiteName = "TipJarViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let prompt = TipJarPromptService(defaults: defaults, supporterStatus: StubSupporterStatus())
        sut = TipJarViewModel(service: service, analytics: analytics, tipRecorder: prompt)
        await loadAllTips()
        service.purchaseOutcome = .success

        await sut.purchase(.snack)

        XCTAssertTrue(prompt.hasTipped)
        XCTAssertTrue(defaults.bool(forKey: TipJarPromptService.hasTippedKey))
    }

    // MARK: - Purchasing flag

    func testPurchasingFlagIsSetWhilePurchaseIsInFlight() async {
        await loadAllTips()
        let gate = AsyncGate()
        service.purchaseGate = gate

        let purchase = Task { await sut.purchase(.snack) }
        await gate.waitForArrivals()

        XCTAssertTrue(sut.uiState.isPurchasing)
        XCTAssertEqual(sut.uiState.purchasingProductID, TipProduct.snack.id)

        await gate.open()
        await purchase.value

        XCTAssertFalse(sut.uiState.isPurchasing)
        XCTAssertNil(sut.uiState.purchasingProductID)
    }

    func testPurchasingFlagIsClearedAfterFailure() async {
        await loadAllTips()
        service.purchaseOutcome = .failed(.unknown)

        await sut.purchase(.coffee)

        XCTAssertFalse(sut.uiState.isPurchasing)
    }

    func testSecondPurchaseIsIgnoredWhileOneIsInFlight() async {
        await loadAllTips()
        let gate = AsyncGate()
        service.purchaseGate = gate

        let first = Task { await sut.purchase(.snack) }
        await gate.waitForArrivals()

        await sut.purchase(.coffee)
        XCTAssertEqual(service.purchasedProductIDs, [TipProduct.snack.id])

        await gate.open()
        await first.value

        XCTAssertEqual(analytics.taps(of: .purchaseTip).count, 1)
    }

    // MARK: - Analytics

    func testPurchaseTracksTapOnTipJar() async {
        await loadAllTips()

        await sut.purchase(.coffee)

        let taps = analytics.taps(of: .purchaseTip)
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(taps.first?.parameters[AnalyticsParameterKey.screenName], .string(AnalyticsScreen.tipJar.rawValue))
    }

    func testPurchaseFromTheHomeHasNoSource() async {
        await loadAllTips()

        await sut.purchase(.coffee)

        XCTAssertNil(analytics.taps(of: .purchaseTip).first?.parameters[AnalyticsParameterKey.source])
        XCTAssertNil(analytics.actions(of: .purchaseTip).first?.parameters[AnalyticsParameterKey.source])
    }

    func testPurchaseFromTheSupportSheetCarriesItsSource() async {
        sut = TipJarViewModel(service: service, analytics: analytics, tipRecorder: tipRecorder, origin: .supportSheet)
        await loadAllTips()
        service.purchaseOutcome = .success

        await sut.purchase(.coffee)

        XCTAssertEqual(analytics.taps(of: .purchaseTip).first?.parameters[AnalyticsParameterKey.source], .string("support_sheet"))
        let purchase = analytics.actions(of: .purchaseTip).first
        XCTAssertEqual(purchase?.parameters[AnalyticsParameterKey.source], .string("support_sheet"))
        XCTAssertEqual(purchase?.parameters[AnalyticsParameterKey.productId], .string(TipProduct.coffee.id))
        XCTAssertEqual(analytics.results(of: .purchaseTip), [.success])
    }

    func testPurchaseSendsNothingWhenAnalyticsIsOff() async {
        analytics = MockAnalyticsTracker(isEnabled: false)
        sut = TipJarViewModel(service: service, analytics: analytics, tipRecorder: tipRecorder)
        await loadAllTips()

        await sut.purchase(.coffee)

        XCTAssertTrue(analytics.trackedEvents.isEmpty)
        XCTAssertTrue(sut.uiState.isShowingThankYou)
    }
    // MARK: - Analytics: outcomes and error categories

    func testFailedPurchaseSendsItsErrorCategory() async {
        await loadAllTips()
        service.purchaseOutcome = .failed(.network)

        await sut.purchase(.coffee)

        let event = analytics.actions(of: .purchaseTip).first
        XCTAssertEqual(analytics.results(of: .purchaseTip), [.failure])
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.errorCategory], .string(AnalyticsErrorCategory.network.rawValue))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.productId], .string(TipProduct.coffee.id))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.screenName], .string(AnalyticsScreen.tipJar.rawValue))
    }

    func testEveryPurchaseFailureMapsToItsCategory() async {
        let cases: [(TipPurchaseFailure, AnalyticsErrorCategory)] = [
            (.productUnavailable, .unknown), (.notAllowed, .forbidden), (.network, .network),
            (.verificationFailed, .server), (.unknown, .unknown)
        ]
        await loadAllTips()
        for (failure, _) in cases {
            service.purchaseOutcome = .failed(failure)
            await sut.purchase(.coffee)
        }

        let categories = analytics.actions(of: .purchaseTip).map { $0.parameters[AnalyticsParameterKey.errorCategory] }
        XCTAssertEqual(categories, cases.map { .string($0.1.rawValue) })
    }

    func testNonFailureOutcomesSendNoErrorCategory() async {
        await loadAllTips()
        for outcome: TipPurchaseOutcome in [.success, .userCancelled, .pending] {
            service.purchaseOutcome = outcome
            await sut.purchase(.coffee)
        }

        XCTAssertEqual(analytics.results(of: .purchaseTip), [.success, .cancelled, .pending])
        XCTAssertTrue(analytics.actions(of: .purchaseTip).allSatisfy { $0.parameters[AnalyticsParameterKey.errorCategory] == nil })
        XCTAssertTrue(analytics.actions(of: .purchaseTip).allSatisfy { $0.parameters[AnalyticsParameterKey.trigger] == nil })
    }

    /// Revenue is logged by the StoreKit layer (`TipRevenueReporter`), never by
    /// the screen, so no outcome here logs a purchase.
    func testViewModelNeverLogsRevenueItself() async {
        await loadAllTips()
        for outcome: TipPurchaseOutcome in [.success, .userCancelled, .pending, .failed(.unknown)] {
            service.purchaseOutcome = outcome
            await sut.purchase(.coffee)
        }

        XCTAssertTrue(analytics.loggedPurchases.isEmpty)
    }

    func testLoadFailureTracksAFailedLoadWithItsCategory() async {
        service.loadResult = .failure(URLError(.notConnectedToInternet))

        await sut.load()

        let event = analytics.actions(of: .load).first
        XCTAssertEqual(analytics.results(of: .load), [.failure])
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.screenName], .string(AnalyticsScreen.tipJar.rawValue))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.errorCategory], .string(AnalyticsErrorCategory.network.rawValue))
    }

    func testLoadFailureOfAnUnknownErrorIsUnknown() async {
        service.loadResult = .failure(MockTipJarService.LoadError())

        await sut.load()

        XCTAssertEqual(analytics.actions(of: .load).first?.parameters[AnalyticsParameterKey.errorCategory],
                       .string(AnalyticsErrorCategory.unknown.rawValue))
    }

    func testSuccessfulLoadTracksNoLoadAction() async {
        await loadAllTips()

        XCTAssertTrue(analytics.actions(of: .load).isEmpty)
    }
}
