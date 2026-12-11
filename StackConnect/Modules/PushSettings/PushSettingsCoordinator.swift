import SwiftUI
import UIKit

/// Settings › Push is pushed on the Settings stack (`HomeRoute.pushSettings`
/// through `HomeCoordinator`); this coordinator only owns what leaves the
/// screen: iOS Settings (to allow Live Activities) and the pasteboard.
@MainActor
final class PushSettingsCoordinator: ObservableObject {

    /// The app's page in iOS Settings, where Live Activities are allowed.
    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// DEBUG builds: the owner id, to add it to the relay's allowlist.
    func copyToPasteboard(_ text: String) {
        UIPasteboard.general.string = text
    }
}
