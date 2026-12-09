import Foundation

/// The Authenticator's preferences (Settings › Authenticator), stored as
/// plain values in the app's preferences store (`UserDefaultsStorable`: the
/// fake data mode's own suite while it runs). None of them is a secret.
/// Locking is the app lock's job (`AppLockPreferences`, Settings › Security):
/// its former "Require Face ID" moved there (`migrateAuthenticatorLockIfNeeded`).
struct AuthenticatorPreferences {

    enum Key {
        static let hideCodes = "authenticator.hideCodes"
        static let groupByLinkedAccount = "authenticator.groupByLinkedAccount"
    }

    private let storage: KeyStorable

    init(storage: KeyStorable = UserDefaultsStorable()) {
        self.storage = storage
    }

    var hideCodes: Bool {
        get { storage.bool(forKey: Key.hideCodes) ?? false }
        nonmutating set { storage.set(newValue, forKey: Key.hideCodes) }
    }

    var groupByLinkedAccount: Bool {
        get { storage.bool(forKey: Key.groupByLinkedAccount) ?? true }
        nonmutating set { storage.set(newValue, forKey: Key.groupByLinkedAccount) }
    }
}
