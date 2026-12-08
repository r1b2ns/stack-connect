import Foundation
import StackCoreRust

// MARK: - Core seam

/// A store connection that can run the Rust core's Stores sync
/// (`SyncService.syncStore*`). Implemented by `AppleAccountConnection` and
/// `GooglePlayAccountConnection`.
///
/// The core stamps `origin.accountId` of every Stores record with the account
/// id its `Provider` was connected with, and prunes by it. So the provider
/// behind this call is connected with the app's `AccountModel.id`, not with
/// the credential-derived id the connection's other calls use (issuer ID,
/// Apple ID, service-account e-mail, Google login ID).
protocol StoresCoreConnecting: Sendable {
    /// Builds a core `SyncService` for `accountId` writing into `store`, runs
    /// `body` with it and translates the core's errors like the connection's
    /// other calls.
    func runStoresSync(
        accountId: String,
        store: BlobStore,
        _ body: @Sendable (StackCoreRust.SyncService) async throws -> Void
    ) async throws
}

/// The Apple ID session of an App Store Connect account, for the Stores
/// provider: the core asks for the session of the id it was connected with
/// (`AccountModel.id`), and this hands it the shared session of `appleId`.
final class StoresSessionStore: SessionStore, @unchecked Sendable {
    let appleId: String
    private let base: SessionStore

    init(appleId: String, base: SessionStore) {
        self.appleId = appleId
        self.base = base
    }

    func load(accountId: String) -> Data? {
        base.load(accountId: appleId)
    }

    func save(accountId: String, blob: Data) {
        base.save(accountId: appleId, blob: blob)
    }
}

/// The access tokens of a "Sign in with Google" Play account, for the Stores
/// provider: the core asks with `AccountModel.id`, this forwards the login ID
/// the token source expects.
final class StoresAccessTokenProvider: AccessTokenProvider, @unchecked Sendable {
    let loginId: String
    private let base: AccessTokenProvider

    init(loginId: String, base: AccessTokenProvider) {
        self.loginId = loginId
        self.base = base
    }

    func accessToken(accountId: String) async throws -> String {
        try await base.accessToken(accountId: loginId)
    }
}

// MARK: - Stores sync

/// Refreshes the Stores records of one account through the Rust core. Each
/// call writes through the `BlobStore` port (`SwiftDataBlobStore` →
/// `NormalizedStore`, with the account's scope) and prunes what the store no
/// longer returns.
///
/// **Google Play.** The per-app calls (releases, builds, tester groups,
/// listings) open a Play edit, which cancels any edit the same service account
/// has open elsewhere (e.g. a CI upload). They run only when the user opens
/// the matching screen or pulls to refresh, never from the app sync.
protocol StoresSyncing: Sendable {
    func syncApps() async throws
    func syncReleases(appExternalIds: [String]) async throws
    func syncBuilds(appExternalIds: [String]) async throws
    func syncTesterGroups(appExternalIds: [String]) async throws
    /// `syncReleases` + `syncTesterGroups` in one read per app: Google Play
    /// reads the tracks through ONE Play edit instead of two. App Store
    /// Connect reads both as the separate calls do.
    func syncReleasesAndTesterGroups(appExternalIds: [String]) async throws
    func syncListings(appExternalIds: [String]) async throws
    /// `developerId`: the Google Play developer account id (required there,
    /// ignored by App Store Connect).
    func syncTeam(developerId: String?) async throws
}

/// The `StoresSyncing` of a store account, `nil` when its credentials are
/// missing or it is not a store.
@MainActor
protocol StoresSyncMaking {
    func makeSync(for account: AccountModel) -> (any StoresSyncing)?
}

/// The real Stores sync: the account's connection (credentials from the
/// Keychain) and the app's storage.
@MainActor
struct LiveStoresSyncFactory: StoresSyncMaking {

    private let keychain: KeyStorable
    private let storage: PersistentStorable

    init(keychain: KeyStorable = KeychainStorable.shared, storage: PersistentStorable? = nil) {
        self.keychain = keychain
        self.storage = storage ?? SwiftDataStorable.shared
    }

    func makeSync(for account: AccountModel) -> (any StoresSyncing)? {
        let key = "credentials.\(account.id)"
        let connection: any StoresCoreConnecting
        switch account.providerType {
        case .apple:
            guard let credentials: AppleCredentials = keychain.object(forKey: key) else { return nil }
            connection = AppleAccountConnection(credentials: credentials)
        case .googlePlay:
            guard let credentials: GooglePlayCredentials = keychain.object(forKey: key) else { return nil }
            connection = GooglePlayAccountConnection(credentials: credentials)
        case .firebase, .github, .gitlab, .azureDevOps:
            return nil
        }
        return CoreStoresSync(account: account, connection: connection, storage: storage)
    }
}

/// `StoresSyncing` over the Rust core's `SyncService.syncStore*`.
struct CoreStoresSync: StoresSyncing {

    let account: AccountModel
    let connection: any StoresCoreConnecting
    let storage: PersistentStorable

    func syncApps() async throws {
        try await run("apps") { _ = try await $0.syncStoreApps() }
        // The core prunes per-app records only for the apps of a run: drop
        // the ones of apps that left (or left the account's scope).
        try await StoresRepository(storage: storage).pruneOrphans(account: account)
    }

    func syncReleases(appExternalIds: [String]) async throws {
        try await run("releases") { _ = try await $0.syncStoreReleases(appExternalIds: appExternalIds) }
    }

    func syncBuilds(appExternalIds: [String]) async throws {
        try await run("builds") { _ = try await $0.syncStoreBuilds(appExternalIds: appExternalIds) }
    }

    func syncTesterGroups(appExternalIds: [String]) async throws {
        try await run("tester groups") { _ = try await $0.syncStoreTesterGroups(appExternalIds: appExternalIds) }
    }

    func syncReleasesAndTesterGroups(appExternalIds: [String]) async throws {
        try await run("releases and tester groups") { _ = try await $0.syncStoreReleasesAndTesterGroups(appExternalIds: appExternalIds) }
    }

    func syncListings(appExternalIds: [String]) async throws {
        try await run("listings") { _ = try await $0.syncStoreListings(appExternalIds: appExternalIds) }
    }

    func syncTeam(developerId: String?) async throws {
        try await run("team") { _ = try await $0.syncStoreTeam(developerId: developerId) }
    }

    private func run(_ what: String, _ body: @Sendable (StackCoreRust.SyncService) async throws -> Void) async throws {
        let store = SwiftDataBlobStore(storage: storage)
        do {
            try await connection.runStoresSync(accountId: account.id, store: store, body)
            Log.print.info("[Stores] Synced \(what, privacy: .public) of \(account.id, privacy: .public)")
        } catch {
            Log.print.error("[Stores] Sync of \(what, privacy: .public) for \(account.id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            await DeletedAccountGuard.purgeIfDeleted(accountId: account.id, storage: storage)
            throw error
        }
        // Deleted while the core ran: drop whatever reached storage.
        await DeletedAccountGuard.purgeIfDeleted(accountId: account.id, storage: storage)
    }
}

// MARK: - Shared sync coalescing

/// Lets two screens share one sync. The Releases and Testers screens of an
/// app both refresh through `syncReleasesAndTesterGroups` (on Google Play one
/// Play edit, which cancels any edit the same service account has open
/// elsewhere); whichever opens second shows the fresh cache instead of
/// opening a second edit.
///
/// - A sync for a key that is in flight is joined, never started twice (also
///   by pull to refresh).
/// - `isFresh` is `true` for `freshness` after a successful sync, so an
///   automatic screen load can skip it. Pull to refresh still runs it.
@MainActor
final class StoresSyncCoalescer {

    static let shared = StoresSyncCoalescer()
    static let defaultFreshness: TimeInterval = 5 * 60

    private let freshness: TimeInterval
    private let now: () -> Date
    private var lastSuccess: [String: Date] = [:]
    private var inFlight: [String: Task<Void, Error>] = [:]

    init(freshness: TimeInterval = StoresSyncCoalescer.defaultFreshness, now: @escaping () -> Date = Date.init) {
        self.freshness = freshness
        self.now = now
    }

    /// The releases + tester groups of one app of one account.
    nonisolated static func releasesAndTesterGroupsKey(accountId: String, appExternalId: String) -> String {
        "releasesAndTesterGroups|\(accountId)|\(appExternalId)"
    }

    /// A sync of `key` succeeded within `freshness` and none is in flight.
    func isFresh(_ key: String) -> Bool {
        guard inFlight[key] == nil, let date = lastSuccess[key] else { return false }
        return now().timeIntervalSince(date) < freshness
    }

    /// Runs `body`, or joins the run of `key` already in flight. A success
    /// marks `key` fresh; a failure clears it.
    func run(_ key: String, _ body: @escaping @Sendable () async throws -> Void) async throws {
        if let running = inFlight[key] {
            try await running.value
            return
        }
        let task = Task { try await body() }
        inFlight[key] = task
        do {
            try await task.value
            inFlight[key] = nil
            lastSuccess[key] = now()
        } catch {
            inFlight[key] = nil
            lastSuccess[key] = nil
            throw error
        }
    }
}

extension AppleAccountConnection: StoresCoreConnecting {}
extension GooglePlayAccountConnection: StoresCoreConnecting {}
