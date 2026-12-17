import UIKit

/// Opens StackConnect's own page in the iOS Settings app (language,
/// notifications, Live Activities, camera and other permissions).
/// Leaving the app is navigation: coordinators conform by delegating to a
/// `SystemSettingsOpener`, so ViewModels can ask for it without knowing the
/// concrete coordinator.
protocol SystemSettingsOpening {
    @MainActor func openSystemSettings()
    /// StackConnect's notification settings in iOS Settings.
    @MainActor func openNotificationSettings()
}

extension SystemSettingsOpening {
    /// The app's page: its Notifications row is one tap away. Conformers
    /// that can land on the notification settings directly override it.
    @MainActor func openNotificationSettings() {
        openSystemSettings()
    }
}

/// The single place that builds `UIApplication.openSettingsURLString`.
/// The URL opener is injected so tests can check the URL without leaving
/// the app.
struct SystemSettingsOpener: SystemSettingsOpening {

    /// The app's page in iOS Settings.
    static var settingsURL: URL? {
        URL(string: UIApplication.openSettingsURLString)
    }

    /// The app's notification settings in iOS Settings.
    static var notificationSettingsURL: URL? {
        URL(string: UIApplication.openNotificationSettingsURLString)
    }

    private let openURL: @MainActor (URL) -> Void

    init(openURL: @escaping @MainActor (URL) -> Void = { UIApplication.shared.open($0) }) {
        self.openURL = openURL
    }

    @MainActor
    func openSystemSettings() {
        guard let url = Self.settingsURL else {
            Log.print.error("[SystemSettings] Invalid settings URL")
            return
        }
        openURL(url)
    }

    @MainActor
    func openNotificationSettings() {
        guard let url = Self.notificationSettingsURL else {
            Log.print.error("[SystemSettings] Invalid notification settings URL")
            return
        }
        openURL(url)
    }
}
