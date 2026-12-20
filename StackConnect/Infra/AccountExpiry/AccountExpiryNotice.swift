import Foundation

/// Why an imported (shared) account file needs the user: it expired, or it
/// expires within 24 hours (`AccountModel.isExpired` / `isExpiringSoon`).
/// The raw value is the analytics `kind`.
enum AccountExpiryKind: String, CaseIterable, Sendable {
    case expired
    case expiringSoon
}

/// The account an expiry sheet is about: a value copy of the few fields the
/// sheet needs (no SwiftData model held across the presentation). The name
/// is shown on screen only, never sent to analytics.
struct AccountExpirySubject: Equatable, Sendable {
    let accountId: String
    let accountName: String
    let kind: AccountExpiryKind
    /// `nil` only for a forced DEBUG presentation of an account without one.
    let expirationDate: Date?

    init(accountId: String, accountName: String, kind: AccountExpiryKind, expirationDate: Date?) {
        self.accountId = accountId
        self.accountName = accountName
        self.kind = kind
        self.expirationDate = expirationDate
    }

    init(account: AccountModel, kind: AccountExpiryKind) {
        self.init(accountId: account.id, accountName: account.name, kind: kind,
                  expirationDate: account.expirationDate)
    }
}

/// The rules of the account expiry sheet (pure, so they are unit tested
/// without a center):
///
/// - An expired account wins over one expiring soon; among several, the one
///   that expired (or expires) first, then by name.
/// - **Expired:** at most one expiry sheet per launch (process). It comes
///   back on the next launch while the account stays expired: the account is
///   locked until its file is re-imported.
/// - **Expiring soon:** once per account and expiration date
///   (`AccountExpiryWarningStoring`, persisted), so relaunching inside the
///   24-hour window doesn't repeat it, and a re-imported file with a new date
///   that later nears its end warns again.
enum AccountExpiryRules {

    /// The account to show now, or `nil`.
    /// - Parameters:
    ///   - accounts: every stored account.
    ///   - hasShownThisLaunch: an expiry sheet already showed in this launch.
    ///   - warned: whether an expiring-soon warning was already shown for an
    ///     account and expiration date.
    static func subject(
        in accounts: [AccountModel],
        hasShownThisLaunch: Bool,
        warned: (_ accountId: String, _ expirationDate: Date) -> Bool
    ) -> AccountExpirySubject? {
        guard !hasShownThisLaunch else { return nil }
        if let expired = earliest(accounts.filter(\.isExpired)) {
            return AccountExpirySubject(account: expired, kind: .expired)
        }
        let expiring = accounts.filter { account in
            guard account.isExpiringSoon, let date = account.expirationDate else { return false }
            return !warned(account.id, date)
        }
        return earliest(expiring).map { AccountExpirySubject(account: $0, kind: .expiringSoon) }
    }

    /// DEBUG `-AccountExpiryForce <kind>`: the first stored account (by
    /// name) as if it were expired or expiring soon, whatever its date.
    static func forcedSubject(in accounts: [AccountModel], kind: AccountExpiryKind,
                              now: Date = Date()) -> AccountExpirySubject? {
        guard let account = accounts.sorted(by: { $0.name < $1.name }).first else { return nil }
        let date = account.expirationDate
            ?? (kind == .expired ? now.addingTimeInterval(-60 * 60) : now.addingTimeInterval(20 * 60 * 60))
        return AccountExpirySubject(accountId: account.id, accountName: account.name, kind: kind, expirationDate: date)
    }

    private static func earliest(_ accounts: [AccountModel]) -> AccountModel? {
        accounts.min { lhs, rhs in
            let left = lhs.expirationDate ?? .distantFuture
            let right = rhs.expirationDate ?? .distantFuture
            return left == right ? lhs.name < rhs.name : left < right
        }
    }
}
