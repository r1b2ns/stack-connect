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

extension View {
    /// The push prompt after an update, full screen over the root.
    /// `isSuppressed`: the onboarding, release notes or another root cover
    /// shows. The app lock and any sheet or cover already presented also
    /// hold it back.
    func pushUpdatePrompt(isSuppressed: Bool) -> some View {
        modifier(PushUpdatePromptModifier(isSuppressed: isSuppressed))
    }
}

// MARK: - Presentation

private struct PushUpdatePromptModifier: ViewModifier {
    let isSuppressed: Bool

    @StateObject private var viewModel = PushUpdatePromptViewFactory.makeViewModel()
    @StateObject private var coordinator = PushUpdatePromptCoordinator()
    @ObservedObject private var appLock = AppLockController.shared
    @Environment(\.scenePhase) private var scenePhase

    private struct Trigger: Equatable {
        let isSuppressed: Bool
        let isLocked: Bool
        let isActive: Bool
    }

    func body(content: Content) -> some View {
        content
            .task(id: Trigger(isSuppressed: isSuppressed, isLocked: appLock.isLocked, isActive: scenePhase == .active)) {
                guard !isSuppressed, !appLock.isLocked, scenePhase == .active else { return }
                // Lets a sheet that just closed (release notes, the
                // onboarding) finish leaving first.
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                await viewModel.evaluate(isBlocked: { isBlocked() }, via: coordinator)
            }
            .fullScreenCover(item: $coordinator.flow) { request in
                PushOnboardingViewFactory.build(context: request.context, startStep: request.startStep) { result in
                    coordinator.dismiss()
                    viewModel.flowDidFinish(result)
                }
            }
    }

    private func isBlocked() -> Bool {
        isSuppressed || appLock.isLocked || ScenePresentationProbe.isPresenting
    }
}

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
