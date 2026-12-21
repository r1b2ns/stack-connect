import Foundation

/// An account whose personal sign-in must be done again.
struct TodaySignInRequired: Hashable, Sendable {

    enum Login: Hashable, Sendable {
        case appleId
        case google
    }

    enum Reason: String, Hashable, Sendable {
        /// The sign-in expired (`AccountStatusIssue.signInExpired`).
        case expired
        /// No sign-in on this device (`.missingCredentials`): an account
        /// restored from a backup (its personal login never travels in one)
        /// or whose Keychain item is gone.
        case missingLogin = "missing"
    }

    let accountName: String
    let login: Login
    let reason: Reason
    /// Flag `appleIdSignIn` ON: the card may name the Apple ID; OFF, it
    /// says "sign in" only.
    let namesAppleId: Bool
}

/// Now's "Sign in again" cards (Needs attention), one per account that uses
/// a personal sign-in (Apple ID, Google) and is disconnected because of it,
/// from the account statuses the lists' badges use (`AccountStatusResolver`).
///
/// | Issue | Card |
/// |---|---|
/// | `signInExpired` | yes |
/// | `missingCredentials` | yes (restored from a backup, Keychain item gone) |
/// | `signInReconnecting` | no: the app is signing in again on its own |
/// | `accessExpired` | no: a shared file to re-import, not a sign-in |
///
/// Key files, tokens and imported (shared) accounts never get one. Not
/// dismissible: the card leaves once the account works again.
enum TodaySignInCards {

    /// Above an expired certificate (92): nothing of the account syncs.
    static let priority = 95

    static func cards(
        accounts: [AccountModel],
        statuses: [String: AccountStatus],
        namesAppleId: Bool
    ) -> [TodayCard] {
        accounts
            .sorted { $0.createdAt < $1.createdAt }
            .compactMap { account in
                guard let status = statuses[account.id] else { return nil }
                return card(for: account, status: status, namesAppleId: namesAppleId)
            }
    }

    static func card(for account: AccountModel, status: AccountStatus, namesAppleId: Bool) -> TodayCard? {
        guard let login = login(of: account), let reason = reason(in: status) else { return nil }
        let content = TodaySignInRequired(accountName: account.name, login: login, reason: reason, namesAppleId: namesAppleId)
        return TodayCard(
            id: "today.signIn.\(account.id).\(reason.rawValue)",
            section: .attention,
            priority: priority,
            // Undated: the statuses carry no date, and it never reads "new".
            date: .distantPast,
            source: TodaySource(provider: account.providerType, accountId: account.id),
            dedupeKey: "signIn.\(account.id)",
            content: .signInRequired(content),
            destination: .reconnectAccount(accountId: account.id)
        )
    }

    /// The personal sign-in of `account`, `nil` for any other connection
    /// (key file, token, a shared file).
    static func login(of account: AccountModel) -> TodaySignInRequired.Login? {
        guard account.origin != .imported else { return nil }
        switch account.authMethod {
        case .appleIdSignIn: return .appleId
        case .googleSignIn:  return .google
        case .keyFile, .accessToken: return nil
        }
    }

    /// Why the sign-in must be done again; `nil` while it works or while the
    /// app re-signs on its own (`signInReconnecting`).
    static func reason(in status: AccountStatus) -> TodaySignInRequired.Reason? {
        if status.issues.contains(.signInExpired) { return .expired }
        if status.issues.contains(.missingCredentials) { return .missingLogin }
        return nil
    }
}
