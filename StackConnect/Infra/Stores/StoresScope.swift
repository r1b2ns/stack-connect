import Foundation

/// The per-app export scope of a store account, applied to the Stores
/// records: an imported account restricted to some apps (`appsBundles`) never
/// stores the other apps, nor any per-app record (release, build, tester
/// group, listing) of them. `nil` / empty `appsBundles` ⇒ every app.
struct StoresScope: Sendable, Equatable {
    let accountId: String
    /// Bundle IDs / package names; `nil`: every app.
    let identifiers: Set<String>?

    init(account: AccountModel) {
        self.accountId = account.id
        if let bundles = account.appsBundles, !bundles.isEmpty {
            self.identifiers = Set(bundles)
        } else {
            self.identifiers = nil
        }
    }

    var isRestricted: Bool { identifiers != nil }

    /// Same rule as `AccountModel.allowsApp(bundleId:)`.
    func allows(identifier: String) -> Bool {
        identifiers?.contains(identifier) ?? true
    }

    func allows(_ app: StoreApp) -> Bool {
        app.origin.accountId == accountId && allows(identifier: app.identifier)
    }

    var apps: RecordScope<StoreApp> {
        let scope = self
        return .only { scope.allows($0) }
    }
}

/// Decides whether a normalized blob the Rust core hands over
/// (`BlobStore.save`) may reach storage:
/// - an account that no longer exists (deleted mid-sync) admits nothing, so a
///   sync that outlives its account never leaves orphan rows;
/// - Stores records get the account's `StoresScope`:
///   - `stores.app`: its `identifier` must be allowed;
///   - per-app records: their app must be stored (a `StoreApp` that passed
///     the scope) and allowed, or be a Google Play app the per-store list
///     holds as added by package name (never stored as a `StoreApp`) whose
///     package name the scope allows;
///   - team members and every other type: always admitted.
enum StoresBlobGate {

    /// The part of a normalized blob the gate reads.
    private struct Head: Decodable {
        struct Origin: Decodable {
            let accountId: String
        }
        let origin: Origin
        let identifier: String?
        let appExternalId: String?
    }

    static func admits(typeName: String, json: String, storage: PersistentStorable) async -> Bool {
        guard let head = try? JSONDecoder().decode(Head.self, from: Data(json.utf8)) else { return true }
        let account: AccountModel?
        do {
            account = try await storage.fetch(AccountModel.self, id: head.origin.accountId)
        } catch {
            // Unreadable storage: the write fails on its own anyway.
            return true
        }
        guard let account else {
            Log.print.info("[Stores] Blob \(typeName, privacy: .public) of a deleted account dropped")
            return false
        }
        guard typeName.hasPrefix("stores.") else { return true }
        let scope = StoresScope(account: account)
        guard scope.isRestricted else { return true }

        if typeName == StoreApp.storageKey {
            return head.identifier.map(scope.allows(identifier:)) ?? false
        }
        guard let appExternalId = head.appExternalId else { return true }
        let appId = StoreApp.storeAppId(accountId: head.origin.accountId, appExternalId: appExternalId)
        if let app = try? await NormalizedStore(storage: storage).fetch(StoreApp.self, id: appId) {
            return scope.allows(app)
        }
        guard account.providerType == .googlePlay else { return false }
        let manual = await StoresLegacyStore(storage: storage).manualPackageNames(accountId: account.id)
        return manual.contains(appExternalId) && scope.allows(identifier: appExternalId)
    }
}
