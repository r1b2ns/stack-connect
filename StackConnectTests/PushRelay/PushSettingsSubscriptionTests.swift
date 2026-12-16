import XCTest
@testable import StackConnect

/// Settings › Push's "Subscription" section: StoreKit's renewal status mapped
/// to what the section shows, the hub ViewModel loading it, Manage
/// Subscription (analytics, Apple's sheet, refresh once it closes), Restore
/// Purchases, and the section left out of the flow's configure step.
@MainActor
final class PushSettingsSubscriptionTests: XCTestCase {

    private let periodEnd = Date(timeIntervalSince1970: 1_830_000_000)
    private let renewal = Date(timeIntervalSince1970: 1_830_000_100)
    private let graceEnd = Date(timeIntervalSince1970: 1_830_500_000)

    private func snapshot(_ productID: String = PushSubscriptionCatalog.yearlyProductID,
                          state: PushSubscriptionRenewalSnapshot.RenewalState = .subscribed,
                          willAutoRenew: Bool = true,
                          expiration: Date? = nil,
                          renewalDate: Date? = nil,
                          grace: Date? = nil,
                          source: PushEntitlement.Source = .purchase) -> PushSubscriptionRenewalSnapshot {
        PushSubscriptionRenewalSnapshot(productID: productID, renewalState: state, willAutoRenew: willAutoRenew,
                                        expirationDate: expiration ?? periodEnd, renewalDate: renewalDate,
                                        gracePeriodExpirationDate: grace, source: source)
    }

    // MARK: - Status mapping

    func testFreeTrialShowsItsEndDate() {
        let status = PushSubscriptionStatus(snapshot: snapshot(source: .freeTrial))

        XCTAssertEqual(status, PushSubscriptionStatus(plan: .yearly, state: .freeTrial(endsAt: periodEnd)))
    }

    func testOfferCodeShowsTheFreePeriodsEnd() {
        let status = PushSubscriptionStatus(snapshot: snapshot(source: .offerCode))

        XCTAssertEqual(status?.state, .freePeriod(endsAt: periodEnd))
    }

    func testPaidAndAutoRenewingShowsTheRenewalDate() {
        XCTAssertEqual(PushSubscriptionStatus(snapshot: snapshot(renewalDate: renewal))?.state, .renews(on: renewal))
        XCTAssertEqual(PushSubscriptionStatus(snapshot: snapshot())?.state, .renews(on: periodEnd),
                       "Without a renewal date, the end of the period")
    }

    func testAutoRenewOffShowsWhenItExpiresEvenInATrial() {
        XCTAssertEqual(PushSubscriptionStatus(snapshot: snapshot(willAutoRenew: false))?.state, .expires(on: periodEnd))
        XCTAssertEqual(PushSubscriptionStatus(snapshot: snapshot(willAutoRenew: false, source: .freeTrial))?.state,
                       .expires(on: periodEnd))
    }

    func testGracePeriodAndBillingRetryAreAPaymentIssue() {
        let grace = PushSubscriptionStatus(snapshot: snapshot(state: .inGracePeriod, grace: graceEnd))
        let retry = PushSubscriptionStatus(snapshot: snapshot(state: .inBillingRetryPeriod))
        let graceWithoutDate = PushSubscriptionStatus(snapshot: PushSubscriptionRenewalSnapshot(
            productID: PushSubscriptionCatalog.monthlyProductID, renewalState: .inGracePeriod, willAutoRenew: true,
            expirationDate: nil, renewalDate: nil, gracePeriodExpirationDate: nil, source: .purchase))

        XCTAssertEqual(grace?.state, .gracePeriod(until: graceEnd))
        XCTAssertEqual(retry?.state, .billingRetry)
        XCTAssertEqual(graceWithoutDate?.state, .billingRetry)
        XCTAssertTrue(grace?.state.hasPaymentIssue == true)
        XCTAssertTrue(retry?.state.hasPaymentIssue == true)
        XCTAssertFalse(PushSubscriptionStatus.State.renews(on: periodEnd).hasPaymentIssue)
    }

    func testMonthlyAndYearlyComeFromTheProduct() {
        XCTAssertEqual(PushSubscriptionStatus(snapshot: snapshot(PushSubscriptionCatalog.monthlyProductID))?.plan, .monthly)
        XCTAssertEqual(PushSubscriptionStatus(snapshot: snapshot(PushSubscriptionCatalog.yearlyProductID))?.plan, .yearly)
    }

    func testExpiredRevokedAndOtherProductsShowNoSubscription() {
        XCTAssertNil(PushSubscriptionStatus(snapshot: snapshot(state: .expired)))
        XCTAssertNil(PushSubscriptionStatus(snapshot: snapshot(state: .revoked)))
        XCTAssertNil(PushSubscriptionStatus(snapshot: snapshot("zeroSixteen.stackconnect.tip.small")))
    }

    func testPreferredIsActiveBeforeAPaymentIssueThenYearly() {
        let monthly = PushSubscriptionStatus(plan: .monthly, state: .renews(on: periodEnd))
        let yearly = PushSubscriptionStatus(plan: .yearly, state: .renews(on: periodEnd))
        let yearlyRetry = PushSubscriptionStatus(plan: .yearly, state: .billingRetry)

        XCTAssertEqual(PushSubscriptionStatus.preferred(among: [monthly, yearly]), yearly)
        XCTAssertEqual(PushSubscriptionStatus.preferred(among: [yearlyRetry, monthly]), monthly)
        XCTAssertNil(PushSubscriptionStatus.preferred(among: []))
    }

    // MARK: - Copy

    func testStatusLinesFormatDatesWithTheGivenLocale() {
        let locale = Locale(identifier: "en_US")
        let date = PushSettingsSubscriptionCopy.format(periodEnd, locale: locale)

        XCTAssertEqual(PushSettingsSubscriptionCopy.statusLine(.renews(on: periodEnd), locale: locale).value, date)
        XCTAssertEqual(PushSettingsSubscriptionCopy.statusLine(.freeTrial(endsAt: periodEnd), locale: locale).label, "Free trial until")
        XCTAssertEqual(PushSettingsSubscriptionCopy.statusLine(.expires(on: periodEnd), locale: locale).label, "Expires on")
        XCTAssertEqual(PushSettingsSubscriptionCopy.statusLine(.billingRetry, locale: locale).value, "Payment issue")
        XCTAssertNotNil(PushSettingsSubscriptionCopy.paymentWarning(.gracePeriod(until: periodEnd), locale: locale)?.range(of: date))
        XCTAssertNotNil(PushSettingsSubscriptionCopy.paymentWarning(.billingRetry, locale: locale))
        XCTAssertNil(PushSettingsSubscriptionCopy.paymentWarning(.renews(on: periodEnd), locale: locale))
    }

    // MARK: - ViewModel

    private func makeViewModel(reader: FakePushSubscriptionStatusReader,
                               restorer: FakePushSubscriptionPurchasing = FakePushSubscriptionPurchasing(),
                               analytics: MockAnalyticsTracker = MockAnalyticsTracker(),
                               supporter: StubSupporterStatus = StubSupporterStatus(),
                               screen: AnalyticsScreen = .pushSettings) -> PushSettingsHubViewModel {
        PushSettingsHubViewModel(storage: MockPersistentStorable(), service: MockCIPushSubscriptionService(),
                                 appStorePush: MockAppStorePushService(), revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                 relay: MockPushRelayClient(), analytics: analytics,
                                 notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                 permission: FakePushNotificationPermission(),
                                 subscriptionStatus: reader, purchaseRestorer: restorer,
                                 supporterStatus: supporter,
                                 analyticsScreen: screen)
    }

    func testLoadSubscriptionShowsThePlanAndStatus() async {
        let status = PushSubscriptionStatus(plan: .yearly, state: .freeTrial(endsAt: periodEnd))
        let sut = makeViewModel(reader: FakePushSubscriptionStatusReader(status: status))
        XCTAssertEqual(sut.uiState.subscription, .loading)

        await sut.loadSubscription()

        XCTAssertEqual(sut.uiState.subscription, .active(status))
    }

    func testLoadSubscriptionWithoutOneOffersRestore() async {
        let sut = makeViewModel(reader: FakePushSubscriptionStatusReader(status: nil))

        await sut.loadSubscription()

        XCTAssertEqual(sut.uiState.subscription, .none)
    }

    func testAnUnreadableAppStoreIsUnavailableButKeepsAShownSubscription() async {
        let reader = FakePushSubscriptionStatusReader(error: URLError(.notConnectedToInternet))
        let sut = makeViewModel(reader: reader)

        await sut.loadSubscription()
        XCTAssertEqual(sut.uiState.subscription, .unavailable)

        let status = PushSubscriptionStatus(plan: .monthly, state: .renews(on: periodEnd))
        reader.error = nil
        reader.status = status
        await sut.loadSubscription()
        reader.error = URLError(.notConnectedToInternet)
        await sut.loadSubscription()

        XCTAssertEqual(sut.uiState.subscription, .active(status), "A foreground refresh offline keeps what showed")
    }

    func testManageSubscriptionTracksTheTapAndPresentsApplesSheet() {
        let analytics = MockAnalyticsTracker()
        let sut = makeViewModel(reader: FakePushSubscriptionStatusReader(), analytics: analytics)

        sut.manageSubscription()

        XCTAssertTrue(sut.uiState.isManageSubscriptionPresented)
        XCTAssertEqual(analytics.taps(of: .pushSubscriptionManage).count, 1)
        XCTAssertEqual(analytics.taps(of: .pushSubscriptionManage).first?.parameters["screen_name"],
                       .string(AnalyticsScreen.pushSettings.rawValue))
    }

    func testClosingApplesSheetReadsTheStatusAgain() async {
        let reader = FakePushSubscriptionStatusReader(status: PushSubscriptionStatus(plan: .yearly, state: .renews(on: periodEnd)))
        let sut = makeViewModel(reader: reader)
        await sut.loadSubscription()
        sut.manageSubscription()

        // Auto-renew turned off in the sheet.
        reader.status = PushSubscriptionStatus(plan: .yearly, state: .expires(on: periodEnd))
        sut.uiState.isManageSubscriptionPresented = false
        await sut.manageSubscriptionDismissed()

        XCTAssertEqual(reader.readCount, 2)
        XCTAssertFalse(sut.uiState.isManageSubscriptionPresented)
        XCTAssertEqual(sut.uiState.subscription, .active(PushSubscriptionStatus(plan: .yearly, state: .expires(on: periodEnd))))
    }

    func testRestoreFoundReadsTheStatusAgain() async {
        let reader = FakePushSubscriptionStatusReader(status: nil)
        let restorer = FakePushSubscriptionPurchasing(restoreResult: .restored)
        let analytics = MockAnalyticsTracker()
        let sut = makeViewModel(reader: reader, restorer: restorer, analytics: analytics)
        await sut.loadSubscription()

        let status = PushSubscriptionStatus(plan: .yearly, state: .renews(on: periodEnd))
        reader.status = status
        await sut.restorePurchases()

        XCTAssertEqual(restorer.restoreCount, 1)
        XCTAssertEqual(sut.uiState.subscription, .active(status))
        XCTAssertNil(sut.uiState.subscriptionMessage)
        XCTAssertFalse(sut.uiState.isRestoringPurchases)
        XCTAssertEqual(analytics.taps(of: .pushSubscriptionRestore).count, 1)
    }

    func testRestoreOrApplesSheetReadsTheTipPromptsSubscriptionsAgain() async {
        let supporter = StubSupporterStatus()
        let sut = makeViewModel(reader: FakePushSubscriptionStatusReader(),
                                restorer: FakePushSubscriptionPurchasing(restoreResult: .restored),
                                supporter: supporter)

        await sut.restorePurchases()
        XCTAssertEqual(supporter.refreshCount, 1)

        sut.manageSubscription()
        await sut.manageSubscriptionDismissed()
        XCTAssertEqual(supporter.refreshCount, 2)
    }

    func testRestoringNothingDoesNotReadTheTipPromptsSubscriptions() async {
        let supporter = StubSupporterStatus()
        let sut = makeViewModel(reader: FakePushSubscriptionStatusReader(),
                                restorer: FakePushSubscriptionPurchasing(restoreResult: .none),
                                supporter: supporter)

        await sut.restorePurchases()

        XCTAssertEqual(supporter.refreshCount, 0)
    }

    func testRestoreNothingOrFailedSaysWhy() async {
        let nothing = makeViewModel(reader: FakePushSubscriptionStatusReader(),
                                    restorer: FakePushSubscriptionPurchasing(restoreResult: .none))
        await nothing.restorePurchases()
        XCTAssertEqual(nothing.uiState.subscriptionMessage, PushOnboardingCopy.nothingToRestore)

        let failed = makeViewModel(reader: FakePushSubscriptionStatusReader(),
                                   restorer: FakePushSubscriptionPurchasing(restoreResult: .failed))
        await failed.restorePurchases()
        XCTAssertEqual(failed.uiState.subscriptionMessage, PushOnboardingCopy.restoreFailed)
    }

    // MARK: - Only in Settings › Push

    func testOnlySettingsPushShowsTheSection() {
        XCTAssertTrue(PushSettingsView<PushSettingsHubViewModel>.showsSubscription)
        XCTAssertFalse(PushOnboardingConfigureView.showsSubscription, "The flow's configure step: the user just subscribed")
    }

    /// The configure step's list never asks StoreKit: loading the hub leaves
    /// the section untouched.
    func testLoadingTheHubDoesNotReadTheSubscription() async {
        let reader = FakePushSubscriptionStatusReader(status: PushSubscriptionStatus(plan: .yearly, state: .renews(on: periodEnd)))
        let sut = makeViewModel(reader: reader, screen: .onboardingPushConfigure)

        await sut.load()

        XCTAssertEqual(reader.readCount, 0)
        XCTAssertEqual(sut.uiState.subscription, .loading)
        XCTAssertFalse(sut.uiState.isManageSubscriptionPresented)
    }

    func testTheFakeDataModeShowsAnActiveYearlyTrial() async throws {
        let status = try await FakePushSubscriptionStatusReader.yearlyTrial().currentStatus()

        XCTAssertEqual(status?.plan, .yearly)
        guard case .freeTrial = status?.state else { return XCTFail("Expected a free trial, got \(String(describing: status))") }
    }
}
