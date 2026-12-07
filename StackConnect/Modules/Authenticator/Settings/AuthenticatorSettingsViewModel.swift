import Foundation

// MARK: - Protocol

@MainActor
protocol AuthenticatorSettingsViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorSettingsUiState { get set }
    /// Asks for Face ID / the passcode first, both ways.
    func setRequireFaceID(_ enabled: Bool) async
    func setLockInterval(_ interval: AuthenticatorLockInterval)
    func setHideCodes(_ enabled: Bool)
    func setGroupByLinkedAccount(_ enabled: Bool)
}

// MARK: - UiState

struct AuthenticatorSettingsUiState {
    var requireFaceID = false
    var lockInterval: AuthenticatorLockInterval = .immediately
    var hideCodes = false
    var groupByLinkedAccount = true
}

// MARK: - Implementation

@MainActor
final class AuthenticatorSettingsViewModel: AuthenticatorSettingsViewModelProtocol {

    @Published var uiState = AuthenticatorSettingsUiState()

    private let preferences: AuthenticatorPreferences
    private let lock: AuthenticatorLocking
    private let authenticator: AuthenticatorOwnerAuthenticating
    private let notificationCenter: NotificationCenter

    init(
        preferences: AuthenticatorPreferences = AuthenticatorPreferences(),
        lock: AuthenticatorLocking? = nil,
        authenticator: AuthenticatorOwnerAuthenticating = LocalAuthenticatorOwnerAuthenticator(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.preferences = preferences
        self.lock = lock ?? AuthenticatorLockController.shared
        self.authenticator = authenticator
        self.notificationCenter = notificationCenter

        uiState.requireFaceID = preferences.requireFaceID
        uiState.lockInterval = preferences.lockInterval
        uiState.hideCodes = preferences.hideCodes
        uiState.groupByLinkedAccount = preferences.groupByLinkedAccount
    }

    func setRequireFaceID(_ enabled: Bool) async {
        guard enabled != preferences.requireFaceID else { return }
        let reason = enabled
            ? String(localized: "Require Face ID to show your two-factor codes.", comment: "Authenticator settings: Face ID prompt when turning the lock on.")
            : String(localized: "Stop requiring Face ID for your two-factor codes.", comment: "Authenticator settings: Face ID prompt when turning the lock off.")
        guard await authenticator.authenticate(reason: reason) else {
            uiState.requireFaceID = preferences.requireFaceID
            return
        }
        preferences.requireFaceID = enabled
        uiState.requireFaceID = enabled
        lock.requireFaceIDDidChange()
        didChange()
        Log.print.info("[Authenticator] Require Face ID: \(enabled)")
    }

    func setLockInterval(_ interval: AuthenticatorLockInterval) {
        preferences.lockInterval = interval
        uiState.lockInterval = interval
        didChange()
    }

    func setHideCodes(_ enabled: Bool) {
        preferences.hideCodes = enabled
        uiState.hideCodes = enabled
        didChange()
    }

    func setGroupByLinkedAccount(_ enabled: Bool) {
        preferences.groupByLinkedAccount = enabled
        uiState.groupByLinkedAccount = enabled
        didChange()
    }

    private func didChange() {
        notificationCenter.post(name: .authenticatorPreferencesDidChange, object: nil)
    }
}
