import SwiftUI

/// The push pages are driven by their ViewModel (a step engine, like the
/// onboarding's): there is no route to push. The coordinator owns the way
/// out, so the onboarding only hands over what ending means (the app lock
/// step, then the Home).
@MainActor
final class PushOnboardingCoordinator: ObservableObject {

    private let onFinish: (PushOnboardingResult) -> Void
    private var didFinish = false

    init(onFinish: @escaping (PushOnboardingResult) -> Void) {
        self.onFinish = onFinish
    }

    /// The push pages ended (subscribed, Not now or Later). Once.
    func finish(_ result: PushOnboardingResult) {
        guard !didFinish else { return }
        didFinish = true
        onFinish(result)
    }
}
