import SwiftUI
import UIKit

/// Settings › Push is pushed on the Settings stack (`HomeRoute.pushSettings`
/// through `HomeCoordinator`); this coordinator only owns what leaves the
/// screen: iOS Settings (to allow Live Activities), the pasteboard and the
/// account wizard of the no-account empty state, presented full screen over
/// the screen like on the accounts list (`AccountsListCoordinator`).
@MainActor
final class PushSettingsCoordinator: ObservableObject, SystemSettingsOpening {

    /// The account wizard presented over the screen, if any: the empty
    /// state's "Connect … Account", on the screen's provider.
    @Published var wizardEntry: AccountWizardEntry?
    /// The StackConnect Push subscription flow presented over the screen, if
    /// any: the status section's "See plans" (no subscription).
    @Published var subscriptionFlow: PushSubscriptionFlowRequest?

    private let systemSettings: SystemSettingsOpening

    init(systemSettings: SystemSettingsOpening = SystemSettingsOpener()) {
        self.systemSettings = systemSettings
    }

    /// The app's page in iOS Settings, where Live Activities are allowed.
    func openSystemSettings() {
        systemSettings.openSystemSettings()
    }

    /// Opens the account wizard at `entry` (the ViewModel picks it).
    func presentWizard(_ entry: AccountWizardEntry) {
        wizardEntry = entry
    }

    func dismissWizard() {
        wizardEntry = nil
    }

    /// Opens the subscription flow (the ViewModel builds the request).
    func presentSubscriptionFlow(_ request: PushSubscriptionFlowRequest) {
        subscriptionFlow = request
    }

    func dismissSubscriptionFlow() {
        subscriptionFlow = nil
    }

    /// DEBUG builds: the owner id, to add it to the relay's allowlist.
    func copyToPasteboard(_ text: String) {
        UIPasteboard.general.string = text
    }
}
