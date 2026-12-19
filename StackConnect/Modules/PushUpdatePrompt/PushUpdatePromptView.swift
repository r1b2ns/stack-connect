import SwiftUI
import UIKit

// MARK: - Factory

@MainActor
struct PushUpdatePromptViewFactory {
    /// The live prompt, or the DEBUG fake data mode's (only with
    /// `-StackFakePushUpdatePrompt YES`; no subscription unless
    /// `-StackFakePushSubscribed YES`; shown on every launch).
    static func makeViewModel() -> PushUpdatePromptViewModel {
        #if DEBUG
        if let scenario = FakePushOnboardingScenario.current {
            return PushUpdatePromptViewModel(
                isEnabled: scenario.showsUpdatePrompt,
                hasCompletedOnboarding: { true },
                store: InMemoryPushUpdatePromptStore(),
                gate: PushSubscriptionGate(entitlement: scenario.dependencies().purchasing, storage: SwiftDataStorable.shared)
            )
        }
        #endif
        return PushUpdatePromptViewModel(
            isEnabled: true,
            hasCompletedOnboarding: { UserDefaults.standard.bool(forKey: StackConnectApp.hasSeenWelcomeKey) },
            store: PushUpdatePromptPreferences(),
            gate: PushSubscriptionGate.live()
        )
    }
}

// MARK: - Scene probe

/// Whether any window of the foreground scene presents a sheet or cover.
@MainActor
enum ScenePresentationProbe {
    static var isPresenting: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .contains { !$0.isHidden && $0.rootViewController?.presentedViewController != nil }
    }
}
