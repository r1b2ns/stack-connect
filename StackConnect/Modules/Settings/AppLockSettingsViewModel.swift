import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol AppLockSettingsViewModelProtocol: ObservableObject {
    var uiState: AppLockSettingsUiState { get set }
    /// Asks for Face ID / the passcode first, both ways.
    func setEnabled(_ enabled: Bool) async
    func setInterval(_ interval: AppLockInterval)
}

// MARK: - UiState

struct AppLockSettingsUiState {
    var isEnabled = false
    var interval: AppLockInterval = .immediately
    var biometry: AppLockBiometry = .faceID

    /// "Require Face ID" / "Require Touch ID" / … / "Require Passcode".
    var toggleTitle: String { biometry.requireTitle }

    /// The toggle's tile glyph, picked like the title: `faceid`, `touchid`,
    /// `opticid`, or `lock.fill` for the passcode only.
    var toggleSymbol: String { biometry.symbolName }
}

// MARK: - Implementation

/// Settings › Security: the app-wide lock (every screen, not only the
/// Authenticator). Not behind any feature flag.
@MainActor
final class AppLockSettingsViewModel: AppLockSettingsViewModelProtocol {

    @Published var uiState = AppLockSettingsUiState()

    private let preferences: AppLockPreferences
    private let lock: AppLocking
    private let authenticator: DeviceOwnerAuthenticating
    private let analytics: AnalyticsTracking

    init(
        preferences: AppLockPreferences = AppLockPreferences(),
        lock: AppLocking? = nil,
        authenticator: DeviceOwnerAuthenticating? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        self.preferences = preferences
        self.lock = lock ?? AppLockController.shared
        self.authenticator = authenticator ?? AppLockController.shared.authenticator
        self.analytics = analytics

        uiState.isEnabled = preferences.isEnabled
        uiState.interval = preferences.interval
        uiState.biometry = self.authenticator.biometry
    }

    func setEnabled(_ enabled: Bool) async {
        guard enabled != preferences.isEnabled else { return }
        let reason = enabled
            ? String(localized: "Turn on the app lock.", comment: "Settings › Security: Face ID / passcode prompt when turning the app lock on.")
            : String(localized: "Turn off the app lock.", comment: "Settings › Security: Face ID / passcode prompt when turning the app lock off.")
        guard await authenticator.authenticate(reason: reason) else {
            uiState.isEnabled = preferences.isEnabled
            track(.toggleAppLock, result: .cancelled, parameters: [AnalyticsParameterKey.enabled: .bool(enabled)])
            return
        }
        preferences.isEnabled = enabled
        uiState.isEnabled = enabled
        lock.settingDidChange()
        track(.toggleAppLock, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(enabled)])
        Log.print.info("[AppLock] Require Face ID: \(enabled)")
    }

    func setInterval(_ interval: AppLockInterval) {
        guard interval != preferences.interval else { return }
        preferences.interval = interval
        uiState.interval = interval
        track(.setAppLockInterval, result: nil, parameters: [AnalyticsParameterKey.kind: .string(interval.analyticsValue)])
    }

    private func track(_ action: AnalyticsAction, result: AnalyticsResult?, parameters: [String: AnalyticsValue]) {
        analytics.track(.action(action, on: .settings, result: result, parameters: parameters))
    }
}
