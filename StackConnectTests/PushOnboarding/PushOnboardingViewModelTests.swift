import XCTest
import StackProtocols
@testable import StackConnect

/// The push pages' step engine: the three intro pages, the paywall (offer,
/// redeem, restore, already subscribed).
@MainActor
final class PushOnboardingViewModelTests: XCTestCase {

    private var analytics: MockAnalyticsTracker!
    private var reporter: RecordingPushEntitlementReporter!

    override func setUp() async throws {
        try await super.setUp()
        analytics = MockAnalyticsTracker()
        reporter = RecordingPushEntitlementReporter()
    }

    override func tearDown() async throws {
        analytics = nil
        reporter = nil
        try await super.tearDown()
    }

    private func makeSUT(
        profile: OnboardingProfile = .developer,
        connected: PushConnectedAccounts = .both,
        purchasing: FakePushSubscriptionPurchasing = FakePushSubscriptionPurchasing(),
        permission: FakePushNotificationPermission = FakePushNotificationPermission(),
        startStep: PushOnboardingStep = .live,
        subscriptions: StubSupporterStatus? = nil
    ) -> PushOnboardingViewModel {
        PushOnboardingViewModel(
            context: PushOnboardingContext(profile: profile, connected: connected),
            startStep: startStep,
            dependencies: PushOnboardingDependencies(purchasing: purchasing, entitlementReporter: reporter,
                                                     permission: permission,
                                                     analytics: analytics,
                                                     subscriptions: subscriptions)
        )
    }

    /// … → Permission → allowed → Configure.
    private func advanceToConfigure(_ sut: PushOnboardingViewModel) async {
        await advanceToPermission(sut)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .configure)
    }

    /// … → Paywall → bought → Permission.
    private func advanceToPermission(_ sut: PushOnboardingViewModel) async {
        await advanceToPaywall(sut)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .permission)
    }

    /// Live → Alerts → Privacy → Paywall.
    private func advanceToPaywall(_ sut: PushOnboardingViewModel) async {
        await sut.start()
        await sut.primary(); await sut.primary(); await sut.primary()
        XCTAssertEqual(sut.uiState.step, .paywall)
    }

    // MARK: Event helpers

    private var screenViews: [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.name == AnalyticsEventName.screenView }
    }

    private func actions(_ action: AnalyticsAction) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.action && $0.parameters[AnalyticsParameterKey.actionName] == .string(action.rawValue)
        }
    }

    private func taps(_ button: AnalyticsButton) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.buttonTap && $0.parameters[AnalyticsParameterKey.buttonName] == .string(button.rawValue)
        }
    }

    // MARK: Intro pages

    func testTheThreePagesThenThePaywall() async {
        let sut = makeSUT(profile: .support)
        await sut.start()

        XCTAssertEqual(sut.uiState.step, .live)
        XCTAssertEqual(screenViews.last?.parameters, ["screen_name": .string("onboarding_push"), "page": .int(1), "profile": .string("support")])
        XCTAssertFalse(sut.uiState.canGoBack, "No Back on the first page")
        XCTAssertEqual(sut.uiState.step.filledDots, 1)
        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.continueTitle)
        XCTAssertNil(sut.uiState.secondaryTitle, "No Skip, no secondary")

        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .alerts)
        XCTAssertEqual(screenViews.last?.parameters["page"], .int(2))
        XCTAssertTrue(sut.uiState.canGoBack)
        XCTAssertEqual(sut.uiState.alerts.map(\.kind), PushOnboardingCatalog.alertOrder(for: .support))

        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .privacy)
        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.seePlans)

        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .paywall)
        XCTAssertEqual(sut.uiState.step.filledDots, 4)
        XCTAssertEqual(screenViews.last?.parameters, ["screen_name": .string("onboarding_push_paywall"),
                                                      "trial": .bool(true), "subscribed": .bool(false)])
        XCTAssertEqual(taps(.onboardingContinue).map { $0.parameters["page"] }, [.int(1), .int(2), .int(3)])
    }

    func testBackReturnsThroughThePages() async {
        let sut = makeSUT()
        await advanceToPaywall(sut)

        sut.back()
        XCTAssertEqual(sut.uiState.step, .privacy)
        sut.back()
        XCTAssertEqual(sut.uiState.step, .alerts)
        sut.back()
        XCTAssertEqual(sut.uiState.step, .live)
        sut.back()
        XCTAssertEqual(sut.uiState.step, .live, "Nothing before page 1")
        XCTAssertEqual(taps(.onboardingBack).count, 3)
    }

    func testTheIntroExampleFollowsTheContext() {
        XCTAssertEqual(makeSUT(profile: .other, connected: .code).uiState.intro.live, .ci)
        XCTAssertEqual(makeSUT(profile: .other, connected: .stores).uiState.intro.rich, .review)
        XCTAssertEqual(makeSUT(profile: .marketing).uiState.intro.rich, .subscription)
    }

    // MARK: Paywall: offer

    func testThePaywallOffersYearlyFirstWithTheTrial() async {
        let sut = makeSUT()
        await advanceToPaywall(sut)
        let state = sut.uiState

        XCTAssertFalse(state.isOwned)
        XCTAssertEqual(state.selectedPlan, .yearly)
        XCTAssertEqual(state.planOptions.map(\.plan), [.yearly, .monthly])
        let yearly = PushSubscriptionCatalog.fallback(.yearly)
        let monthly = PushSubscriptionCatalog.fallback(.monthly)
        XCTAssertEqual(state.planOptions[0].detail, PushOnboardingCopy.planDetail(yearly, trialDays: 14))
        XCTAssertEqual(state.planOptions[1].detail, PushOnboardingCopy.planDetail(monthly, trialDays: 14))
        XCTAssertEqual(state.planOptions[0].price, "US$ 9.99")
        XCTAssertEqual(state.planOptions[1].price, "US$ 0.99")
        XCTAssertNotNil(state.planOptions[0].badge, "Save 16%")
        XCTAssertNil(state.planOptions[1].badge)
        XCTAssertEqual(state.yearlySavings, (0.159090909).formatted(.percent.precision(.fractionLength(0))))
        XCTAssertEqual(state.primaryTitle, PushOnboardingCopy.startTrial(days: 14))
        XCTAssertTrue(state.isPrimaryPurple)
        XCTAssertEqual(state.secondaryTitle, PushOnboardingCopy.notNow)
        XCTAssertTrue(state.showsPaywallLinks)
        XCTAssertEqual(state.renewalText, PushOnboardingCopy.renewal(yearly, trialDays: 14))
    }

    func testPickingMonthlyChangesTheRenewalText() async {
        let sut = makeSUT()
        await advanceToPaywall(sut)

        sut.selectPlan(.monthly)
        sut.selectPlan(.monthly) // no second tap event

        XCTAssertEqual(sut.uiState.selectedPlan, .monthly)
        XCTAssertEqual(sut.uiState.renewalText, PushOnboardingCopy.renewal(PushSubscriptionCatalog.fallback(.monthly), trialDays: 14))
        XCTAssertEqual(taps(.onboardingPushPlan).map { $0.parameters["kind"] }, [.string("monthly")])
    }

    func testWithoutTheTrialThePaywallSaysSubscribe() async {
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(isTrialEligible: false))
        await advanceToPaywall(sut)

        XCTAssertFalse(sut.uiState.isTrialOffered)
        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.subscribe)
        XCTAssertEqual(sut.uiState.planOptions[0].detail, PushOnboardingCopy.planDetail(PushSubscriptionCatalog.fallback(.yearly), trialDays: nil))
        XCTAssertEqual(sut.uiState.planOptions[1].detail, PushOnboardingCopy.planDetail(PushSubscriptionCatalog.fallback(.monthly), trialDays: nil))
        XCTAssertEqual(sut.uiState.renewalText, PushOnboardingCopy.renewal(PushSubscriptionCatalog.fallback(.yearly), trialDays: nil))
        XCTAssertEqual(screenViews.last?.parameters["trial"], .bool(false))
    }

    func testTheCatalogPricesShowWhenTheStoreIsUnreachable() async {
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(productsFail: true))
        await advanceToPaywall(sut)
        XCTAssertEqual(sut.uiState.products, PushSubscriptionCatalog.fallbackProducts)
        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.startTrial(days: 14))
    }

    func testBuyingGoesToThePermission() async {
        let purchasing = FakePushSubscriptionPurchasing()
        let sut = makeSUT(purchasing: purchasing)
        await advanceToPaywall(sut)

        await sut.primary()

        XCTAssertEqual(purchasing.purchasedPlans, [.yearly])
        XCTAssertEqual(sut.uiState.step, .permission)
        XCTAssertEqual(sut.uiState.arrival, .purchased)
        XCTAssertEqual(sut.uiState.arrival?.eyebrow, PushOnboardingCopy.subscribedEyebrow)
        XCTAssertFalse(sut.uiState.canGoBack, "No way back past the purchase")
        XCTAssertEqual(reporter.reported.count, 1, "Handed to the entitlement seam")
        XCTAssertEqual(taps(.onboardingPushSubscribe).first?.parameters["kind"], .string("yearly"))
        XCTAssertEqual(taps(.onboardingPushSubscribe).first?.parameters["trial"], .bool(true))
        let purchase = actions(.onboardingPushPurchase).first
        XCTAssertEqual(purchase?.parameters["result"], .string("success"))
        XCTAssertEqual(purchase?.parameters["kind"], .string("yearly"))
        XCTAssertEqual(screenViews.last?.parameters, ["screen_name": .string("onboarding_push_permission"), "source": .string("purchase")])
    }

    func testACancelledPurchaseStaysOnThePaywall() async {
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(purchaseResult: .cancelled))
        await advanceToPaywall(sut)

        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .paywall)
        XCTAssertNil(sut.uiState.paywallMessage, "Cancelling is not an error")
        XCTAssertFalse(sut.uiState.isPurchasing)
        XCTAssertEqual(actions(.onboardingPushPurchase).first?.parameters["result"], .string("cancelled"))
        XCTAssertTrue(reporter.reported.isEmpty)
    }

    func testAPendingOrFailedPurchaseExplainsItself() async {
        var sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(purchaseResult: .pending))
        await advanceToPaywall(sut)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .paywall)
        XCTAssertEqual(sut.uiState.paywallMessage, PushOnboardingCopy.purchasePending)
        XCTAssertEqual(actions(.onboardingPushPurchase).last?.parameters["result"], .string("pending"))

        sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(purchaseResult: .failed))
        await advanceToPaywall(sut)
        await sut.primary()
        XCTAssertEqual(sut.uiState.paywallMessage, PushOnboardingCopy.purchaseFailed)
        XCTAssertEqual(actions(.onboardingPushPurchase).last?.parameters["result"], .string("failure"))

        sut.selectPlan(.monthly)
        XCTAssertNil(sut.uiState.paywallMessage, "Picking another plan clears it")
    }

    func testNotNowEndsThePushPagesDeclined() async {
        let sut = makeSUT()
        await advanceToPaywall(sut)

        await sut.secondary()

        XCTAssertEqual(sut.uiState.result, .declined)
        XCTAssertEqual(taps(.onboardingPushNotNow).count, 1)
        await sut.primary()
        XCTAssertEqual(sut.uiState.result, .declined, "Nothing moves once ended")
    }

    // MARK: Paywall: redeem and restore

    func testRedeemingACodeGoesToThePermissionWithItsFreeMonths() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let purchasing = FakePushSubscriptionPurchasing(now: { now })
        let sut = makeSUT(purchasing: purchasing)
        await advanceToPaywall(sut)

        await sut.redeemCode()

        XCTAssertEqual(purchasing.redeemCount, 1)
        XCTAssertEqual(sut.uiState.step, .permission)
        XCTAssertEqual(sut.uiState.arrival, .redeemed(months: 3))
        XCTAssertEqual(sut.uiState.arrival?.eyebrow, PushOnboardingCopy.codeRedeemedEyebrow(months: 3))
        XCTAssertEqual(reporter.reported, [FakePushSubscriptionPurchasing.redeemedCodeEntitlement(now: now)])
        XCTAssertEqual(taps(.onboardingPushRedeem).count, 1)
        let purchase = actions(.onboardingPushPurchase).first
        XCTAssertEqual(purchase?.parameters["kind"], .string("offer_code"))
        XCTAssertEqual(purchase?.parameters["result"], .string("success"))
        XCTAssertEqual(screenViews.last?.parameters["source"], .string("offer_code"))
    }

    func testAClosedCodeSheetStaysOnThePaywall() async {
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(redeemResult: .cancelled))
        await advanceToPaywall(sut)
        await sut.redeemCode()
        XCTAssertEqual(sut.uiState.step, .paywall)
        XCTAssertNil(sut.uiState.paywallMessage)
        XCTAssertEqual(actions(.onboardingPushPurchase).first?.parameters["result"], .string("cancelled"))

        let failing = makeSUT(purchasing: FakePushSubscriptionPurchasing(redeemResult: .failed))
        await advanceToPaywall(failing)
        await failing.redeemCode()
        XCTAssertEqual(failing.uiState.paywallMessage, PushOnboardingCopy.redeemFailed)
    }

    func testRedeemAndRestoreOnlyWorkOnThePaywall() async {
        let purchasing = FakePushSubscriptionPurchasing(restoreResult: .restored)
        let sut = makeSUT(purchasing: purchasing)
        await sut.start()
        await sut.redeemCode()
        await sut.restorePurchases()
        XCTAssertEqual(purchasing.redeemCount, 0)
        XCTAssertEqual(purchasing.restoreCount, 0)
        XCTAssertEqual(sut.uiState.step, .live)
    }

    func testRestoringFindsTheSubscription() async {
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(restoreResult: .restored))
        await advanceToPaywall(sut)

        await sut.restorePurchases()

        XCTAssertEqual(sut.uiState.step, .permission)
        XCTAssertEqual(sut.uiState.arrival, .alreadySubscribed)
        XCTAssertEqual(actions(.onboardingPushPurchase).first?.parameters["kind"], .string("restore"))
        XCTAssertEqual(taps(.onboardingPushRestore).count, 1)
    }

    func testRestoringNothingSaysSo() async {
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(restoreResult: .none))
        await advanceToPaywall(sut)
        await sut.restorePurchases()
        XCTAssertEqual(sut.uiState.step, .paywall)
        XCTAssertEqual(sut.uiState.paywallMessage, PushOnboardingCopy.nothingToRestore)

        let failing = makeSUT(purchasing: FakePushSubscriptionPurchasing(restoreResult: .failed))
        await advanceToPaywall(failing)
        await failing.restorePurchases()
        XCTAssertEqual(failing.uiState.paywallMessage, PushOnboardingCopy.restoreFailed)
    }

    // MARK: Paywall: already subscribed

    func testAnActiveSubscriptionReplacesTheOffer() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let existing = FakePushSubscriptionPurchasing.redeemedCodeEntitlement(now: now)
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(entitlement: existing))
        await advanceToPaywall(sut)
        let state = sut.uiState

        XCTAssertTrue(state.isOwned)
        XCTAssertEqual(state.primaryTitle, PushOnboardingCopy.continueTitle)
        XCTAssertFalse(state.isPrimaryPurple)
        XCTAssertNil(state.secondaryTitle, "No Not now")
        XCTAssertFalse(state.showsPaywallLinks)
        XCTAssertEqual(state.ownedRows.map(\.title), [PushOnboardingCopy.planRow, PushOnboardingCopy.freeUntilRow, PushOnboardingCopy.thenRow])
        XCTAssertEqual(state.ownedRows[0].value, PushOnboardingCopy.planName(.yearly))
        XCTAssertEqual(state.ownedRows[1].value, FakePushSubscriptionPurchasing.codeEnds(from: now).formatted(date: .abbreviated, time: .omitted))
        XCTAssertEqual(state.ownedRows[2].value, PushOnboardingCopy.priceSlashPeriod(PushSubscriptionCatalog.fallback(.yearly)))
        XCTAssertEqual(state.ownedBody, PushOnboardingCopy.ownedBody(existing, product: PushSubscriptionCatalog.fallback(.yearly)))
        XCTAssertEqual(screenViews.last?.parameters["subscribed"], .bool(true))

        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .permission)
        XCTAssertEqual(sut.uiState.arrival, .alreadySubscribed)
        XCTAssertEqual(sut.uiState.arrival?.eyebrow, PushOnboardingCopy.alreadySubscribed)
        XCTAssertTrue(actions(.onboardingPushPurchase).isEmpty, "Nothing bought")
    }

    func testAPaidSubscriptionShowsItsRenewal() async {
        let renews = Date(timeIntervalSince1970: 1_800_000_000)
        let existing = PushEntitlement(plan: .monthly, source: .purchase, renewsAt: renews)
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(entitlement: existing))
        await advanceToPaywall(sut)

        XCTAssertEqual(sut.uiState.ownedRows.map(\.title), [PushOnboardingCopy.planRow, PushOnboardingCopy.renewsOnRow, PushOnboardingCopy.priceRow])
        XCTAssertEqual(sut.uiState.ownedRows[2].value, PushOnboardingCopy.priceSlashPeriod(PushSubscriptionCatalog.fallback(.monthly)))
    }

    // MARK: Permission

    func testAllowingNotificationsGoesToTheSetup() async {
        let permission = FakePushNotificationPermission(allows: true)
        let sut = makeSUT(permission: permission)
        await advanceToPermission(sut)
        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.allowNotifications)
        XCTAssertNil(sut.uiState.secondaryTitle)

        await sut.primary()

        XCTAssertEqual(permission.requestCount, 1)
        XCTAssertEqual(sut.uiState.step, .configure)
        XCTAssertEqual(taps(.onboardingPushAllow).count, 1)
        XCTAssertEqual(actions(.onboardingPushPermission).first?.parameters["outcome"], .string("allowed"))
    }

    func testDenyingNotificationsShowsTheBannerThenContinues() async {
        let permission = FakePushNotificationPermission(allows: false)
        let sut = makeSUT(permission: permission)
        await advanceToPermission(sut)

        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .permission, "Stays, with the banner")
        XCTAssertTrue(sut.uiState.isPermissionDenied)
        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.continueTitle)
        XCTAssertEqual(actions(.onboardingPushPermission).first?.parameters["outcome"], .string("denied"))

        await sut.primary()

        XCTAssertEqual(permission.requestCount, 1, "iOS asks once: Continue doesn't ask again")
        XCTAssertEqual(sut.uiState.step, .configure, "Settings › Push's rows then say notifications are off")
    }

    func testThePermissionStepHasNoBack() async {
        let sut = makeSUT()
        await advanceToPermission(sut)
        XCTAssertFalse(sut.uiState.canGoBack)
        sut.back()
        XCTAssertEqual(sut.uiState.step, .permission)
        XCTAssertEqual(sut.uiState.step.filledDots, 4)
    }

    // MARK: Configure

    /// "Choose what sends alerts" is Settings › Push: one Done, no Later,
    /// no Back, every dot grey.
    func testTheConfigureStepOffersOnlyDone() async {
        let sut = makeSUT(profile: .admin)
        await advanceToConfigure(sut)

        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.done)
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)
        XCTAssertNil(sut.uiState.secondaryTitle)
        XCTAssertFalse(sut.uiState.canGoBack)
        XCTAssertEqual(sut.uiState.step.filledDots, 0)
        XCTAssertEqual(screenViews.last?.parameters["screen_name"], .string("onboarding_push_configure"))
    }

    /// Done ends the pages subscribed at once: each screen already turned
    /// its alerts on, there is nothing left to apply.
    func testDoneFinishesSubscribed() async {
        let sut = makeSUT()
        await advanceToConfigure(sut)

        await sut.primary()

        XCTAssertEqual(sut.uiState.result, .subscribed)
        XCTAssertEqual(sut.uiState.step, .configure, "No setup page after it")
        XCTAssertEqual(taps(.done).count, 1)
        XCTAssertEqual(taps(.done).first?.parameters["screen_name"], .string("onboarding_push_configure"))
        XCTAssertFalse(sut.uiState.isPrimaryEnabled, "Once")

        await sut.primary()
        XCTAssertEqual(taps(.done).count, 1)
    }

    func testDoneAfterARefusalStillFinishesSubscribed() async {
        let sut = makeSUT(permission: FakePushNotificationPermission(allows: false))
        await advanceToPermission(sut)
        await sut.primary(); await sut.primary()
        XCTAssertEqual(sut.uiState.step, .configure)

        await sut.secondary()
        XCTAssertNil(sut.uiState.result, "No secondary button: nothing happens")

        await sut.primary()
        XCTAssertEqual(sut.uiState.result, .subscribed)
    }

    /// The fake data mode's `-StackFakePushStep configure`: past the
    /// paywall, so subscribed.
    func testStartingOnConfigureCountsAsSubscribed() async {
        let sut = makeSUT(startStep: .configure)
        await sut.start()

        XCTAssertEqual(sut.uiState.step, .configure)
        XCTAssertEqual(sut.uiState.arrival, .purchased)
        XCTAssertEqual(sut.uiState.closeResult, .subscribed)
        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.done)
    }

    // MARK: Tip prompts

    func testBuyingRedeemingOrRestoringReadsTheSubscriptionsAgain() async {
        let bought = StubSupporterStatus(.notSupporter)
        let buyer = makeSUT(subscriptions: bought)
        await advanceToPaywall(buyer)
        await buyer.primary()
        XCTAssertEqual(bought.refreshCount, 1, "The tip prompts stop for the new subscriber")

        let redeemed = StubSupporterStatus(.notSupporter)
        let redeemer = makeSUT(subscriptions: redeemed)
        await advanceToPaywall(redeemer)
        await redeemer.redeemCode()
        XCTAssertEqual(redeemed.refreshCount, 1)

        let restored = StubSupporterStatus(.notSupporter)
        let restorer = makeSUT(purchasing: FakePushSubscriptionPurchasing(restoreResult: .restored), subscriptions: restored)
        await advanceToPaywall(restorer)
        await restorer.restorePurchases()
        XCTAssertEqual(restored.refreshCount, 1)
    }

    func testACancelledPurchaseDoesNotReadTheSubscriptions() async {
        let supporter = StubSupporterStatus(.notSupporter)
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(purchaseResult: .cancelled), subscriptions: supporter)
        await advanceToPaywall(sut)

        await sut.primary()

        XCTAssertEqual(supporter.refreshCount, 0)
    }
}
