import Foundation

/// How long the Authenticator may stay in the background before it locks
/// again (only while "Require Face ID" is on).
enum AuthenticatorLockInterval: Int, CaseIterable, Identifiable, Sendable {
    case immediately = 0
    case oneMinute = 60
    case fiveMinutes = 300

    var id: Int { rawValue }

    var seconds: TimeInterval { TimeInterval(rawValue) }

    var title: String {
        switch self {
        case .immediately: return String(localized: "Immediately", comment: "Settings › Authenticator › Lock after: lock as soon as the app leaves the screen.")
        case .oneMinute:   return String(localized: "After 1 minute", comment: "Settings › Authenticator › Lock after option.")
        case .fiveMinutes: return String(localized: "After 5 minutes", comment: "Settings › Authenticator › Lock after option.")
        }
    }
}

/// The Authenticator's preferences (Settings › Authenticator), stored as
/// plain values in the app's preferences store (`UserDefaultsStorable`: the
/// fake data mode's own suite while it runs). None of them is a secret.
struct AuthenticatorPreferences {

    enum Key {
        static let requireFaceID = "authenticator.requireFaceID"
        static let lockInterval = "authenticator.lockInterval"
        static let hideCodes = "authenticator.hideCodes"
        static let groupByLinkedAccount = "authenticator.groupByLinkedAccount"
    }

    private let storage: KeyStorable

    init(storage: KeyStorable = UserDefaultsStorable()) {
        self.storage = storage
    }

    var requireFaceID: Bool {
        get { storage.bool(forKey: Key.requireFaceID) ?? false }
        nonmutating set { storage.set(newValue, forKey: Key.requireFaceID) }
    }

    var lockInterval: AuthenticatorLockInterval {
        get { storage.int(forKey: Key.lockInterval).flatMap(AuthenticatorLockInterval.init(rawValue:)) ?? .immediately }
        nonmutating set { storage.set(newValue.rawValue, forKey: Key.lockInterval) }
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
