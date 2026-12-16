import Foundation

// MARK: - Storage

/// Whether the push prompt after an update was shown on this install.
@MainActor
protocol PushUpdatePromptStoring: AnyObject {
    var hasShown: Bool { get }
    func markShown()
}

/// `UserDefaults`. Not kept by Settings › "Delete All Accounts"
/// (`AppPreferencesWipePolicy`): the reset brings the onboarding back, whose
/// end marks it shown again.
@MainActor
final class PushUpdatePromptPreferences: PushUpdatePromptStoring {
    static let shownKey = "pushUpdatePrompt.shown"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasShown: Bool { defaults.bool(forKey: Self.shownKey) }

    func markShown() {
        defaults.set(true, forKey: Self.shownKey)
    }
}

/// For the DEBUG fake data mode (`-StackFakePushUpdatePrompt YES` shows it on
/// every launch).
@MainActor
final class InMemoryPushUpdatePromptStore: PushUpdatePromptStoring {
    private(set) var hasShown: Bool

    init(hasShown: Bool = false) {
        self.hasShown = hasShown
    }

    func markShown() {
        hasShown = true
    }
}

// MARK: - Protocol

@MainActor
protocol PushUpdatePromptViewModelProtocol: ObservableObject {
    /// Presents the subscription flow (from its first page) once per
    /// install, for someone who completed the onboarding before and has no
    /// subscription, on iOS 17.2+, while nothing else is shown
    /// (`isBlocked`, read again after the subscription is read).
    func evaluate(isBlocked: @escaping () -> Bool, via presenter: PushSubscriptionFlowPresenting) async
    /// Closed, Not now or finished.
    func flowDidFinish(_ result: PushOnboardingResult)
}

// MARK: - Implementation

/// The StackConnect Push pages over the Home, once, for people who had the
/// app before them (a fresh install gets them inside the onboarding, whose
/// end marks this prompt as shown).
@MainActor
final class PushUpdatePromptViewModel: PushUpdatePromptViewModelProtocol {

    private let isEnabled: Bool
    private let hasCompletedOnboarding: () -> Bool
    private let store: PushUpdatePromptStoring
    private let gate: any PushFeatureGating
    private var isEvaluating = false

    /// - Parameters:
    ///   - isEnabled: `false` in the DEBUG fake data mode unless
    ///     `-StackFakePushUpdatePrompt YES` (UI tests never see it).
    ///   - hasCompletedOnboarding: the onboarding (or, before it, the
    ///     welcome screen) was completed (`StackConnectApp.hasSeenWelcomeKey`).
    ///   - gate: the subscription and iOS 17.2 checks of the push settings
    ///     gate, and the flow's context.
    init(isEnabled: Bool, hasCompletedOnboarding: @escaping () -> Bool, store: PushUpdatePromptStoring,
         gate: any PushFeatureGating) {
        self.isEnabled = isEnabled
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.store = store
        self.gate = gate
    }

    func evaluate(isBlocked: @escaping () -> Bool, via presenter: PushSubscriptionFlowPresenting) async {
        guard isEnabled, !isEvaluating, !store.hasShown, gate.isGated, hasCompletedOnboarding(), !isBlocked() else { return }
        isEvaluating = true
        defer { isEvaluating = false }
        guard await !gate.hasSubscription() else { return }
        let context = await gate.flowContext(origin: .update)
        // Something may have opened while the subscription was read.
        guard !store.hasShown, !isBlocked() else { return }
        // Shown as soon as presented: a relaunch mid-flow never shows it again.
        store.markShown()
        Log.print.info("[PushUpdatePrompt] Presenting the push pages over the Home")
        presenter.presentPushSubscription(PushSubscriptionFlowRequest(context: context))
    }

    func flowDidFinish(_ result: PushOnboardingResult) {
        store.markShown()
        Log.print.info("[PushUpdatePrompt] Ended: \(result.rawValue, privacy: .public)")
    }
}
