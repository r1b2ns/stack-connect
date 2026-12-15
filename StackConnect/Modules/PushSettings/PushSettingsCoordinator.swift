import SwiftUI
import UIKit

/// Settings › Push is pushed on the Settings stack (`HomeRoute.pushSettings`
/// through `HomeCoordinator`); this coordinator only owns what leaves the
/// screen: iOS Settings (to allow Live Activities) and the pasteboard.
@MainActor
final class PushSettingsCoordinator: ObservableObject, SystemSettingsOpening {

    private let systemSettings: SystemSettingsOpening

    init(systemSettings: SystemSettingsOpening = SystemSettingsOpener()) {
        self.systemSettings = systemSettings
    }

    /// The app's page in iOS Settings, where Live Activities are allowed.
    func openSystemSettings() {
        systemSettings.openSystemSettings()
    }

    /// DEBUG builds: the owner id, to add it to the relay's allowlist.
    func copyToPasteboard(_ text: String) {
        UIPasteboard.general.string = text
    }
}
