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
        setup: FakePushAlertsSetup? = nil,
        startStep: PushOnboardingStep = .live
    ) -> PushOnboardingViewModel {
        PushOnboardingViewModel(
            context: PushOnboardingContext(profile: profile, connected: connected),
            startStep: startStep,
            dependencies: PushOnboardingDependencies(purchasing: purchasing, entitlementReporter: reporter,
                                                     permission: permission,
                                                     setup: setup ?? FakePushAlertsSetup(items: FakePushAlertsSetup.catalog(connected: connected)),
                                                     analytics: analytics)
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
        XCTAssertFalse(sut.uiState.notificationsOff)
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
        XCTAssertEqual(sut.uiState.step, .configure)
        XCTAssertTrue(sut.uiState.notificationsOff, "Choose what sends alerts says alerts wait")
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

    func testTheSetupOffersTheItemsWithTheProfilesDefaults() async throws {
        let sut = makeSUT(profile: .admin)
        await advanceToConfigure(sut)
        let items = try XCTUnwrap(sut.uiState.setupItems)

        XCTAssertEqual(items, FakePushAlertsSetup.catalog(connected: .both))
        XCTAssertEqual(sut.uiState.selection, PushSetupSelection.defaults(for: .admin, items: items))
        XCTAssertEqual(sut.uiState.itemCount, 1, "Checkout: its alerts and its revenue alerts")
        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.turnOnAlerts(count: 1))
        XCTAssertEqual(sut.uiState.secondaryTitle, PushOnboardingCopy.later)
        XCTAssertFalse(sut.uiState.notificationsOff)
        XCTAssertFalse(sut.uiState.canGoBack)
        XCTAssertEqual(screenViews.last?.parameters["screen_name"], .string("onboarding_push_configure"))
    }

    func testTogglesAndRunsModeChangeTheSelection() async throws {
        let sut = makeSUT(profile: .developer)
        await advanceToConfigure(sut)
        let items = try XCTUnwrap(sut.uiState.setupItems)

        sut.toggleRepository(items.repositories[1].id)
        sut.toggleApp(items.apps[0].id)
        sut.toggleRevenue(.renewals)
        sut.setRunsScope(.all)
        sut.setRunsScope(.all)

        XCTAssertEqual(sut.uiState.selection.repositoryIds, [items.repositories[0].id, items.repositories[1].id])
        XCTAssertTrue(sut.uiState.selection.appIds.isEmpty)
        XCTAssertEqual(sut.uiState.selection.revenueKinds, [.renewals])
        XCTAssertEqual(sut.uiState.selection.runsScope, .all)
        XCTAssertEqual(sut.uiState.itemCount, 2, "Revenue alerts ride on their app, which is off")
        XCTAssertFalse(sut.uiState.plannedTasks.contains { $0.kind == "revenue" }, "Regression: no revenue task with Checkout off")
        XCTAssertEqual(taps(.onboardingPushToggle).map { $0.parameters["kind"] }, [.string("repo"), .string("app"), .string("revenue")])
        XCTAssertEqual(taps(.onboardingPushToggle).map { $0.parameters["selected"] }, [.bool(true), .bool(false), .bool(true)])
        XCTAssertEqual(taps(.onboardingPushRunsMode).map { $0.parameters["mode"] }, [.string("all")])
    }

    func testTogglesOnlyWorkOnTheSetupStep() async {
        let sut = makeSUT()
        await sut.start()
        sut.toggleRevenue(.refunds)
        sut.setRunsScope(.all)
        XCTAssertEqual(sut.uiState.selection, PushSetupSelection())
    }

    func testLaterLeavesEverythingOff() async {
        let setup = FakePushAlertsSetup(items: FakePushAlertsSetup.catalog(connected: .both))
        let sut = makeSUT(setup: setup)
        await advanceToConfigure(sut)

        await sut.secondary()

        XCTAssertEqual(sut.uiState.result, .subscribed)
        XCTAssertTrue(setup.performed.isEmpty)
        XCTAssertEqual(taps(.onboardingPushLater).count, 1)
    }

    func testTheSetupAfterARefusalSaysAlertsWait() async {
        let sut = makeSUT(permission: FakePushNotificationPermission(allows: false))
        await advanceToPermission(sut)
        await sut.primary(); await sut.primary()

        XCTAssertEqual(sut.uiState.step, .configure)
        XCTAssertTrue(sut.uiState.notificationsOff)
        XCTAssertNotNil(sut.uiState.setupItems)
    }

    // MARK: Applying and done

    func testTurningOnRunsEachTaskThenSaysTheAlertsAreOn() async throws {
        let setup = FakePushAlertsSetup(items: FakePushAlertsSetup.catalog(connected: .both))
        let sut = makeSUT(profile: .developer, setup: setup)
        await advanceToConfigure(sut)
        let items = try XCTUnwrap(sut.uiState.setupItems)

        await sut.primary() // Turn On Alerts

        XCTAssertEqual(setup.performed, [.registerDevice, .repository(items.repositories[0], scope: .mine), .appStoreAlerts(items.apps[0])])
        XCTAssertEqual(sut.uiState.step, .done)
        XCTAssertEqual(sut.uiState.taskRows.map(\.state), [.done, .done, .done])
        XCTAssertEqual(sut.uiState.summary, PushSetupPlan.summary(repositories: 1, apps: 1))
        XCTAssertEqual(taps(.onboardingPushTurnOn).first?.parameters["count"], .int(2))
        let configured = try XCTUnwrap(actions(.onboardingPushConfigured).first)
        XCTAssertEqual(configured.parameters["result"], .string("success"))
        XCTAssertEqual(configured.parameters["repos"], .int(1))
        XCTAssertEqual(configured.parameters["apps"], .int(1))
        XCTAssertEqual(configured.parameters["revenue_kinds"], .int(0))
        XCTAssertEqual(configured.parameters["failed_count"], .int(0))
        XCTAssertEqual(screenViews.suffix(2).map { $0.parameters["screen_name"] },
                       [.string("onboarding_push_applying"), .string("onboarding_push_done")])

        await sut.primary() // Continue

        XCTAssertEqual(sut.uiState.result, .subscribed)
    }

    func testAFailedTaskStaysWithItsReasonAndTheRestRuns() async throws {
        let setup = FakePushAlertsSetup(items: FakePushAlertsSetup.catalog(connected: .both), failingKinds: ["repo"])
        let sut = makeSUT(profile: .developer, setup: setup)
        await advanceToConfigure(sut)

        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .applying, "Failures stay visible")
        XCTAssertEqual(sut.uiState.taskRows.map(\.state), [.done, .failed, .done])
        XCTAssertEqual(sut.uiState.taskRows[1].message, PushSetupFailure.generic.message)
        XCTAssertEqual(sut.uiState.failedCount, 1)
        XCTAssertFalse(sut.uiState.isApplying)
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)
        XCTAssertEqual(sut.uiState.primaryTitle, PushOnboardingCopy.continueTitle)
        XCTAssertEqual(actions(.onboardingPushConfigured).first?.parameters["result"], .string("failure"))
        XCTAssertEqual(actions(.onboardingPushConfigured).first?.parameters["failed_count"], .int(1))

        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .done)
        XCTAssertEqual(sut.uiState.summary, PushSetupPlan.summary(repositories: 0, apps: 1), "Only what was set up")
    }

    func testMarketingTurnsOnRevenueWithItsApp() async {
        let setup = FakePushAlertsSetup(items: FakePushAlertsSetup.catalog(connected: .stores))
        let sut = makeSUT(profile: .marketing, connected: .stores, setup: setup)
        await advanceToConfigure(sut)

        await sut.primary()

        XCTAssertEqual(setup.performed.map(\.kind), ["device", "app", "revenue"], "Marketing starts with the revenue app on")
        XCTAssertEqual(sut.uiState.summary, PushSetupPlan.summary(repositories: 0, apps: 1))
        XCTAssertEqual(actions(.onboardingPushConfigured).first?.parameters["revenue_kinds"], .int(3))
    }

    func testStartingOnTheSetupReadsTheItems() async {
        let sut = makeSUT(startStep: .configure)
        await sut.start()
        XCTAssertNotNil(sut.uiState.setupItems)
        XCTAssertEqual(sut.uiState.arrival, .purchased)

        let done = makeSUT(startStep: .done)
        await done.start()
        XCTAssertEqual(done.uiState.step, .done)
        XCTAssertFalse(done.uiState.taskRows.isEmpty)
    }

    /// Regression: started on done (fake data `-StackFakePushStep done`) the
    /// page said "Nothing sends alerts yet." with Continue disabled while
    /// the default selection was being applied.
    func testStartingOnDoneAppliesTheDefaultsAndCanContinue() async throws {
        let setup = FakePushAlertsSetup(items: FakePushAlertsSetup.catalog(connected: .both))
        let sut = makeSUT(profile: .developer, setup: setup, startStep: .done)

        XCTAssertTrue(sut.uiState.isPrimaryEnabled, "Done can always continue")
        XCTAssertNil(sut.uiState.doneSummary, "Loading, not \"Nothing sends alerts yet.\"")

        await sut.start()

        XCTAssertEqual(sut.uiState.step, .done)
        XCTAssertEqual(setup.performed.map(\.kind), ["device", "repo", "app"], "The developer's defaults were applied")
        XCTAssertEqual(sut.uiState.doneSummary, PushSetupPlan.summary(repositories: 1, apps: 1))
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)

        await sut.primary()

        XCTAssertEqual(sut.uiState.result, .subscribed)
    }

    func testDoneCountsTasksStillRunningAndContinueNeverWaits() throws {
        var state = PushOnboardingUiState(context: PushOnboardingContext(profile: .developer, connected: .both))
        let items = FakePushAlertsSetup.catalog(connected: .both)
        state.step = .done
        state.setupItems = items
        state.selection = PushSetupSelection.defaults(for: .developer, items: items)
        XCTAssertEqual(state.doneSummary, PushSetupPlan.summary(repositories: 1, apps: 1), "Before any task ran: the plan")

        let tasks = PushSetupPlan.tasks(items: items, selection: state.selection)
        state.taskRows = [PushSetupTaskRow(task: tasks[0], state: .done),
                          PushSetupTaskRow(task: tasks[1], state: .active),
                          PushSetupTaskRow(task: tasks[2], state: .failed)]
        state.isApplying = true

        XCTAssertTrue(state.isPrimaryEnabled, "Continue on done never waits for the setup")
        XCTAssertEqual(state.doneSummary, PushSetupPlan.summary(repositories: 1, apps: 0), "Failed tasks never count")

        state.step = .applying
        XCTAssertFalse(state.isPrimaryEnabled, "Applying still waits")
    }
}
