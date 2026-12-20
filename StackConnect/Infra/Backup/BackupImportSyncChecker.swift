import Foundation

/// Runs the first sync of the restored accounts and tells which failed
/// (an expired token, a revoked key): the result screen lists them under
/// "Needs attention".
@MainActor
protocol BackupImportSyncChecking {
    func failedAccountIds(among accountIds: [String]) async -> Set<String>
}

/// A full sync, then each account's `SyncMetadata` (`sync.account.<id>`):
/// an account whose last sync stored an error failed. Errors are never
/// read out loud: only whether there was one.
@MainActor
struct BackupImportSyncChecker: BackupImportSyncChecking {

    private let storage: PersistentStorable
    private let runSync: () async -> Void

    init(
        storage: PersistentStorable = SwiftDataStorable.shared,
        runSync: (() async -> Void)? = nil
    ) {
        self.storage = storage
        self.runSync = runSync ?? { await SyncService.shared.syncAll(trigger: .foreground, screen: nil).value }
    }

    func failedAccountIds(among accountIds: [String]) async -> Set<String> {
        guard !accountIds.isEmpty else { return [] }
        await runSync()
        var failed: Set<String> = []
        for id in accountIds {
            if let metadata = (try? await storage.fetch(SyncMetadata.self, id: "sync.account.\(id)")) ?? nil,
               metadata.lastError != nil {
                failed.insert(id)
            }
        }
        if !failed.isEmpty {
            Log.print.notice("[Backup] \(failed.count, privacy: .public) restored account(s) failed their first sync")
        }
        return failed
    }

    /// The checker of this build (wrapped by the DEBUG fake data mode's
    /// `firstSyncFailure`).
    static func live() -> any BackupImportSyncChecking {
        let checker = BackupImportSyncChecker()
        #if DEBUG
        if FakeBackupScenario.current == .firstSyncFailure {
            return FakeBackupSyncChecker(base: checker)
        }
        #endif
        return checker
    }
}
