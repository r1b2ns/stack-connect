import SwiftUI

/// The onboarding's steps are driven by its ViewModel (a step engine, like
/// the account wizard's): there is no route to push. The coordinator owns
/// what is presented over the steps (the existing account wizard) and the
/// way out, so the app only hands over what finishing means.
@MainActor
final class OnboardingFlowCoordinator: ObservableObject {

    /// The account wizard, preset to the provider picked in a connect loop.
    @Published var wizardEntry: AccountWizardEntry?

    private let onFinish: () -> Void

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }

    func presentWizard(_ entry: AccountWizardEntry) {
        wizardEntry = entry
    }

    /// Cancel, or "View in List" on the wizard's done screen.
    func dismissWizard() {
        wizardEntry = nil
    }

    /// The onboarding ended (finished or skipped): the app marks it done and
    /// shows the Home.
    func finish() {
        onFinish()
    }
}
