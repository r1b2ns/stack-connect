import Foundation

/// Favorite / archived marks of apps restored from a backup, waiting for
/// their cache rows (plan `full-backup.md` §6.5): the `AppModel` and
/// `GooglePlayAppItem` caches are not backed up, so the marks are applied
/// once the first sync of their account wrote the rows. Entries expire
/// after 30 days. Stored under `backup.pendingAppFlags`.
struct BackupPendingAppFlags: Codable, Equatable, Sendable {

    struct Entry: Codable, Equatable, Sendable {
        var flags: BackupAppFlagsDTO
        var addedAt: Date
    }

    static let storageId = "backup.pendingAppFlags"
    /// How long an entry waits for its account's first sync.
    static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    var entries: [Entry]
}

/// Keeps the pending marks and applies them after a sync.
@MainActor
protocol BackupPendingAppFlagsStoring {
    /// Adds `flags` (already remapped to this device's account ids).
    func add(_ flags: [BackupAppFlagsDTO]) async throws
    /// Applies the marks whose cache rows exist now, drops the expired
    /// ones, keeps the rest. Returns how many were applied.
    @discardableResult
    func applyPending() async -> Int
}

@MainActor
struct BackupPendingAppFlagsStore: BackupPendingAppFlagsStoring {

    private let storage: PersistentStorable
    private let now: () -> Date

    init(storage: PersistentStorable, now: @escaping () -> Date = Date.init) {
        self.storage = storage
        self.now = now
    }

    func add(_ flags: [BackupAppFlagsDTO]) async throws {
        guard !flags.isEmpty else { return }
        var pending = (try? await storage.fetch(BackupPendingAppFlags.self, id: BackupPendingAppFlags.storageId)) ?? nil
            ?? BackupPendingAppFlags(entries: [])
        let date = now()
        for flag in flags {
            pending.entries.removeAll { $0.flags.store == flag.store && $0.flags.accountId == flag.accountId && $0.flags.appId == flag.appId }
            pending.entries.append(BackupPendingAppFlags.Entry(flags: flag, addedAt: date))
        }
        try await storage.save(pending, id: BackupPendingAppFlags.storageId)
    }

    @discardableResult
    func applyPending() async -> Int {
        guard let pending = (try? await storage.fetch(BackupPendingAppFlags.self, id: BackupPendingAppFlags.storageId)) ?? nil,
              !pending.entries.isEmpty else { return 0 }
        let date = now()
        var remaining: [BackupPendingAppFlags.Entry] = []
        var applied = 0
        var playLists: [String: [GooglePlayAppItem]] = [:]
        var changedPlayAccounts: Set<String> = []

        for entry in pending.entries {
            guard date.timeIntervalSince(entry.addedAt) < BackupPendingAppFlags.lifetime else { continue }
            let flags = entry.flags
            switch flags.store {
            case .appStore:
                let id = "\(flags.accountId).\(flags.appId)"
                guard var app = (try? await storage.fetch(AppModel.self, id: id)) ?? nil else {
                    remaining.append(entry)
                    continue
                }
                app.isFavorite = flags.isFavorite
                app.isArchived = flags.isArchived
                if (try? await storage.save(app, id: id)) != nil {
                    applied += 1
                } else {
                    remaining.append(entry)
                }
            case .googlePlay:
                if playLists[flags.accountId] == nil {
                    playLists[flags.accountId] = (try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: flags.accountId))) ?? nil
                }
                guard var items = playLists[flags.accountId],
                      let index = items.firstIndex(where: { $0.packageName == flags.appId }) else {
                    remaining.append(entry)
                    continue
                }
                items[index].isFavorite = flags.isFavorite
                items[index].isArchived = flags.isArchived
                playLists[flags.accountId] = items
                changedPlayAccounts.insert(flags.accountId)
                applied += 1
            }
        }
        for accountId in changedPlayAccounts {
            if let items = playLists[accountId] {
                try? await storage.save(items, id: GooglePlayAppItem.cacheKey(accountId: accountId))
            }
        }

        do {
            if remaining.isEmpty {
                try await storage.delete(BackupPendingAppFlags.self, id: BackupPendingAppFlags.storageId)
            } else if remaining != pending.entries {
                try await storage.save(BackupPendingAppFlags(entries: remaining), id: BackupPendingAppFlags.storageId)
            }
        } catch {
            Log.print.error("[Backup] Pending app marks not updated: \(error.localizedDescription, privacy: .public)")
        }
        if applied > 0 {
            Log.print.info("[Backup] Applied \(applied) restored app mark(s) after a sync, \(remaining.count) still waiting")
        }
        return applied
    }
}
