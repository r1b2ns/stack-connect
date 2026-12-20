import Foundation

/// The push settings of a restored backup still to send to the relay
/// (plan `full-backup.md` §3.1 `push`, §5.1): the alert categories and the
/// followed repositories, remapped to this device's account ids. Hooks are
/// device-bound, so they are created again under this device's relay
/// identity. Stored under `backup.pendingPush`; holds no relay data.
struct BackupPendingPush: Codable, Equatable, Sendable {
    static let storageId = "backup.pendingPush"

    /// `PushAlertPreferencesRecord.categories`; `nil` once sent.
    var alertCategories: [String: Bool]?
    var watchedRepositories: [BackupWatchedRepositoryDTO]

    var isEmpty: Bool { alertCategories == nil && watchedRepositories.isEmpty }
}

/// What a reconnect run did.
enum BackupPushReconnectOutcome: Equatable, Sendable {
    /// Nothing was waiting.
    case nothingPending
    /// This device has no relay identity yet (notifications never allowed):
    /// everything waits.
    case waitingForIdentity
    /// Sent what could be sent; `remaining` items still wait (a repository
    /// whose account has not synced, the relay unreachable…).
    case reconnected(remaining: Int)
}

@MainActor
protocol BackupPushReconnecting {
    /// Keeps `pending` for the next run (merged with what already waits).
    func save(_ pending: BackupPendingPush) async
    /// Sends what waits, once this device has a relay identity. Best
    /// effort, never throwing.
    @discardableResult
    func reconnect() async -> BackupPushReconnectOutcome
}

/// Re-registers a restored backup's push settings through the existing push
/// services (plan §5.1): the alert categories through the relay client, the
/// followed repositories through `CIPushSubscriptionManaging.enable` (which
/// creates the webhooks under this device's identity). Runs after the
/// restore, at launch and after notifications are allowed; does nothing
/// until a relay identity exists. Never logs or stores the relay host.
@MainActor
final class BackupPushReconnector: BackupPushReconnecting {

    static let shared = BackupPushReconnector()

    private let injectedStorage: PersistentStorable?
    private let injectedIdentity: PushRelayIdentityStoring?
    private let injectedRelay: (any PushRelayClienting)?
    private let injectedSubscriptions: CIPushSubscriptionManaging?
    private var isRunning = false

    init(
        storage: PersistentStorable? = nil,
        identity: PushRelayIdentityStoring? = nil,
        relay: (any PushRelayClienting)? = nil,
        subscriptions: CIPushSubscriptionManaging? = nil
    ) {
        self.injectedStorage = storage
        self.injectedIdentity = identity
        self.injectedRelay = relay
        self.injectedSubscriptions = subscriptions
    }

    // Resolved on use: the DEBUG fake data mode swaps the backends at launch.
    private var storage: PersistentStorable { injectedStorage ?? SwiftDataStorable.shared }
    private var identity: PushRelayIdentityStoring { injectedIdentity ?? PushRelayIdentityStore() }
    private var relay: any PushRelayClienting { injectedRelay ?? BackendEnvironment.pushRelay }
    private var subscriptions: CIPushSubscriptionManaging { injectedSubscriptions ?? CIPushSubscriptionService.shared }

    func save(_ pending: BackupPendingPush) async {
        guard !pending.isEmpty else { return }
        var merged = await load() ?? BackupPendingPush(alertCategories: nil, watchedRepositories: [])
        if let categories = pending.alertCategories { merged.alertCategories = categories }
        for repository in pending.watchedRepositories {
            merged.watchedRepositories.removeAll { $0.accountId == repository.accountId && $0.repositoryId == repository.repositoryId }
            merged.watchedRepositories.append(repository)
        }
        await write(merged)
    }

    @discardableResult
    func reconnect() async -> BackupPushReconnectOutcome {
        guard !isRunning else { return .nothingPending }
        guard var pending = await load(), !pending.isEmpty else { return .nothingPending }
        guard identity.identity != nil else {
            Log.print.info("[Backup] Restored push settings wait for this device's push registration")
            return .waitingForIdentity
        }
        isRunning = true
        defer { isRunning = false }

        if let categories = pending.alertCategories {
            let wanted = PushAlertPreferences(wire: categories)
            do {
                let current = try await relay.updateAlertPreferences(wanted.categories)
                await subscriptions.applyAlertPreferences(current)
                pending.alertCategories = nil
            } catch {
                Log.print.notice("[Backup] Restored alert categories not sent yet: \(error.localizedDescription, privacy: .public)")
            }
        }

        var remaining: [BackupWatchedRepositoryDTO] = []
        for watched in pending.watchedRepositories {
            guard let account = (try? await storage.fetch(AccountModel.self, id: watched.accountId)) ?? nil else {
                // The account is gone from this device: nothing to follow.
                continue
            }
            guard let repository = await repository(watched) else {
                remaining.append(watched)
                continue
            }
            do {
                _ = try await subscriptions.enable(repository: repository, account: account, scope: watched.scope)
            } catch {
                Log.print.notice("[Backup] A restored repository is not followed yet: \(error.localizedDescription, privacy: .public)")
                remaining.append(watched)
            }
        }
        pending.watchedRepositories = remaining

        await write(pending)
        let left = remaining.count + (pending.alertCategories == nil ? 0 : 1)
        Log.print.info("[Backup] Restored push settings sent, \(left) item(s) still waiting")
        return .reconnected(remaining: left)
    }

    // MARK: - Private

    /// The repository from the account's stored list (after its first
    /// sync), else from its id (GitHub, GitLab); `nil` while unknown.
    private func repository(_ watched: BackupWatchedRepositoryDTO) async -> CodeRepository? {
        if let cached = await CodeRepositoryListCache.stored(accountId: watched.accountId, storage: storage)?
            .repositories.first(where: { CodeRepository.isSameId($0.id, watched.repositoryId) }) {
            return cached
        }
        return CodeHostDeepLinkResolver.repository(fromId: watched.repositoryId)
    }

    private func load() async -> BackupPendingPush? {
        (try? await storage.fetch(BackupPendingPush.self, id: BackupPendingPush.storageId)) ?? nil
    }

    private func write(_ pending: BackupPendingPush) async {
        do {
            if pending.isEmpty {
                try await storage.delete(BackupPendingPush.self, id: BackupPendingPush.storageId)
            } else {
                try await storage.save(pending, id: BackupPendingPush.storageId)
            }
        } catch {
            Log.print.error("[Backup] Restored push settings not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
