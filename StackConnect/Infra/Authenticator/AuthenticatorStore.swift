import Foundation
import Security

extension Notification.Name {
    /// An authenticator account was added, edited, reordered or deleted.
    static let authenticatorAccountsDidChange = Notification.Name("authenticatorAccountsDidChange")
    /// A Settings › Authenticator preference changed.
    static let authenticatorPreferencesDidChange = Notification.Name("authenticatorPreferencesDidChange")
}

enum AuthenticatorStoreError: Error, Equatable {
    case keychain(OSStatus)
    case encoding
}

/// Persistence of the Authenticator's accounts. Every implementation keeps
/// secrets out of logs.
protocol AuthenticatorStoring: AnyObject, Sendable {
    /// Every account, in list order (`sortOrder`, then creation date).
    func loadAll() throws -> [AuthenticatorAccount]
    /// Adds or replaces each account (same `id`).
    func save(_ accounts: [AuthenticatorAccount]) throws
    func delete(id: UUID) throws
}

extension AuthenticatorStoring {
    func save(_ account: AuthenticatorAccount) throws {
        try save([account])
    }
}

/// The store every Authenticator screen uses by default. Swapped once at
/// launch by the DEBUG fake data mode (`FakeDataBootstrap`), before any
/// screen reads it, so the real Keychain is never touched there.
enum AuthenticatorStore {
    nonisolated(unsafe) static var shared: AuthenticatorStoring = KeychainAuthenticatorStore()
}

/// One generic-password Keychain item per account, in a service of its own
/// (`<bundle id>.authenticator`), holding the whole account as JSON (secret
/// and metadata together, see `AuthenticatorAccount`).
///
/// **Accessibility.** Device-only, after first unlock
/// (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) and never
/// synchronizable: the codes never leave this device through iCloud Keychain
/// nor a backup restored to another device. (App-wide iCloud sync is a
/// separate, future feature.)
final class KeychainAuthenticatorStore: AuthenticatorStoring, AllItemsRemoving, @unchecked Sendable {

    static let itemPrefix = "otp."

    let service: String
    private let backend: any KeychainBackend
    private let notificationCenter: NotificationCenter
    private let lock = NSLock()

    init(
        service: String = (Bundle.main.bundleIdentifier ?? "app.stackconnect") + ".authenticator",
        backend: any KeychainBackend = SecurityKeychainBackend(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.service = service
        self.backend = backend
        self.notificationCenter = notificationCenter
    }

    // MARK: - Read

    func loadAll() throws -> [AuthenticatorAccount] {
        try lock.withLock {
            try keys().compactMap { key in
                guard let data = try readData(forKey: key) else { return nil }
                do {
                    return try JSONDecoder().decode(AuthenticatorAccount.self, from: data)
                } catch {
                    Log.print.error("[Authenticator] Skipping an unreadable Keychain item")
                    return nil
                }
            }
        }
        .sortedForList()
    }

    // MARK: - Write

    func save(_ accounts: [AuthenticatorAccount]) throws {
        try lock.withLock {
            for account in accounts {
                guard let data = try? JSONEncoder().encode(account) else { throw AuthenticatorStoreError.encoding }
                try write(data, forKey: Self.key(for: account.id))
            }
        }
        Log.print.info("[Authenticator] Saved \(accounts.count) account(s)")
        notificationCenter.post(name: .authenticatorAccountsDidChange, object: nil)
    }

    func delete(id: UUID) throws {
        try lock.withLock {
            let status = backend.delete(baseQuery(forKey: Self.key(for: id)))
            guard status == errSecSuccess || status == errSecItemNotFound else {
                Log.print.error("[Authenticator] Delete failed: OSStatus \(status)")
                throw AuthenticatorStoreError.keychain(status)
            }
        }
        Log.print.info("[Authenticator] Deleted an account")
        notificationCenter.post(name: .authenticatorAccountsDidChange, object: nil)
    }

    /// Every item of the Authenticator's service goes, unreadable ones
    /// included (Settings › "Delete All Accounts").
    func removeAllItems(except kept: Set<String>) {
        let keptValues = lock.withLock { kept.compactMap { key in (try? readData(forKey: key)).flatMap { $0 }.map { (key, $0) } } }
        let status = lock.withLock {
            backend.delete([
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service
            ])
        }
        lock.withLock {
            for (key, value) in keptValues {
                try? write(value, forKey: key)
            }
        }
        if status == errSecSuccess || status == errSecItemNotFound {
            Log.print.info("[Authenticator] Removed every account")
        } else {
            Log.print.error("[Authenticator] Removing every account failed: OSStatus \(status)")
        }
        notificationCenter.post(name: .authenticatorAccountsDidChange, object: nil)
    }

    // MARK: - Private (caller holds `lock`)

    static func key(for id: UUID) -> String {
        itemPrefix + id.uuidString
    }

    private func keys() throws -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
        ]
        let (status, result) = backend.copyMatching(query)
        switch status {
        case errSecSuccess:
            let items = result as? [[String: Any]] ?? []
            return items.compactMap { $0[kSecAttrAccount as String] as? String }
                .filter { $0.hasPrefix(Self.itemPrefix) }
        case errSecItemNotFound:
            return []
        default:
            Log.print.error("[Authenticator] Listing failed: OSStatus \(status)")
            throw AuthenticatorStoreError.keychain(status)
        }
    }

    private func readData(forKey key: String) throws -> Data? {
        var query = baseQuery(forKey: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, result) = backend.copyMatching(query)
        switch status {
        case errSecSuccess:
            return result as? Data
        case errSecItemNotFound:
            return nil
        default:
            Log.print.error("[Authenticator] Read failed: OSStatus \(status)")
            throw AuthenticatorStoreError.keychain(status)
        }
    }

    private func write(_ data: Data, forKey key: String) throws {
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: Self.accessibility
        ]
        var status = backend.update(baseQuery(forKey: key), attributes: update)
        if status == errSecItemNotFound {
            var attributes = baseQuery(forKey: key)
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = Self.accessibility
            status = backend.add(attributes)
        }
        guard status == errSecSuccess else {
            Log.print.error("[Authenticator] Write failed: OSStatus \(status)")
            throw AuthenticatorStoreError.keychain(status)
        }
    }

    /// Without `kSecAttrSynchronizable`, queries and new items are
    /// non-synchronizable (the Keychain default).
    private func baseQuery(forKey key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
    }

    static let accessibility = KeychainAccessibility.afterFirstUnlockThisDeviceOnly.secValue
}

private extension Array where Element == AuthenticatorAccount {
    func sortedForList() -> [AuthenticatorAccount] {
        sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }
}

/// In-memory store: the DEBUG fake data mode, previews and tests.
final class InMemoryAuthenticatorStore: AuthenticatorStoring, @unchecked Sendable {

    private let lock = NSLock()
    private var accounts: [UUID: AuthenticatorAccount]
    private let notificationCenter: NotificationCenter

    init(accounts: [AuthenticatorAccount] = [], notificationCenter: NotificationCenter = .default) {
        self.accounts = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        self.notificationCenter = notificationCenter
    }

    func loadAll() throws -> [AuthenticatorAccount] {
        lock.withLock { Array(accounts.values) }.sortedForList()
    }

    func save(_ accounts: [AuthenticatorAccount]) throws {
        lock.withLock { accounts.forEach { self.accounts[$0.id] = $0 } }
        notificationCenter.post(name: .authenticatorAccountsDidChange, object: nil)
    }

    func delete(id: UUID) throws {
        _ = lock.withLock { accounts.removeValue(forKey: id) }
        notificationCenter.post(name: .authenticatorAccountsDidChange, object: nil)
    }
}
