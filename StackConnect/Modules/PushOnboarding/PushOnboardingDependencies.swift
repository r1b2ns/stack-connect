import Foundation
import StackProtocols

/// What the push pages need from outside, injected as one value: the App
/// Store, the push service's entitlement seam and analytics. The live set
/// (`.live()`) is swapped for scripted fakes in the DEBUG fake data mode
/// (`FakePushOnboardingScenario`) and in unit tests.
@MainActor
struct PushOnboardingDependencies {
    var purchasing: any PushSubscriptionPurchasing
    var entitlementReporter: any PushEntitlementReporting
    var permission: any PushNotificationPermissionRequesting
    var analytics: AnalyticsTracking
    /// Read again after a purchase, a redeemed code or a restore, so the tip
    /// prompts stop for the new subscriber right away. `nil` in unit tests.
    var subscriptions: (any SupporterStatusRefreshing)? = nil
    /// Logs the revenue of a purchase or a redeemed code (GA4), once per
    /// transaction. Nothing by default: the fake data mode and unit tests
    /// that don't look at revenue.
    var revenue: any PushRevenueReporting = NoPushRevenueReporting()
    /// The clock of the pages' step timing (`onboarding_step_exit`).
    var now: () -> Date = Date.init

    static func live() -> PushOnboardingDependencies {
        PushOnboardingDependencies(
            // The purchase carries the push service's owner id (A1); the
            // subscription is reported to it afterwards (A2).
            purchasing: StoreKitPushSubscriptionPurchasing(owner: RelayPushPurchaseOwner()),
            entitlementReporter: RelayPushEntitlementReporter(),
            permission: LivePushNotificationPermission(),
            analytics: AnalyticsService.shared,
            subscriptions: ActiveSubscriptionsMonitor.shared,
            revenue: PushRevenueReporter.shared
        )
    }

    /// The live set, or the fake data mode's scripted one
    /// (`FakePushOnboardingScenario`).
    static func current() -> PushOnboardingDependencies {
        #if DEBUG
        if let scenario = FakePushOnboardingScenario.current {
            return scenario.dependencies()
        }
        #endif
        return live()
    }
}
