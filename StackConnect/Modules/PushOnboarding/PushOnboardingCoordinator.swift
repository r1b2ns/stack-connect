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

/// "Choose what sends alerts": Settings › Push's rows inside the
/// subscription flow. Its own stack in the full-screen cover, so a row
/// pushes the same screen as Settings › Push (Back returns to the rows)
/// without the push settings gate (the user is subscribed here) and without
/// touching the Home stack under the cover.
@MainActor
final class PushOnboardingConfigureCoordinator: ObservableObject, PushSettingsHubNavigating {

    @Published var path: [PushSettingsHubDestination] = []

    private let systemSettings: SystemSettingsOpening

    init(systemSettings: SystemSettingsOpening = SystemSettingsOpener()) {
        self.systemSettings = systemSettings
    }

    /// Pushed at once on the flow's own stack: no gate.
    @discardableResult
    func openPushSettingsDestination(_ destination: PushSettingsHubDestination) -> Task<Void, Never>? {
        path.append(destination)
        return nil
    }

    func openSystemSettings() {
        systemSettings.openSystemSettings()
    }

    func openNotificationSettings() {
        systemSettings.openNotificationSettings()
    }
}
