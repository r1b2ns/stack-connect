import Foundation
import StackProtocols

// MARK: - Step

/// One screen of the onboarding's StackConnect Push pages (prototype
/// `push/Main.dc.html`), in order: three pages that explain push, the
/// notification permission (skipped when notifications are allowed
/// already), the subscription (or "Already subscribed") and the choice of
/// alerts (Settings › Push's rows and screens).
///
/// The permission comes before the paywall: the device registers with the
/// push service only once notifications are allowed
/// (`PushAlertTokenController`), and the subscription, its entitlement and
/// the alerts need that registered device. People who don't subscribe are
/// asked once too.
enum PushOnboardingStep: String, CaseIterable, Hashable, Sendable {
    /// 1 of 3: the lock-screen example picked by the profile.
    case live
    /// 2 of 3: the alerts, ordered by the profile.
    case alerts
    /// 3 of 3: what the push service gets and never gets.
    case privacy
    /// The iOS notification prompt, before the paywall. Skipped when
    /// notifications are allowed already; a refusal never blocks the
    /// paywall.
    case permission
    /// The offer, or "Already subscribed" when an entitlement exists.
    case paywall
    /// Settings › Push inside the pages: its rows open the same screens,
    /// which turn alerts on at once; Done ends the pages subscribed.
    case configure

    /// The flow's first page: every entry (the onboarding, Settings › Push's
    /// gate, the prompt after an update) starts here, never on the paywall.
    static let first: PushOnboardingStep = .live

    /// The pages that fill the progress dots, in order. The permission page
    /// (between privacy and the paywall, when shown) fills the same dots as
    /// the paywall, so the count is right whether it shows or not.
    static let introOrder: [PushOnboardingStep] = [.live, .alerts, .privacy, .paywall]
    /// The progress dots of the header.
    static let dotCount = 4

    /// 1-based page of the three intro pages; `nil` past them.
    var introPage: Int? {
        switch self {
        case .live:    return 1
        case .alerts:  return 2
        case .privacy: return 3
        default:       return nil
        }
    }

    /// How many header dots are filled: dot `k` is filled when
    /// `k <= max(i, permission ? 3 : -1)`, `i` being the step's index in
    /// `introOrder` (-1 past it). So the intro pages fill one more each,
    /// permission and the paywall fill all four, and configure shows every
    /// dot grey.
    var filledDots: Int {
        let index = Self.introOrder.firstIndex(of: self) ?? -1
        let floor = self == .permission ? Self.dotCount - 1 : -1
        return max(index, floor) + 1
    }

    /// The page the progress dots announce to VoiceOver: the filled dots, or
    /// the last page on configure (no dot filled there).
    var progressPage: Int { filledDots == 0 ? Self.dotCount : filledDots }

    /// The step Back returns to: the alerts, privacy, permission and
    /// paywall pages have one (no way back past the purchase). The paywall
    /// goes back to privacy, past the permission page already answered.
    var previous: PushOnboardingStep? {
        switch self {
        case .alerts:              return .live
        case .privacy:             return .alerts
        case .permission, .paywall: return .privacy
        case .live, .configure:    return nil
        }
    }

    var analyticsScreen: AnalyticsScreen {
        switch self {
        case .live, .alerts, .privacy: return .onboardingPush
        case .paywall:                 return .onboardingPushPaywall
        case .permission:              return .onboardingPushPermission
        case .configure:               return .onboardingPushConfigure
        }
    }

    /// `accessibilityIdentifier` of the step's content.
    var accessibilityIdentifier: String { "pushOnboarding.step.\(rawValue)" }
}

// MARK: - Accounts connected

/// What the accounts connected in the onboarding cover: the Other profile's
/// example follows it (no role to go by). Raw values are launch arguments
/// of the fake data mode: never change them.
enum PushConnectedAccounts: String, CaseIterable, Hashable, Sendable {
    /// Stores only (App Store Connect, Google Play), or nothing at all.
    case stores
    /// Code hosts only.
    case code
    /// Stores and code hosts.
    case both

    /// From the provider of every stored account. Analytics (Firebase)
    /// counts as neither: with nothing else it is `stores`.
    static func from(_ providers: [ProviderType]) -> PushConnectedAccounts {
        let categories = Set(providers.map(\.category))
        let hasStores = categories.contains(.stores)
        let hasCode = categories.contains(.code)
        switch (hasStores, hasCode) {
        case (true, true):  return .both
        case (false, true): return .code
        default:            return .stores
        }
    }
}

// MARK: - Context

/// Where the push pages were opened from. Every origin but the onboarding
/// shows Close at the top (the user can leave at any page) and reports
/// itself as the paywall's `source`.
enum PushOnboardingOrigin: String, Equatable, Sendable {
    /// The first-launch onboarding (no Close: it goes on to the app lock).
    case onboarding
    /// A push settings screen opened without a subscription (Settings ›
    /// Push, an account's Push Notifications, the Revenue gate): the gate
    /// (`HomeCoordinator.openPushDestination`).
    case pushSettings = "push_settings"
    /// Over the Home, once, for people who completed the onboarding before
    /// the push pages existed (`PushUpdatePromptViewModel`).
    case update
    /// "See Plans" on the `pushPlan` support sheet (`SupportSheetCoordinator`).
    case supportSheet = "support_sheet"

    /// Close at the top of every page.
    var canClose: Bool { self != .onboarding }
}

/// What the onboarding hands over to the push pages.
struct PushOnboardingContext: Equatable, Sendable {
    /// The onboarding profile; `.other` when it was skipped.
    var profile: OnboardingProfile
    var connected: PushConnectedAccounts
    /// Reported as the paywall's `source` when not the onboarding.
    var origin: PushOnboardingOrigin

    init(profile: OnboardingProfile?, connected: PushConnectedAccounts,
         origin: PushOnboardingOrigin = .onboarding) {
        self.profile = profile ?? .other
        self.connected = connected
        self.origin = origin
    }
}

// MARK: - Result

/// How the push pages ended (`onboarding_completed push=`).
enum PushOnboardingResult: String, Equatable, Sendable {
    /// Subscribed (or already was): Done on "Choose what sends alerts", or
    /// Close after subscribing.
    case subscribed
    /// "Not now" on the paywall, or Close before subscribing.
    case declined
    /// The pages were not offered (flag OFF, iOS before 17.2, no account).
    case skipped
}

// MARK: - Availability

/// Whether the device can show the push pages: Live Activities over push
/// (push-to-start) need iOS 17.2.
enum PushOnboardingAvailability {
    static var isSupportedOS: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 17, minorVersion: 2, patchVersion: 0))
    }
}
