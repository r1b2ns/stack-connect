import SwiftUI
import StackProtocols

// MARK: - Method

/// How a disconnected account can be fixed in place, shared by the account
/// detail (Settings) and the apps lists' status banner.
enum AccountReconnect {

    /// The way to fix a disconnected account from the wizard's `.reconnect`,
    /// or `nil`: a sign-in that expired (and whose session or login is still
    /// on the device), an Apple ID account whose session reference is gone,
    /// or a shared file that expired. Never while the app re-signs on its own
    /// (`.signInReconnecting`) nor for a key file, which is removed and added
    /// again instead.
    @MainActor
    static func method(for account: AccountModel, status: AccountStatus?, keychain: KeyStorable) -> AccountWizardMethod? {
        guard let status, let method = AccountWizardConfig.reconnectMethod(for: account) else { return nil }
        switch method {
        case .appleIdSignIn:
            // Expired with its reference, or its reference gone (the wizard
            // then asks for the Apple ID and restores it).
            let hasReference = AppleSessionReferences.reference(of: account, keychain: keychain) != nil
            let isExpired = status.issues.contains(.signInExpired) && hasReference
            let lostReference = status.issues.contains(.missingCredentials) && !hasReference
            guard isExpired || lostReference else { return nil }
        case .googleSignIn:
            guard status.issues.contains(.signInExpired),
                  GoogleLoginReferences.loginId(of: account, keychain: keychain) != nil else { return nil }
        case .scexportFile:
            guard status.issues.contains(.accessExpired) else { return nil }
        case .accessToken:
            // The token is gone from the Keychain: type it again.
            guard status.issues.contains(.missingCredentials) else { return nil }
        case .teamApiKey, .individualApiKey, .serviceAccount:
            // A key file is never reconnected: remove the account and add it again.
            return nil
        }
        return method
    }
}

// MARK: - Display

extension AccountWizardMethod {
    /// The reconnect action of a disconnected account: "Re-import File" for
    /// an expired shared file, "Sign In Again" for a personal sign-in.
    var reconnectTitle: String {
        switch self {
        case .scexportFile:
            return String(localized: "Re-import File")
        case .accessToken:
            return String(localized: "Update Token", comment: "Code host account: replaces the personal access token (expired or revoked).")
        default:
            return String(localized: "Sign In Again", comment: "Account wizard: reconnects a Google account on Google's page.")
        }
    }

    var reconnectSystemImage: String {
        switch self {
        case .scexportFile: return "square.and.arrow.down"
        case .accessToken:  return "key.fill"
        default:            return "arrow.clockwise"
        }
    }
}

// MARK: - Presentation

/// Presents the account wizard in reconnect mode over an apps list (the
/// status banner's tap). Pushes stay with the enclosing `HomeCoordinator`.
@MainActor
final class AccountReconnectCoordinator: ObservableObject {

    @Published var wizardEntry: AccountWizardEntry?

    func presentReconnect(_ account: AccountModel) {
        Log.print.info("[AccountReconnect] Presenting the reconnect wizard for account: \(account.name)")
        wizardEntry = .reconnect(account)
    }

    func dismissWizard() {
        wizardEntry = nil
    }
}

extension View {
    /// Shows the reconnect wizard `coordinator` asks for; `onFinish` runs
    /// once it closes (re-check the account's status there).
    func accountReconnectWizard(
        _ coordinator: AccountReconnectCoordinator,
        onFinish: @escaping @MainActor () async -> Void
    ) -> some View {
        modifier(AccountReconnectWizardModifier(coordinator: coordinator, onFinish: onFinish))
    }
}

private struct AccountReconnectWizardModifier: ViewModifier {

    @ObservedObject var coordinator: AccountReconnectCoordinator
    let onFinish: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $coordinator.wizardEntry) { entry in
                AccountWizardViewFactory.build(entry: entry, source: .accountStatus) {
                    coordinator.dismissWizard()
                    Task { await onFinish() }
                }
            }
    }
}

extension StackAccountStatusAction {
    /// The status banner's reconnect action, or `nil` when `method` is `nil`
    /// (the account can't be fixed from the banner).
    init?(reconnect method: AccountWizardMethod?, on screen: AnalyticsScreen, perform: @escaping () -> Void) {
        guard let method else { return nil }
        self.init(title: method.reconnectTitle, systemImage: method.reconnectSystemImage, screen: screen, perform: perform)
    }
}
