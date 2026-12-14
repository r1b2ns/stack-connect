import Foundation

/// The account a push settings screen is about: opened from Settings ›
/// Accounts › an account › "Push Notifications", the screen shows only that
/// account (its section, apps or repositories); opened from Settings › Push,
/// `nil`, every account of the provider.
extension Array where Element == AccountModel {

    /// The accounts the screen lists: all of them without a scope, else only
    /// the scoped one (none when it is gone).
    func scoped(to accountScope: String?) -> [AccountModel] {
        guard let accountScope else { return self }
        return filter { $0.id == accountScope }
    }
}
