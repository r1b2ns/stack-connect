import Foundation

/// How long the app may stay in the background before it locks again (only
/// while the app lock is on).
enum AppLockInterval: Int, CaseIterable, Identifiable, Sendable {
    case immediately = 0
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case oneHour = 3600

    var id: Int { rawValue }

    var seconds: TimeInterval { TimeInterval(rawValue) }

    var title: String {
        switch self {
        case .immediately:    return String(localized: "Immediately", comment: "Settings › Security › Lock after: lock as soon as the app leaves the screen.")
        case .oneMinute:      return String(localized: "After 1 minute", comment: "Settings › Security › Lock after option.")
        case .fiveMinutes:    return String(localized: "After 5 minutes", comment: "Settings › Security › Lock after option.")
        case .fifteenMinutes: return String(localized: "After 15 minutes", comment: "Settings › Security › Lock after option.")
        case .oneHour:        return String(localized: "After 1 hour", comment: "Settings › Security › Lock after option.")
        }
    }

    /// `set_app_lock_interval`'s `kind`: a fixed snake_case value.
    var analyticsValue: String {
        switch self {
        case .immediately:    return "immediately"
        case .oneMinute:      return "one_minute"
        case .fiveMinutes:    return "five_minutes"
        case .fifteenMinutes: return "fifteen_minutes"
        case .oneHour:        return "one_hour"
        }
    }
}

/// The app lock's preferences (Settings › Security), stored as plain values
/// in the app's preferences store (`UserDefaultsStorable`: the fake data
/// mode's own suite while it runs). None of them is a secret.
struct AppLockPreferences {

    enum Key {
        static let isEnabled = "appLock.enabled"
        static let interval = "appLock.interval"
        /// Set once the Authenticator's own lock was carried over.
        static let didMigrateAuthenticatorLock = "appLock.didMigrateAuthenticatorLock"
    }

    /// The Authenticator's own lock (before the app lock replaced it). Read
    /// once by `migrateAuthenticatorLockIfNeeded()`, then removed.
    enum LegacyAuthenticatorKey {
        static let requireFaceID = "authenticator.requireFaceID"
        static let lockInterval = "authenticator.lockInterval"
    }

    private let storage: KeyStorable

    init(storage: KeyStorable = UserDefaultsStorable()) {
        self.storage = storage
    }

    var isEnabled: Bool {
        get { storage.bool(forKey: Key.isEnabled) ?? false }
        nonmutating set { storage.set(newValue, forKey: Key.isEnabled) }
    }

    var interval: AppLockInterval {
        get { storage.int(forKey: Key.interval).flatMap(AppLockInterval.init(rawValue:)) ?? .immediately }
        nonmutating set { storage.set(newValue.rawValue, forKey: Key.interval) }
    }

    /// One-time: "Require Face ID" of the Authenticator (its own lock, now
    /// gone) turns the app lock on with the same "Lock after". Runs once per
    /// store; an app lock already on is left as it is.
    func migrateAuthenticatorLockIfNeeded() {
        guard storage.bool(forKey: Key.didMigrateAuthenticatorLock) != true else { return }
        defer { storage.set(true, forKey: Key.didMigrateAuthenticatorLock) }

        let required = storage.bool(forKey: LegacyAuthenticatorKey.requireFaceID) ?? false
        let legacyInterval = storage.int(forKey: LegacyAuthenticatorKey.lockInterval)
        storage.removeObject(forKey: LegacyAuthenticatorKey.requireFaceID)
        storage.removeObject(forKey: LegacyAuthenticatorKey.lockInterval)

        guard required, !isEnabled else { return }
        isEnabled = true
        interval = legacyInterval.flatMap(AppLockInterval.init(rawValue:)) ?? .immediately
        Log.print.info("[AppLock] Turned on from the Authenticator's Require Face ID")
    }
}
