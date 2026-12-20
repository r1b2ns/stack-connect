import SwiftUI
import UserNotifications
import XCTest
@testable import StackConnect

/// The relay's billing pushes about StackConnect Push's own subscription
/// (`sc.kind = "billing"`): "renewal failed" (`DID_FAIL_TO_RENEW`) opens
/// Settings › Push with Apple's manage subscriptions sheet; "subscription
/// ended" (`GRACE_PERIOD_EXPIRED`) opens the subscription flow, or Settings
/// › Push when already subscribed again.
@MainActor
final class PushBillingDeepLinkTests: XCTestCase {

    private let manageURL = "stackconnect://push-subscription/manage"
    private let subscribeURL = "stackconnect://push-subscription/subscribe"

    // MARK: - Payloads (as the relay sends them)

    private func renewalFailedPayload() -> [AnyHashable: Any] {
        [
            "aps": [
                "alert": ["title-loc-key": "StackConnect Push renewal failed",
                          "loc-key": "Apple couldn’t renew your subscription. Check your payment method to keep push alerts and Live Activities."],
                "sound": "default",
                "thread-id": "push-subscription"
            ] as [String: Any],
            "sc": ["v": 1, "kind": "billing", "billing": "DID_FAIL_TO_RENEW", "deepLink": manageURL] as [String: Any]
        ]
    }

    private func subscriptionEndedPayload() -> [AnyHashable: Any] {
        [
            "aps": [
                "alert": ["title-loc-key": "Your StackConnect Push subscription ended",
                          "loc-key": "Push alerts and Live Activities stopped. Subscribe again to turn them back on."],
                "sound": "default",
                "thread-id": "push-subscription"
            ] as [String: Any],
            "sc": ["v": 1, "kind": "billing", "billing": "GRACE_PERIOD_EXPIRED", "deepLink": subscribeURL] as [String: Any]
        ]
    }

    // MARK: - Links

    func testTheBillingLinksRoundTrip() {
        for link in [DeepLink.pushSubscriptionManage, .pushSubscriptionSubscribe] {
            XCTAssertEqual(DeepLink(url: link.url), link, "\(link.url)")
        }
    }

    func testTheBillingURLsAreTheRelays() {
        XCTAssertEqual(DeepLink.pushSubscriptionManage.url.absoluteString, manageURL)
        XCTAssertEqual(DeepLink.pushSubscriptionSubscribe.url.absoluteString, subscribeURL)
        XCTAssertEqual(DeepLink(url: URL(string: manageURL)!), .pushSubscriptionManage)
        XCTAssertEqual(DeepLink(url: URL(string: subscribeURL)!), .pushSubscriptionSubscribe)
    }

    func testUnknownPushSubscriptionLinksAreRejected() {
        for raw in ["stackconnect://push-subscription/x",
                    "stackconnect://push-subscription",
                    "stackconnect://push-subscription/manage/extra",
                    "other://push-subscription/manage"] {
            XCTAssertNil(DeepLink(url: URL(string: raw)!), raw)
        }
    }

    func testOpeningsFromTheBillingLinksAreTrackedByKind() {
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.pushSubscriptionManage.url), .pushSubscriptionManage)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.pushSubscriptionSubscribe.url), .pushSubscriptionSubscribe)
        XCTAssertEqual(AnalyticsDeepLinkDestination.pushSubscriptionManage.rawValue, "push_subscription_manage")
        XCTAssertEqual(AnalyticsDeepLinkDestination.pushSubscriptionSubscribe.rawValue, "push_subscription_subscribe")
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: URL(string: "stackconnect://push-subscription/x")!), .unknown)
    }

    // MARK: - Tap

    func testTappingABillingPushOpensItsLink() {
        let noHook: (String) -> URL? = { _ in
            XCTFail("A billing push names no hook")
            return nil
        }
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: renewalFailedPayload(), actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                          appStoreHookLink: noHook, revenueHookLink: noHook),
                       .open(URL(string: manageURL)!))
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: subscriptionEndedPayload(), actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                          appStoreHookLink: noHook, revenueHookLink: noHook),
                       .open(URL(string: subscribeURL)!))
    }

    func testDismissingABillingPushDoesNothing() {
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: renewalFailedPayload(), actionIdentifier: UNNotificationDismissActionIdentifier),
                       .none)
    }

    func testTheBillingPayloadIsReadAsBilling() {
        let payload = CodeHostAlertPayload(userInfo: renewalFailedPayload())
        XCTAssertEqual(payload?.kind, PushBillingAlertCopy.kind)
        XCTAssertEqual(payload?.deepLink, URL(string: manageURL))
        XCTAssertNil(payload?.approval)
    }

    // MARK: - Notification Service Extension

    /// The extension rewrites App Store Connect and revenue pushes only: a
    /// billing push matches none of them, so it is delivered as the relay
    /// sent it (its `loc-key` text, its deep link).
    func testTheNotificationServiceExtensionPassesBillingPushesThrough() {
        for userInfo in [renewalFailedPayload(), subscriptionEndedPayload()] {
            XCTAssertNil(GooglePlayRevenueAlertPayload(userInfo: userInfo))
            XCTAssertNil(AppStoreRevenueAlertPayload(userInfo: userInfo))
            XCTAssertNil(AppStoreAlertPayload(userInfo: userInfo))
        }
    }

    // MARK: - Alert copy

    /// The keys iOS looks up (`title-loc-key` / `loc-key`): the English
    /// text, verbatim, curly apostrophe included.
    func testTheAlertCopyIsTheRelaysKeys() {
        XCTAssertEqual(PushBillingAlertCopy.renewalFailedTitle, "StackConnect Push renewal failed")
        XCTAssertEqual(PushBillingAlertCopy.renewalFailedBody,
                       "Apple couldn\u{2019}t renew your subscription. Check your payment method to keep push alerts and Live Activities.")
        XCTAssertEqual(PushBillingAlertCopy.subscriptionEndedTitle, "Your StackConnect Push subscription ended")
        XCTAssertEqual(PushBillingAlertCopy.subscriptionEndedBody,
                       "Push alerts and Live Activities stopped. Subscribe again to turn them back on.")
    }

    // MARK: - Handler

    func testTheManageLinkOpensPushSettingsAndRequestsTheSheetOnce() {
        let navigator = BillingRecordingNavigator()
        let router = PushSubscriptionManageRouter()
        let handler = HomeDeepLinkHandler(navigator: navigator, storage: MockPersistentStorable(),
                                          featureFlags: .testing([:]), manageRouter: router)

        handler.handle(URL(string: manageURL)!)

        XCTAssertEqual(navigator.calls, [.pushSettings])
        XCTAssertTrue(router.isPending)
        XCTAssertTrue(router.consume(), "Settings › Push presents the sheet")
        XCTAssertFalse(router.consume(), "Once per link")
        XCTAssertFalse(router.isPending)
    }

    func testTheSubscribeLinkAsksForTheSubscription() async {
        let navigator = BillingRecordingNavigator()
        let router = PushSubscriptionManageRouter()
        let opened = expectation(description: "subscription asked")
        navigator.onSubscription = { opened.fulfill() }
        let handler = HomeDeepLinkHandler(navigator: navigator, storage: MockPersistentStorable(),
                                          featureFlags: .testing([:]), manageRouter: router)

        handler.handle(URL(string: subscribeURL)!)
        await fulfillment(of: [opened], timeout: 2)

        XCTAssertEqual(navigator.calls, [.subscription])
        XCTAssertFalse(router.isPending, "No manage sheet for the subscribe link")
    }

    // MARK: - Manage sheet

    func testTheManageSheetIsPresentedFromTheLinkWithoutATrackedTap() {
        let analytics = MockAnalyticsTracker()
        let sut = PushSettingsHubViewModel(storage: MockPersistentStorable(), service: MockCIPushSubscriptionService(),
                                           appStorePush: MockAppStorePushService(), revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                           relay: MockPushRelayClient(), analytics: analytics,
                                           notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                           permission: FakePushNotificationPermission(),
                                           subscriptionStatus: FakePushSubscriptionStatusReader())

        sut.presentManageSubscriptionFromLink()

        XCTAssertTrue(sut.uiState.isManageSubscriptionPresented)
        XCTAssertTrue(analytics.taps(of: .pushSubscriptionManage).isEmpty, "Not a tap: the open is tracked as app_opened_from")
    }

    func testTheRouterHasNothingToPresentUntilRequested() {
        let router = PushSubscriptionManageRouter()
        XCTAssertFalse(router.isPending)
        XCTAssertFalse(router.consume())
        router.request()
        router.request()
        XCTAssertTrue(router.consume())
        XCTAssertFalse(router.consume(), "Two taps before the screen showed: one sheet")
    }

    // MARK: - Home stack (iPhone)

    private func makeHome(subscribed: Bool, gated: Bool = true) -> (HomeCoordinator, StubPushFeatureGate) {
        let gate = StubPushFeatureGate(isSubscribed: subscribed, isGated: gated)
        return (HomeCoordinator(pushGate: gate), gate)
    }

    func testPushSettingsOpensPastTheGate() {
        let (sut, gate) = makeHome(subscribed: false)
        sut.navigateToAccountsList()

        sut.showPushSettings()

        XCTAssertEqual(sut.path.count, 1, "Settings › Push alone, on a fresh stack")
        XCTAssertNil(sut.pushSubscriptionFlow, "Never the flow: managing the payment is the point")
        XCTAssertEqual(gate.subscriptionReads, 0, "The gate isn't asked")
    }

    func testSubscribeWithoutASubscriptionPresentsTheFlowFromItsFirstPage() async {
        let (sut, gate) = makeHome(subscribed: false)
        sut.navigateToAccountsList()

        await sut.showPushSubscription()

        XCTAssertEqual(sut.pushSubscriptionFlow?.startStep, PushOnboardingStep.first)
        XCTAssertEqual(sut.pushSubscriptionFlow?.context.origin, .pushSettings)
        XCTAssertEqual(gate.contextOrigins, [.pushSettings])
        XCTAssertEqual(sut.path.count, 1, "Over the stack as it was")
        XCTAssertNil(sut.pendingPushDestination, "Nothing opens once the flow ends")
    }

    func testSubscribeWithAnActiveSubscriptionOpensPushSettingsInstead() async {
        let (sut, _) = makeHome(subscribed: true)

        await sut.showPushSubscription()

        XCTAssertNil(sut.pushSubscriptionFlow, "Nothing to buy")
        XCTAssertEqual(sut.path.count, 1, "Settings › Push")
    }

    func testSubscribeBeforeThePushPagesOpensPushSettings() async {
        let (sut, _) = makeHome(subscribed: false, gated: false)

        await sut.showPushSubscription()

        XCTAssertNil(sut.pushSubscriptionFlow)
        XCTAssertEqual(sut.path.count, 1)
    }

    func testSubscribeWhileTheFlowShowsKeepsIt() async {
        let (sut, gate) = makeHome(subscribed: false)
        await sut.showPushSubscription()
        let first = sut.pushSubscriptionFlow

        await sut.showPushSubscription()

        XCTAssertEqual(sut.pushSubscriptionFlow, first)
        XCTAssertEqual(gate.subscriptionReads, 1)
    }

    func testFlowEndingSubscribedFromTheBillingPushOpensNothing() async {
        let (sut, _) = makeHome(subscribed: false)
        await sut.showPushSubscription()

        sut.pushSubscriptionFlowDidFinish(.subscribed)

        XCTAssertNil(sut.pushSubscriptionFlow)
        XCTAssertTrue(sut.path.isEmpty)
    }

    // MARK: - Tab bar (iPhone)

    private func makeTabs(subscribed: Bool) -> RootTabCoordinator {
        let gate = StubPushFeatureGate(isSubscribed: subscribed)
        return RootTabCoordinator(accountsCoordinator: HomeCoordinator(pushGate: gate),
                                  projectsCoordinator: HomeCoordinator(pushGate: gate),
                                  authenticatorCoordinator: HomeCoordinator(pushGate: gate),
                                  settingsCoordinator: HomeCoordinator(pushGate: gate),
                                  analytics: MockAnalyticsTracker())
    }

    func testTabsOpenPushSettingsOnTheSettingsStack() {
        let sut = makeTabs(subscribed: false)
        sut.accountsCoordinator.navigateToAccountsList()

        sut.showPushSettings()

        XCTAssertEqual(sut.selection, .settings)
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1, "Now keeps its stack")
        XCTAssertNil(sut.settingsCoordinator.pushSubscriptionFlow)
    }

    func testTabsPresentTheFlowOverNowWithoutASubscription() async {
        let sut = makeTabs(subscribed: false)
        sut.select(.settings)

        await sut.showPushSubscription()

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertNotNil(sut.accountsCoordinator.pushSubscriptionFlow)
        XCTAssertEqual(sut.accountsCoordinator.pushSubscriptionFlow?.startStep, PushOnboardingStep.first)
        XCTAssertTrue(sut.settingsCoordinator.path.isEmpty)
    }

    func testTabsOpenPushSettingsWhenSubscribed() async {
        let sut = makeTabs(subscribed: true)

        await sut.showPushSubscription()

        XCTAssertEqual(sut.selection, .settings)
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1)
        XCTAssertNil(sut.accountsCoordinator.pushSubscriptionFlow)
    }

    // MARK: - Split view (iPad)

    func testSplitViewOpensPushSettingsAsTheDetailRootOfSettings() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker(), pushGate: StubPushFeatureGate(isSubscribed: false))

        sut.showPushSettings()

        XCTAssertEqual(sut.selection, .settings)
        XCTAssertEqual(sut.detailRoute, .pushSettings)
        XCTAssertTrue(sut.detailCoordinator.path.isEmpty)
        XCTAssertNil(sut.detailCoordinator.pushSubscriptionFlow)
    }

    func testSplitViewPresentsTheFlowOverTheDetailColumnWithoutASubscription() async {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker(), pushGate: StubPushFeatureGate(isSubscribed: false))

        await sut.showPushSubscription()

        XCTAssertEqual(sut.selection, .dashboard, "Left as it was underneath")
        XCTAssertEqual(sut.detailCoordinator.pushSubscriptionFlow?.startStep, PushOnboardingStep.first)
        XCTAssertNil(sut.detailRoute)
    }

    func testSplitViewOpensPushSettingsWhenSubscribed() async {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker(), pushGate: StubPushFeatureGate(isSubscribed: true))

        await sut.showPushSubscription()

        XCTAssertEqual(sut.selection, .settings)
        XCTAssertEqual(sut.detailRoute, .pushSettings)
        XCTAssertNil(sut.detailCoordinator.pushSubscriptionFlow)
    }
}

/// Records the billing links' calls on the root on screen.
@MainActor
private final class BillingRecordingNavigator: HomeRootNavigating {
    enum Call: Equatable { case home, other, pushSettings, subscription }

    private(set) var calls: [Call] = []
    var onSubscription: (() -> Void)?

    func showHome() { calls.append(.home) }
    func showAllReviews() { calls.append(.other) }
    func showNetworkAudit() { calls.append(.other) }
    func show(_ route: HomeRoute) { calls.append(.other) }
    func showAccount(_ account: AccountModel, section: RootAccountSection, routes: [HomeRoute]) { calls.append(.other) }
    func showPushSettings() { calls.append(.pushSettings) }
    func showPushSubscription() async {
        calls.append(.subscription)
        onSubscription?()
    }
}
