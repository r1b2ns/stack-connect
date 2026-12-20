#if DEBUG
import Foundation

/// The push pages in the DEBUG fake data mode (`-StackFakeData YES`): every
/// step, profile and accounts variant reachable from launch arguments, with
/// scripted purchases and permission (no App Store, no prompt). Only with the fake data mode itself.
///
/// - `-StackFakePushOnboarding YES`: show the push pages at launch, on
///   their own (closing them shows the app).
/// - `-StackFakeShowOnboarding YES`: show the whole onboarding at launch
///   (the push pages need iOS 17.2+ and at least one account: the fake
///   store has them).
/// - `-StackFakePushProfile developer|support|marketing|manager|admin|other`
///   (default `developer`).
/// - `-StackFakePushConnected stores|code|both`: what the accounts cover,
///   for Other's example (default `both`).
/// - `-StackFakePushStep live|alerts|privacy|permission|paywall|configure`:
///   the first step shown (default `live`).
/// - `-StackFakePushTrial NO`: the Apple ID already used its trial ("Subscribe").
/// - `-StackFakePushSubscribed YES`: a code was redeemed before ("Already
///   subscribed"); also makes a subscriber for the tip prompts
///   (`supporterReaders()`).
/// - `-StackFakePushPurchase success|cancelled|pending|failed` (default `success`).
/// - `-StackFakePushRedeem redeemed|cancelled|failed` (default `redeemed`).
/// - `-StackFakePushRestore restored|none|failed` (default `none`).
/// - `-StackFakePushPermission allow|deny|authorized|denied` (default
///   `allow`): `allow`/`deny` answer the prompt of the permission page
///   (shown before the paywall); `authorized` means notifications were
///   allowed before (the page is skipped), `denied` refused before (the
///   page shows its notifications-off banner, no prompt).
/// - `-StackFakePushSettingsPaywall YES`: the push settings gate finds no
///   subscription, so opening a push settings screen shows the subscription
///   flow first (default: subscribed there, so the screens open as usual).
/// - `-StackFakePushUpdatePrompt YES`: the prompt over the Home after an
///   update shows (default: never in the fake data mode).
/// - `-StackFakePushDelay <milliseconds>`: each purchase waits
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
    static let delayArgumentKey = "StackFakePushDelay"
    static let settingsPaywallArgumentKey = "StackFakePushSettingsPaywall"
    static let updatePromptArgumentKey = "StackFakePushUpdatePrompt"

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
    /// The notification setting before the pages ask (`authorized`/`denied`).
    var notificationStatus: PushNotificationAuthorization = .notDetermined
    var delay: Duration = .milliseconds(700)
    var showsSettingsPaywall = false
    var showsUpdatePrompt = false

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
        switch value(Self.permissionArgumentKey)?.lowercased() {
        case "deny":
            allowsNotifications = false
        case "authorized":
            notificationStatus = .authorized
        case "denied":
            allowsNotifications = false
            notificationStatus = .denied
        default:
            break
        }
        showsSettingsPaywall = flag(Self.settingsPaywallArgumentKey) ?? false
        showsUpdatePrompt = flag(Self.updatePromptArgumentKey) ?? false
        if let milliseconds = value(Self.delayArgumentKey).flatMap(Int.init), milliseconds >= 0 {
            delay = .milliseconds(milliseconds)
        }
    }

    /// What the standalone push pages are told.
    var context: PushOnboardingContext {
        PushOnboardingContext(profile: profile, connected: connected)
    }

    /// What the push settings gate reads the subscription from: subscribed
    /// unless `-StackFakePushSettingsPaywall YES`.
    func settingsEntitlementReader() -> any PushEntitlementReading {
        FakePushSubscriptionPurchasing(entitlement: showsSettingsPaywall ? nil : FakePushSubscriptionPurchasing.redeemedCodeEntitlement())
    }

    /// The subscription groups the tip prompts check
    /// (`ActiveSubscriptionsMonitor`): a subscriber with
    /// `-StackFakePushSubscribed YES`, none otherwise. The tip card is off in
    /// the fake data mode anyway unless `-TipJarCardForce YES`, which wins
    /// over a subscription.
    func supporterReaders() -> [any ActiveSubscriptionReading] {
        [PushActiveSubscriptionReader(entitlement: FakePushSubscriptionPurchasing(
            entitlement: isSubscribed ? FakePushSubscriptionPurchasing.redeemedCodeEntitlement() : nil))]
    }

    /// Settings › Push's "Subscription" section: an active Yearly free
    /// trial, so the section has content.
    func settingsSubscriptionStatusReader() -> any PushSubscriptionStatusReading {
        FakePushSubscriptionStatusReader.yearlyTrial()
    }

    /// Settings › Push's Restore Purchases (shown only without a
    /// subscription): `-StackFakePushRestore`.
    func settingsRestorer() -> any PushPurchaseRestoring {
        FakePushSubscriptionPurchasing(restoreResult: restore, delay: delay)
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
            permission: FakePushNotificationPermission(allows: allowsNotifications, status: notificationStatus),
            analytics: AnalyticsService.shared,
            subscriptions: ActiveSubscriptionsMonitor.shared
        )
    }
}
#endif
