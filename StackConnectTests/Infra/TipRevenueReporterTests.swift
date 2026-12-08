import XCTest
import StackProtocols
@testable import StackConnect

/// Tip revenue logging (`Analytics.logTransaction` through
/// `AnalyticsRevenueLogging`): once per completed tip, never for a revoked one
/// or an opted-out user, from the purchase flow or the transaction observer.
@MainActor
final class TipRevenueReporterTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var analytics: MockAnalyticsTracker!
    private var sut: TipRevenueReporter!

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "TipRevenueReporterTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        analytics = MockAnalyticsTracker()
        sut = makeReporter()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        sut = nil
        analytics = nil
        defaults = nil
        suiteName = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func makeReporter() -> TipRevenueReporter {
        let analytics = analytics!
        return TipRevenueReporter(defaults: defaults, logPurchase: { analytics.logPurchase($0) })
    }

    private func tip(_ id: UInt64, revoked: Bool = false) -> TipTransaction {
        TipTransaction(id: id, productID: TipJarCatalog.Tip.coffee.rawValue, isRevoked: revoked)
    }

    private var loggedIDs: [UInt64] { analytics.loggedPurchases.map(\.transactionID) }

    // MARK: - Reporter

    func testFirstReportLogsThePurchase() async {
        let reported = await sut.reportCompletedTip(tip(1))

        XCTAssertTrue(reported)
        XCTAssertEqual(loggedIDs, [1])
        XCTAssertEqual(analytics.loggedPurchases.first?.productID, TipJarCatalog.Tip.coffee.rawValue)
    }

    func testSameTransactionIsLoggedOnlyOnce() async {
        let first = await sut.reportCompletedTip(tip(1))
        let second = await sut.reportCompletedTip(tip(1))

        XCTAssertTrue(first)
        XCTAssertFalse(second)
        XCTAssertEqual(loggedIDs, [1])
    }

    func testDistinctTransactionsAreEachLogged() async {
        _ = await sut.reportCompletedTip(tip(1))
        _ = await sut.reportCompletedTip(tip(2))

        XCTAssertEqual(loggedIDs, [1, 2])
    }

    func testRevokedTransactionIsNeverLogged() async {
        let reported = await sut.reportCompletedTip(tip(1, revoked: true))

        XCTAssertFalse(reported)
        XCTAssertTrue(analytics.loggedPurchases.isEmpty)
    }

    func testReportedTransactionIsNotLoggedAgainAfterARelaunch() async {
        _ = await sut.reportCompletedTip(tip(1))

        let relaunched = makeReporter()
        let reported = await relaunched.reportCompletedTip(tip(1))

        XCTAssertFalse(reported)
        XCTAssertEqual(loggedIDs, [1])
    }

    func testRememberedIDsAreCapped() async {
        let count = TipRevenueReporter.maxRememberedIDs + 5
        for id in 1...UInt64(count) {
            _ = await sut.reportCompletedTip(tip(id))
        }

        let stored = defaults.stringArray(forKey: TipRevenueReporter.reportedTransactionIDsKey) ?? []
        XCTAssertEqual(stored.count, TipRevenueReporter.maxRememberedIDs)
        XCTAssertEqual(stored.last, String(count))
    }

    func testOptedOutUserLogsNoRevenue() async {
        analytics = MockAnalyticsTracker(isEnabled: false)
        sut = makeReporter()

        _ = await sut.reportCompletedTip(tip(1))

        XCTAssertTrue(analytics.loggedPurchases.isEmpty)
    }

    // MARK: - Analytics service gate

    func testServiceHandsThePurchaseToProvidersWhenEnabled() {
        let (service, provider) = makeService(enabled: true)

        service.logPurchase(AnalyticsPurchase(transactionID: 1, productID: "tip"))

        XCTAssertEqual(provider.calls, [.logPurchase(productID: "tip")])
    }

    func testServiceSendsNoPurchaseWhenOptedOut() {
        let (service, provider) = makeService(enabled: false)

        service.logPurchase(AnalyticsPurchase(transactionID: 1, productID: "tip"))

        XCTAssertFalse(provider.calls.contains(.logPurchase(productID: "tip")))
    }

    private func makeService(enabled: Bool) -> (AnalyticsService, MockAnalyticsProvider) {
        let settings = AppSettings(defaults: defaults)
        settings.setEnabled(enabled, for: .analyticsEnabled)
        let provider = MockAnalyticsProvider()
        let service = AnalyticsService(providers: [provider], settings: settings, bundle: Bundle(for: Self.self))
        return (service, provider)
    }

    // MARK: - Purchase flow

    func testVerifiedPurchaseIsReportedOnceAndFinished() async {
        let finishes = Counter()

        let outcome = await TipTransactionCompletion.completePurchase(
            .verified, transaction: tip(1), reporter: sut, finish: { await finishes.increment() }
        )

        XCTAssertEqual(outcome, .success)
        XCTAssertEqual(loggedIDs, [1])
        let finished = await finishes.value
        XCTAssertEqual(finished, 1)
    }

    func testCancelledPendingAndFailedPurchasesReportNothing() async {
        let finishes = Counter()

        for result: TipPurchaseOutcomeMapper.StoreResult in [.userCancelled, .pending, .unverified, .unknown] {
            _ = await TipTransactionCompletion.completePurchase(
                result, transaction: nil, reporter: sut, finish: { await finishes.increment() }
            )
        }

        XCTAssertTrue(analytics.loggedPurchases.isEmpty)
        let finished = await finishes.value
        XCTAssertEqual(finished, 0)
    }

    func testUnverifiedPurchaseIsNeitherReportedNorFinished() async {
        let finishes = Counter()

        let outcome = await TipTransactionCompletion.completePurchase(
            .unverified, transaction: tip(1), reporter: sut, finish: { await finishes.increment() }
        )

        XCTAssertEqual(outcome, .failed(.verificationFailed))
        XCTAssertTrue(analytics.loggedPurchases.isEmpty)
        let finished = await finishes.value
        XCTAssertEqual(finished, 0)
    }

    // MARK: - Observer (deferred completions)

    private func completeObserved(_ transaction: TipTransaction, finishes: Counter, completions: Counter) async {
        let analytics = analytics!
        await TipTransactionCompletion.completeObserved(
            transaction,
            reporter: sut,
            finish: { await finishes.increment() },
            onTipCompleted: { await completions.increment() },
            track: { analytics.track($0) }
        )
    }

    func testDeferredCompletionLogsRevenueAndSuccessOnce() async throws {
        let finishes = Counter()
        let completions = Counter()

        await completeObserved(tip(7), finishes: finishes, completions: completions)
        // StoreKit may deliver the same transaction again (updates + unfinished).
        await completeObserved(tip(7), finishes: finishes, completions: completions)

        XCTAssertEqual(loggedIDs, [7])
        let events = analytics.actions(of: .purchaseTip)
        XCTAssertEqual(events.count, 1)
        let event = try XCTUnwrap(events.first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.result], .string(AnalyticsResult.success.rawValue))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.productId], .string(TipJarCatalog.Tip.coffee.rawValue))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.trigger], .string(SyncTrigger.background.rawValue))
        XCTAssertNil(event.parameters[AnalyticsParameterKey.screenName])
        let finished = await finishes.value
        XCTAssertEqual(finished, 2)
    }

    func testObservedTransactionAlreadyReportedByThePurchaseFlowIsNotTrackedAgain() async {
        let finishes = Counter()
        let completions = Counter()
        _ = await TipTransactionCompletion.completePurchase(.verified, transaction: tip(3), reporter: sut, finish: {})

        await completeObserved(tip(3), finishes: finishes, completions: completions)

        XCTAssertEqual(loggedIDs, [3])
        XCTAssertTrue(analytics.actions(of: .purchaseTip).isEmpty)
        let finished = await finishes.value
        let completed = await completions.value
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(completed, 1, "Still recorded as a completed tip")
    }

    func testRevokedObservedTransactionIsFinishedButNeverReported() async {
        let finishes = Counter()
        let completions = Counter()

        await completeObserved(tip(4, revoked: true), finishes: finishes, completions: completions)

        XCTAssertTrue(analytics.loggedPurchases.isEmpty)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)
        let finished = await finishes.value
        let completed = await completions.value
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(completed, 0)
    }

    func testDeferredCompletionSendsNothingWhenOptedOut() async {
        analytics = MockAnalyticsTracker(isEnabled: false)
        sut = makeReporter()
        let completions = Counter()

        await completeObserved(tip(5), finishes: Counter(), completions: completions)

        XCTAssertTrue(analytics.loggedPurchases.isEmpty)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)
        let completed = await completions.value
        XCTAssertEqual(completed, 1)
    }

    // MARK: - Error categories

    func testTipFailureCategories() {
        XCTAssertEqual(AnalyticsErrorCategory(tipFailure: .network), .network)
        XCTAssertEqual(AnalyticsErrorCategory(tipFailure: .notAllowed), .forbidden)
        XCTAssertEqual(AnalyticsErrorCategory(tipFailure: .verificationFailed), .server)
        XCTAssertEqual(AnalyticsErrorCategory(tipFailure: .productUnavailable), .unknown)
        XCTAssertEqual(AnalyticsErrorCategory(tipFailure: .unknown), .unknown)
    }

    func testTipLoadErrorCategories() {
        struct SomeError: Error {}
        XCTAssertEqual(AnalyticsErrorCategory(tipLoadError: URLError(.notConnectedToInternet)), .network)
        XCTAssertEqual(AnalyticsErrorCategory(tipLoadError: SomeError()), .unknown)
    }
}

/// Counts async calls from `@Sendable` closures.
private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
