import Foundation
import StackProtocols

// MARK: - Step

/// One screen of the onboarding's StackConnect Push pages (prototype
/// `push/Main.dc.html`), in order: three pages that explain push, the
/// subscription (or "Already subscribed"), the notification permission, the
/// choice of alerts, their setup and the confirmation.
enum PushOnboardingStep: String, CaseIterable, Hashable, Sendable {
    /// 1 of 3: the lock-screen example picked by the profile.
    case live
    /// 2 of 3: the alerts, ordered by the profile.
    case alerts
    /// 3 of 3: what the push service gets and never gets.
    case privacy
    /// The offer, or "Already subscribed" when an entitlement exists.
    case paywall
    case permission
    case configure
    case applying
    case done

    /// The pages with Back and the filled progress dots, in order.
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

    /// How many header dots are filled, as the prototype's `dots`: dot `k`
    /// is filled when `k <= max(i, permission or done ? 3 : -1)`, `i` being
    /// the step's index in `introOrder` (-1 past it). So the intro pages
    /// fill one more each, permission and done fill all four, and configure
    /// and applying show every dot grey.
    var filledDots: Int {
        let index = Self.introOrder.firstIndex(of: self) ?? -1
        let floor = (self == .permission || self == .done) ? Self.dotCount - 1 : -1
        return max(index, floor) + 1
    }

    /// The page the progress dots announce to VoiceOver: the filled dots, or
    /// the last page on configure and applying (no dot filled there).
    var progressPage: Int { filledDots == 0 ? Self.dotCount : filledDots }

    /// The step Back returns to: only the alerts, privacy and paywall pages
    /// have one (no way back past the purchase).
    var previous: PushOnboardingStep? {
        guard let index = Self.introOrder.firstIndex(of: self), index > 0 else { return nil }
        return Self.introOrder[index - 1]
    }

    var analyticsScreen: AnalyticsScreen {
        switch self {
        case .live, .alerts, .privacy: return .onboardingPush
        case .paywall:                 return .onboardingPushPaywall
        case .permission:              return .onboardingPushPermission
        case .configure:               return .onboardingPushConfigure
        case .applying:                return .onboardingPushApplying
        case .done:                    return .onboardingPushDone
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

/// What the onboarding hands over to the push pages.
struct PushOnboardingContext: Equatable, Sendable {
    /// The onboarding profile; `.other` when it was skipped.
    var profile: OnboardingProfile
    var connected: PushConnectedAccounts
    /// The project created in the onboarding (the last one), whose items
    /// "Choose what sends alerts" offers first.
    var project: PushOnboardingProject?

    init(profile: OnboardingProfile?, connected: PushConnectedAccounts, project: PushOnboardingProject? = nil) {
        self.profile = profile ?? .other
        self.connected = connected
        self.project = project
    }
}

/// A project created in the onboarding.
struct PushOnboardingProject: Equatable, Sendable {
    let name: String
    let items: [StackProjectItem]
}

// MARK: - Result

/// How the push pages ended (`onboarding_completed push=`).
enum PushOnboardingResult: String, Equatable, Sendable {
    /// Subscribed (or already was), with alerts set up or "Later".
    case subscribed
    /// "Not now" on the paywall.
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
