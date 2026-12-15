#if DEBUG
import Foundation

/// The push pages in the DEBUG fake data mode (`-StackFakeData YES`): every
/// step, profile and accounts variant reachable from launch arguments, with
/// scripted purchases, permission and setup (no App Store, no prompt, no
/// push service). Only with the fake data mode itself.
///
/// - `-StackFakePushOnboarding YES`: show the push pages at launch, on
///   their own (closing them shows the app).
/// - `-StackFakeShowOnboarding YES`: show the whole onboarding at launch
///   (the push pages need `-featureFlag.pushOnboarding YES` too, and at
///   least one account: the fake store has them).
/// - `-StackFakePushProfile developer|support|marketing|manager|admin|other`
///   (default `developer`).
/// - `-StackFakePushConnected stores|code|both`: what the accounts cover,
///   for Other's example and the setup's items (default `both`).
/// - `-StackFakePushStep live|alerts|privacy|paywall|permission|configure|applying|done`:
///   the first step shown (default `live`).
/// - `-StackFakePushTrial NO`: the Apple ID already used its trial ("Subscribe").
/// - `-StackFakePushSubscribed YES`: a code was redeemed before ("Already subscribed").
/// - `-StackFakePushPurchase success|cancelled|pending|failed` (default `success`).
/// - `-StackFakePushRedeem redeemed|cancelled|failed` (default `redeemed`).
/// - `-StackFakePushRestore restored|none|failed` (default `none`).
/// - `-StackFakePushPermission allow|deny` (default `allow`).
/// - `-StackFakePushApplyFailures device,repo,app,revenue|all`: those tasks fail.
/// - `-StackFakePushNoProject YES`: no onboarding project ("most recent" wording).
/// - `-StackFakePushDelay <milliseconds>`: each purchase and setup task waits
///   that long (default 700, the prototype's pace; `0` for UI tests).
struct FakePushOnboardingScenario: Equatable, Sendable {

    static let showArgumentKey = "StackFakePushOnboarding"
    static let showOnboardingArgumentKey = "StackFakeShowOnboarding"
    static let profileArgumentKey = "StackFakePushProfile"
    static let connectedArgumentKey = "StackFakePushConnected"
    static let stepArgumentKey = "StackFakePushStep"
    static let trialArgumentKey = "StackFakePushTrial"
    static let subscribedArgumentKey = "StackFakePushSubscribed"
    static let purchaseArgumentKey = "StackFakePushPurchase"
    static let redeemArgumentKey = "StackFakePushRedeem"
    static let restoreArgumentKey = "StackFakePushRestore"
    static let permissionArgumentKey = "StackFakePushPermission"
    static let failuresArgumentKey = "StackFakePushApplyFailures"
    static let noProjectArgumentKey = "StackFakePushNoProject"
    static let delayArgumentKey = "StackFakePushDelay"

    var showsPushOnboarding = false
    var showsOnboarding = false
    var profile: OnboardingProfile = .developer
    var connected: PushConnectedAccounts = .both
    var startStep: PushOnboardingStep = .live
    var isTrialEligible = true
    var isSubscribed = false
    var purchase: FakePushSubscriptionPurchasing.PurchaseResult = .success
    var redeem: FakePushSubscriptionPurchasing.RedeemResult = .redeemed
    var restore: FakePushSubscriptionPurchasing.RestoreResult = .none
    var allowsNotifications = true
    var failingKinds: Set<String> = []
    var hasProject = true
    var delay: Duration = .milliseconds(700)

    /// The scenario this process was launched with; `nil` outside the fake
    /// data mode.
    static let current: FakePushOnboardingScenario? = {
        guard FakeDataMode.current.isEnabled else { return nil }
        return FakePushOnboardingScenario(arguments: ProcessInfo.processInfo.arguments)
    }()

    init() {}

    /// Parses `-Key value` launch arguments (last occurrence wins); unknown
    /// values keep the default.
    init(arguments: [String]) {
        func value(_ key: String) -> String? {
            var result: String?
            for (index, argument) in arguments.enumerated() where argument == "-\(key)" {
                let next = arguments.index(after: index)
                if next < arguments.endIndex { result = arguments[next] }
            }
            return result?.trimmingCharacters(in: .whitespaces)
        }
        func flag(_ key: String) -> Bool? {
            switch value(key)?.lowercased() {
            case "yes", "true", "1": return true
            case "no", "false", "0": return false
            default:                 return nil
            }
        }
        showsPushOnboarding = flag(Self.showArgumentKey) ?? false
        showsOnboarding = flag(Self.showOnboardingArgumentKey) ?? false
        profile = value(Self.profileArgumentKey).flatMap(OnboardingProfile.init(rawValue:)) ?? .developer
        connected = value(Self.connectedArgumentKey).flatMap(PushConnectedAccounts.init(rawValue:)) ?? .both
        startStep = value(Self.stepArgumentKey).flatMap(PushOnboardingStep.init(rawValue:)) ?? .live
        isTrialEligible = flag(Self.trialArgumentKey) ?? true
        isSubscribed = flag(Self.subscribedArgumentKey) ?? false
        purchase = value(Self.purchaseArgumentKey).flatMap(FakePushSubscriptionPurchasing.PurchaseResult.init(rawValue:)) ?? .success
        redeem = value(Self.redeemArgumentKey).flatMap(FakePushSubscriptionPurchasing.RedeemResult.init(rawValue:)) ?? .redeemed
        restore = value(Self.restoreArgumentKey).flatMap(FakePushSubscriptionPurchasing.RestoreResult.init(rawValue:)) ?? .none
        allowsNotifications = value(Self.permissionArgumentKey)?.lowercased() != "deny"
        failingKinds = Set((value(Self.failuresArgumentKey) ?? "").split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces).lowercased()
        }.filter { !$0.isEmpty })
        hasProject = !(flag(Self.noProjectArgumentKey) ?? false)
        if let milliseconds = value(Self.delayArgumentKey).flatMap(Int.init), milliseconds >= 0 {
            delay = .milliseconds(milliseconds)
        }
    }

    /// What the standalone push pages are told.
    var context: PushOnboardingContext {
        PushOnboardingContext(profile: profile, connected: connected,
                              project: hasProject ? PushOnboardingProject(name: "Checkout", items: []) : nil)
    }

    /// The scripted dependencies.
    @MainActor
    func dependencies() -> PushOnboardingDependencies {
        PushOnboardingDependencies(
            purchasing: FakePushSubscriptionPurchasing(
                entitlement: isSubscribed ? FakePushSubscriptionPurchasing.redeemedCodeEntitlement() : nil,
                isTrialEligible: isTrialEligible, purchaseResult: purchase, redeemResult: redeem, restoreResult: restore,
                delay: delay),
            entitlementReporter: PushEntitlementReportingStub(),
            permission: FakePushNotificationPermission(allows: allowsNotifications),
            setup: FakePushAlertsSetup(failingKinds: failingKinds, delay: delay) { context in
                FakePushAlertsSetup.catalog(connected: context.connected, projectName: context.project?.name)
            },
            analytics: AnalyticsService.shared
        )
    }
}
#endif
