import XCTest
import StackProtocols
@testable import StackConnect

/// Records the revenue the paywall reports.
final class RecordingPushRevenueReporter: PushRevenueReporting, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [PushTransaction] = []
    var reported: [PushTransaction] { lock.withLock { stored } }

    func reportCompletedPurchase(_ transaction: PushTransaction) async -> Bool {
        lock.withLock { stored.append(transaction) }
        return true
    }
}

/// A store whose every answer is scripted, transactions included (the fake
/// data mode's fake grants entitlements without one).
final class ScriptedPushPurchasing: PushSubscriptionPurchasing, @unchecked Sendable {
    var productsResult: Result<[PushSubscriptionProduct], Error> = .success(PushSubscriptionCatalog.fallbackProducts)
    var purchaseOutcome: PushPurchaseOutcome = .cancelled
    var redeemOutcome: PushRedeemOutcome = .cancelled
    var restoreOutcome: PushRestoreOutcome = .nothingToRestore

    func products() async throws -> [PushSubscriptionProduct] { try productsResult.get() }
    func currentEntitlement() async -> PushEntitlement? { nil }
    func purchase(_ plan: PushSubscriptionPlan) async -> PushPurchaseOutcome { purchaseOutcome }
    func restore() async -> PushRestoreOutcome { restoreOutcome }
    func redeemOfferCode() async -> PushRedeemOutcome { redeemOutcome }
}

/// The push pages' analytics (`docs/plans/onboarding-analytics.md` §7: E2,
/// E6, E9, E10, E17): page exits, the paywall's messages, the store's
/// failure reasons, the plans' load and the revenue of a purchase.
@MainActor
final class PushOnboardingAnalyticsEventsTests: XCTestCase {

    private var analytics: MockAnalyticsTracker!
    private var revenue: RecordingPushRevenueReporter!
    private var clock: Date!

    private let transaction = PushTransaction(id: 42, productID: PushSubscriptionCatalog.yearlyProductID)

    override func setUp() async throws {
        try await super.setUp()
        analytics = MockAnalyticsTracker()
        revenue = RecordingPushRevenueReporter()
        clock = Date(timeIntervalSince1970: 1_800_000_000)
    }

    override func tearDown() async throws {
        analytics = nil
        revenue = nil
        clock = nil
        try await super.tearDown()
    }

    private func makeSUT(
        purchasing: any PushSubscriptionPurchasing = FakePushSubscriptionPurchasing(),
        origin: PushOnboardingOrigin = .onboarding,
        startStep: PushOnboardingStep = .live
    ) -> PushOnboardingViewModel {
        PushOnboardingViewModel(
            context: PushOnboardingContext(profile: .developer, connected: .both, origin: origin),
            startStep: startStep,
            dependencies: PushOnboardingDependencies(
                purchasing: purchasing,
                entitlementReporter: RecordingPushEntitlementReporter(),
                permission: FakePushNotificationPermission(),
                analytics: analytics,
                revenue: revenue,
                now: { [unowned self] in self.clock }
            )
        )
    }

    private func advance(_ seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
    }

    /// Live → Alerts → Privacy → Permission (allowed) → Paywall.
    private func advanceToPaywall(_ sut: PushOnboardingViewModel, file: StaticString = #filePath, line: UInt = #line) async {
        await sut.start()
        await sut.primary(); await sut.primary(); await sut.primary()
        XCTAssertEqual(sut.uiState.step, .permission, file: file, line: line)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .paywall, file: file, line: line)
    }

    private func actions(_ action: AnalyticsAction) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.action && $0.parameters[AnalyticsParameterKey.actionName] == .string(action.rawValue)
        }
    }

    private var stepExits: [AnalyticsEvent] { actions(.onboardingStepExit) }

    private var errorsShown: [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.name == AnalyticsEventName.errorShown }
    }

    private func entitlement(_ source: PushEntitlement.Source = .freeTrial) -> PushEntitlement {
        PushEntitlement(plan: .yearly, source: source, transaction: transaction)
    }

    // MARK: E2 page exits

    func testPagesAreLeftWithTheirReasonAndDuration() async {
        let sut = makeSUT()
        await sut.start()

        advance(8)
        await sut.primary()
        XCTAssertEqual(stepExits.last?.parameters, [
            "action_name": .string("onboarding_step_exit"),
            "screen_name": .string("onboarding_push"),
            "step": .string("onboarding_push"),
            "page": .int(1),
            "step_index": .int(1),
            "exit": .string("next"),
            "step_duration_s": .int(8),
            "duration_bucket": .string("5_15s")
        ])

        advance(1)
        sut.back()
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("back"))
        XCTAssertEqual(stepExits.last?.parameters["page"], .int(2))

        await sut.primary(); await sut.primary(); await sut.primary()
        XCTAssertEqual(sut.uiState.step, .permission)
        await sut.primary() // allowed
        XCTAssertEqual(sut.uiState.step, .paywall)
        advance(20)
        await sut.secondary() // Not now

        XCTAssertEqual(sut.uiState.result, .declined)
        XCTAssertEqual(stepExits.last?.parameters["step"], .string("onboarding_push_paywall"))
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("skip"))
        XCTAssertEqual(stepExits.last?.parameters["step_duration_s"], .int(20))
        XCTAssertNil(stepExits.last?.parameters["page"])
    }

    func testDoneOnConfigureCompletes() async {
        let sut = makeSUT()
        await advanceToPaywall(sut) // … permission allowed
        await sut.primary() // bought
        XCTAssertEqual(sut.uiState.step, .configure)

        await sut.primary() // Done

        XCTAssertEqual(stepExits.last?.parameters["step"], .string("onboarding_push_configure"))
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("completed"))
        XCTAssertEqual(stepExits.compactMap { $0.parameters["step_index"] }, (1...6).map { AnalyticsValue.int($0) })
        XCTAssertEqual(stepExits.map { $0.parameters["step"] },
                       ["onboarding_push", "onboarding_push", "onboarding_push", "onboarding_push_permission",
                        "onboarding_push_paywall", "onboarding_push_configure"].map { AnalyticsValue.string($0) },
                       "The permission is left before the paywall")
    }

    func testCloseOutsideTheOnboardingIsASkipWithItsSource() async {
        let sut = makeSUT(origin: .pushSettings)
        await sut.start()

        sut.close()

        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("skip"))
        XCTAssertEqual(stepExits.last?.parameters["source"], .string(PushOnboardingOrigin.pushSettings.rawValue))
    }

    // MARK: E9 / E6 purchase failures and messages

    func testAFailedPurchaseCarriesItsReasonAndShowsTheMessage() async {
        let store = ScriptedPushPurchasing()
        store.purchaseOutcome = .failed(PushStoreFailure(.network, code: "URLError.-1009"))
        let sut = makeSUT(purchasing: store)
        await advanceToPaywall(sut)

        await sut.primary()

        let purchase = actions(.onboardingPushPurchase).last
        XCTAssertEqual(purchase?.parameters["result"], .string("failure"))
        XCTAssertEqual(purchase?.parameters["error_category"], .string("network"))
        XCTAssertEqual(purchase?.parameters["error_code"], .string("URLError.-1009"))
        XCTAssertEqual(sut.uiState.paywallMessage, PushOnboardingCopy.purchaseFailed)
        XCTAssertEqual(errorsShown.last?.parameters, [
            "screen_name": .string("onboarding_push_paywall"),
            "presentation": .string("inline"),
            "error_category": .string("network"),
            "reason": .string("purchase_failed")
        ])
        XCTAssertTrue(revenue.reported.isEmpty)
    }

    func testAPurchaseFromTheSupportSheetCarriesItsSource() async {
        let store = ScriptedPushPurchasing()
        store.purchaseOutcome = .cancelled
        let sut = makeSUT(purchasing: store, origin: .supportSheet)
        await advanceToPaywall(sut)

        await sut.primary()

        let purchase = actions(.onboardingPushPurchase).last
        XCTAssertEqual(purchase?.parameters["result"], .string("cancelled"))
        XCTAssertEqual(purchase?.parameters["source"], .string("support_sheet"))
    }

    func testAPurchaseFromTheOnboardingHasNoSource() async {
        let store = ScriptedPushPurchasing()
        store.purchaseOutcome = .cancelled
        let sut = makeSUT(purchasing: store)
        await advanceToPaywall(sut)

        await sut.primary()

        XCTAssertNotNil(actions(.onboardingPushPurchase).last)
        XCTAssertNil(actions(.onboardingPushPurchase).last?.parameters["source"])
    }

    func testANotAllowedPurchase() async {
        let store = ScriptedPushPurchasing()
        store.purchaseOutcome = .failed(PushStoreFailure(.notAllowed, code: "StoreKitError.notEntitled"))
        let sut = makeSUT(purchasing: store)
        await advanceToPaywall(sut)

        await sut.primary()

        XCTAssertEqual(actions(.onboardingPushPurchase).last?.parameters["error_category"], .string("forbidden"))
        XCTAssertEqual(actions(.onboardingPushPurchase).last?.parameters["error_code"], .string("StoreKitError.notEntitled"))
        XCTAssertEqual(sut.uiState.paywallMessage, PushOnboardingCopy.purchaseNotAllowed)
        XCTAssertEqual(errorsShown.last?.parameters["reason"], .string("not_allowed"))
        XCTAssertEqual(errorsShown.last?.parameters["error_category"], .string("forbidden"))
    }

    func testAPendingPurchaseShowsItsMessageWithoutAnErrorCategory() async {
        let store = ScriptedPushPurchasing()
        store.purchaseOutcome = .pending
        let sut = makeSUT(purchasing: store)
        await advanceToPaywall(sut)

        await sut.primary()

        XCTAssertEqual(actions(.onboardingPushPurchase).last?.parameters["result"], .string("pending"))
        XCTAssertNil(actions(.onboardingPushPurchase).last?.parameters["error_category"])
        XCTAssertEqual(errorsShown.last?.parameters["reason"], .string("pending"))
        XCTAssertNil(errorsShown.last?.parameters["error_category"])
    }

    func testRedeemAndRestoreFailuresCarryTheirReason() async {
        let store = ScriptedPushPurchasing()
        store.redeemOutcome = .failed(PushStoreFailure(.unknown, code: "no_window_scene"))
        store.restoreOutcome = .failed(PushStoreFailure(.network, code: "URLError.-1001"))
        let sut = makeSUT(purchasing: store)
        await advanceToPaywall(sut)

        await sut.redeemCode()
        await sut.restorePurchases()
        store.restoreOutcome = .nothingToRestore
        await sut.restorePurchases()

        let purchases = actions(.onboardingPushPurchase)
        XCTAssertEqual(purchases.map { $0.parameters["kind"] }, [.string("offer_code"), .string("restore"), .string("restore")])
        XCTAssertEqual(purchases.map { $0.parameters["error_category"] }, [.string("unknown"), .string("network"), nil])
        XCTAssertEqual(purchases.map { $0.parameters["error_code"] }, [.string("no_window_scene"), .string("URLError.-1001"), nil])
        XCTAssertEqual(errorsShown.map { $0.parameters["reason"] },
                       [.string("redeem_failed"), .string("restore_failed"), .string("nothing_to_restore")])
        XCTAssertEqual(sut.uiState.paywallMessage, PushOnboardingCopy.nothingToRestore)
    }

    // MARK: E10 plans

    func testThePlansLoadIsReported() async {
        let sut = makeSUT()
        await sut.start()

        XCTAssertEqual(actions(.onboardingPushProducts).count, 1)
        XCTAssertEqual(actions(.onboardingPushProducts).first?.parameters["result"], .string("success"))
        XCTAssertEqual(actions(.onboardingPushProducts).first?.parameters["count"], .int(2))
    }

    func testThePlansFailureIsReportedWithItsCategory() async {
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(productsFail: true))
        await sut.start()

        let products = actions(.onboardingPushProducts).first
        XCTAssertEqual(products?.parameters["result"], .string("failure"))
        XCTAssertEqual(products?.parameters["error_category"], .string("network"))
        XCTAssertEqual(products?.parameters["error_code"], .string("URLError.-1009"))
        XCTAssertEqual(products?.parameters["screen_name"], .string("onboarding_push_paywall"))
        XCTAssertEqual(sut.uiState.products, PushSubscriptionCatalog.fallbackProducts, "The catalog's prices show")
    }

    func testNoPlanOnSaleIsAFailure() async {
        let store = ScriptedPushPurchasing()
        store.productsResult = .success([])
        let sut = makeSUT(purchasing: store)
        await sut.start()

        XCTAssertEqual(actions(.onboardingPushProducts).first?.parameters["result"], .string("failure"))
        XCTAssertEqual(actions(.onboardingPushProducts).first?.parameters["error_code"], .string("no_products"))
    }

    // MARK: E17 revenue

    func testAPurchaseReportsItsRevenue() async {
        let store = ScriptedPushPurchasing()
        store.purchaseOutcome = .purchased(entitlement())
        let sut = makeSUT(purchasing: store)
        await advanceToPaywall(sut)

        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .configure)
        XCTAssertEqual(revenue.reported, [transaction])
    }

    func testARedeemedCodeReportsItsRevenue() async {
        let store = ScriptedPushPurchasing()
        store.redeemOutcome = .redeemed(entitlement(.offerCode))
        let sut = makeSUT(purchasing: store)
        await advanceToPaywall(sut)

        await sut.redeemCode()

        XCTAssertEqual(revenue.reported, [transaction])
    }

    func testARestoreReportsNoRevenue() async {
        let store = ScriptedPushPurchasing()
        store.restoreOutcome = .restored(entitlement(.purchase))
        let sut = makeSUT(purchasing: store)
        await advanceToPaywall(sut)

        await sut.restorePurchases()

        XCTAssertEqual(sut.uiState.step, .configure)
        XCTAssertTrue(revenue.reported.isEmpty)
    }

    func testAnEntitlementWithoutTransactionReportsNothing() async {
        let sut = makeSUT() // the fake grants entitlements without a transaction
        await advanceToPaywall(sut)

        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .configure)
        XCTAssertTrue(revenue.reported.isEmpty)
    }
}

/// `PushRevenueReporter`: once per transaction, persisted.
@MainActor
final class PushRevenueReporterTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var logged: [AnalyticsPurchase] = []

    override func setUp() {
        super.setUp()
        suiteName = "PushRevenueReporterTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        logged = []
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private func makeSUT() -> PushRevenueReporter {
        PushRevenueReporter(defaults: defaults, logPurchase: { [unowned self] in self.logged.append($0) })
    }

    func testATransactionIsLoggedOnce() async {
        let sut = makeSUT()
        let transaction = PushTransaction(id: 7, productID: PushSubscriptionCatalog.monthlyProductID)

        let first = await sut.reportCompletedPurchase(transaction)
        let second = await sut.reportCompletedPurchase(transaction)
        // A relaunch: a new reporter over the same preferences.
        let third = await makeSUT().reportCompletedPurchase(transaction)

        XCTAssertTrue(first)
        XCTAssertFalse(second)
        XCTAssertFalse(third)
        XCTAssertEqual(logged.map(\.transactionID), [7])
        XCTAssertEqual(logged.first?.productID, PushSubscriptionCatalog.monthlyProductID)
    }

    func testOnlyTheMostRecentIdsAreKept() async {
        let sut = makeSUT()
        for id in 1...UInt64(PushRevenueReporter.maxRememberedIDs + 5) {
            await sut.reportCompletedPurchase(PushTransaction(id: id, productID: "p"))
        }
        let stored = defaults.stringArray(forKey: PushRevenueReporter.reportedTransactionIDsKey) ?? []
        XCTAssertEqual(stored.count, PushRevenueReporter.maxRememberedIDs)
        XCTAssertEqual(stored.first, "6")
    }

    func testTheReportedIdsSurviveDeleteAllAccounts() {
        XCTAssertTrue(AppPreferencesWipePolicy.keeps(PushRevenueReporter.reportedTransactionIDsKey))
    }
}
