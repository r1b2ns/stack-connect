import Foundation

// MARK: - Protocol

@MainActor
protocol AuthenticatorSettingsViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorSettingsUiState { get set }
    func setHideCodes(_ enabled: Bool)
    func setGroupByLinkedAccount(_ enabled: Bool)
}

// MARK: - UiState

struct AuthenticatorSettingsUiState {
    var hideCodes = false
    var groupByLinkedAccount = true
}

// MARK: - Implementation

/// Hidden codes and grouping. Locking is the app lock's job (Settings ›
/// Security), which covers the Authenticator with the rest of the app.
@MainActor
final class AuthenticatorSettingsViewModel: AuthenticatorSettingsViewModelProtocol {

    @Published var uiState = AuthenticatorSettingsUiState()

    private let preferences: AuthenticatorPreferences
    private let notificationCenter: NotificationCenter

    init(
        preferences: AuthenticatorPreferences = AuthenticatorPreferences(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.preferences = preferences
        self.notificationCenter = notificationCenter

        uiState.hideCodes = preferences.hideCodes
        uiState.groupByLinkedAccount = preferences.groupByLinkedAccount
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
