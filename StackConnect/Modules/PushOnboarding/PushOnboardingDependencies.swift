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
    var setup: any PushAlertsSetting
    var analytics: AnalyticsTracking

    static func live() -> PushOnboardingDependencies {
        PushOnboardingDependencies(
            purchasing: StoreKitPushSubscriptionPurchasing(),
            entitlementReporter: PushEntitlementReportingStub(),
            permission: LivePushNotificationPermission(),
            setup: LivePushAlertsSetup(),
            analytics: AnalyticsService.shared
        )
    }

}
