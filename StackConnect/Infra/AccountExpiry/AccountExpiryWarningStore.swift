import Foundation

/// Remembers which "expiring soon" warnings were shown, per account and
/// expiration date, across launches (the old Home alert kept them in memory,
/// so a relaunch inside the 24-hour window warned again).
@MainActor
protocol AccountExpiryWarningStoring: AnyObject {
    func wasWarned(accountId: String, expirationDate: Date) -> Bool
    func markWarned(accountId: String, expirationDate: Date)
    /// Forgets the accounts that are no longer stored.
    func prune(keeping accountIds: Set<String>)
}

/// `UserDefaults` store: account id → the warned expiration date (seconds
/// since the reference date). No name, no credential: only ids and dates.
@MainActor
final class AccountExpiryWarningStore: AccountExpiryWarningStoring {

    static let defaultsKey = "accountExpiry.warnedExpiringSoon"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func wasWarned(accountId: String, expirationDate: Date) -> Bool {
        guard let warned = load()[accountId] else { return false }
        // Whole seconds: the date round-trips through a `Double`.
        return Int(warned) == Int(expirationDate.timeIntervalSinceReferenceDate)
    }

    func markWarned(accountId: String, expirationDate: Date) {
        var warned = load()
        warned[accountId] = expirationDate.timeIntervalSinceReferenceDate
        defaults.set(warned, forKey: Self.defaultsKey)
    }

    func prune(keeping accountIds: Set<String>) {
        let warned = load()
        let kept = warned.filter { accountIds.contains($0.key) }
        guard kept.count != warned.count else { return }
        defaults.set(kept, forKey: Self.defaultsKey)
    }

    private func load() -> [String: Double] {
        defaults.dictionary(forKey: Self.defaultsKey) as? [String: Double] ?? [:]
    }
}

/// DEBUG launch argument `-AccountExpiryForce <kind>` (`expired` or
/// `expiringSoon`): shows the account expiry sheet for the first stored
/// account (by name) as soon as the launch notice center is ready, whatever
/// its expiration date, fake data mode included, without writing the
/// "warned" store. Same approach as `-SupportSheetForce`.
enum AccountExpiryForce {

    nonisolated static let argumentKey = "AccountExpiryForce"

    /// The kind named after `-AccountExpiryForce` in `arguments`; the last
    /// occurrence wins. Unknown or missing values force nothing.
    nonisolated static func forcedKind(arguments: [String]) -> AccountExpiryKind? {
        var result: AccountExpiryKind?
        for (index, argument) in arguments.enumerated() where argument == "-\(argumentKey)" {
            let valueIndex = arguments.index(after: index)
            result = valueIndex < arguments.endIndex ? AccountExpiryKind(rawValue: arguments[valueIndex]) : nil
        }
        return result
    }

    /// The force argument only exists in DEBUG builds.
    nonisolated static var forcedKindForCurrentProcess: AccountExpiryKind? {
        #if DEBUG
        return forcedKind(arguments: ProcessInfo.processInfo.arguments)
        #else
        return nil
        #endif
    }
}
