#if DEBUG
import Foundation

/// The full backup's failure paths in the DEBUG fake data mode
/// (`-StackFakeData YES`), for the cases a person can't reach by hand
/// there. Only with the fake data mode itself; compiled out of Release.
///
/// `-StackFakeBackupScenario <value>`:
/// - `missingCredential`: the export finds no credentials for the Firebase
///   account ("Some accounts can't go in the backup").
/// - `writeFailure`: the first export of the launch fails to write the
///   file ("Could not create the backup"); Try again works.
/// - `newerSchema`: every backup opened reads as written by a newer app
///   ("Update StackConnect").
/// - `restoreFailure`: the first import of the launch can't write anything
///   ("Import stopped. Nothing was changed on this iPhone."); Try again
///   works.
/// - `itemFailure`: saving the first account of each import fails (its
///   keychain entry is put back): the result lists it as not imported.
/// - `firstSyncFailure`: the first imported account with keys fails its
///   first sync: "Needs attention" with Reconnect (or "check it in
///   Settings › Accounts" for a key file).
///
/// `-StackFakeBackupPush on|sync|permission|subscription|service`
/// (`FakeBackupPushState`): every import result says the backup brought push
/// settings and the reconnector answers that state ("Alerts come back when
/// your subscription is active"…). Nothing reaches the push service.
///
/// `-StackFakeBackupStepPause <seconds>` (`FakeBackupStepPause`): each
/// finished step (and account) of the export and import progress screens
/// stays that long, so the screens can be watched (with `itemFailure`: a
/// failing account).
///
/// `-StackFakeBackupIncoming plain|protected` (`FakeBackupIncomingFile`):
/// at launch, exports the fake data to a backup (`protected`: password
/// `Northwind-Backup-2026`) and opens it as if it came from Files, so the
/// import runs without moving a file. The file carries the `marketing`
/// onboarding role when none is set. With an empty fake store
/// (`-StackFakeDataEmpty YES`) the file of an earlier launch is opened
/// instead: the import onto a fresh device.
enum FakeBackupScenario: String, CaseIterable, Sendable {
    case missingCredential
    case writeFailure
    case newerSchema
    case restoreFailure
    case itemFailure
    case firstSyncFailure

    static let argumentKey = "StackFakeBackupScenario"

    /// The scenario this process was launched with; `nil` outside the fake
    /// data mode or without the argument.
    static let current: FakeBackupScenario? = {
        guard FakeDataMode.current.isEnabled else { return nil }
        return FakeBackupScenario(arguments: ProcessInfo.processInfo.arguments)
    }()

    /// `-StackFakeBackupScenario value` (last occurrence wins, case
    /// insensitive); `nil` when absent or unknown.
    init?(arguments: [String]) {
        var raw: String?
        for (index, argument) in arguments.enumerated() where argument == "-\(Self.argumentKey)" {
            let next = arguments.index(after: index)
            if next < arguments.endIndex { raw = arguments[next] }
        }
        guard let raw = raw?.trimmingCharacters(in: .whitespaces).lowercased(),
              let scenario = Self.allCases.first(where: { $0.rawValue.lowercased() == raw }) else { return nil }
        self = scenario
    }
}

// MARK: - Incoming file

/// `-StackFakeBackupIncoming plain|protected|scexport`. `scexport` hands
/// the import flow a per-account `.scexport` file, as if it was picked with
/// Choose File ("This file is not a backup").
@MainActor
enum FakeBackupIncomingFile {

    static let argumentKey = "StackFakeBackupIncoming"
    /// The password of a `protected` file.
    static let password = "Northwind-Backup-2026"

    /// `plain` or `protected`; `nil` outside the fake data mode or without
    /// the argument.
    static var mode: String? {
        guard FakeDataMode.current.isEnabled else { return nil }
        let arguments = ProcessInfo.processInfo.arguments
        var raw: String?
        for (index, argument) in arguments.enumerated() where argument == "-\(argumentKey)" {
            let next = arguments.index(after: index)
            if next < arguments.endIndex { raw = arguments[next].lowercased() }
        }
        return ["plain", "protected", "scexport"].contains(raw ?? "") ? raw : nil
    }

    private static var delivered = false

    /// Builds (or reuses) the file and hands it to `presenter`, once per
    /// launch.
    static func deliverIfAsked(to presenter: BackupImportPresenter, storage: PersistentStorable = SwiftDataStorable.shared) async {
        guard !delivered, let mode else { return }
        delivered = true
        let directory = URL.documentsDirectory.appending(path: "FakeBackups", directoryHint: .isDirectory)
        if mode == "scexport" {
            deliverAccountExport(to: presenter, directory: directory)
            return
        }
        let target = directory.appending(path: "fake-\(mode).scbackup")
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        if !accounts.isEmpty {
            // The backup carries a role, as a real one made after an
            // onboarding does: a restore in the onboarding pre-selects it.
            let preferences = UserDefaultsStorable()
            if preferences.string(forKey: OnboardingProfile.storageKey) == nil {
                preferences.set(OnboardingProfile.marketing.rawValue, forKey: OnboardingProfile.storageKey)
            }
            do {
                let result = try await BackupExporter.live(storage: storage)
                    .export(BackupExportRequest(selection: .everything, password: mode == "protected" ? password : nil))
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: result.fileURL, to: target)
            } catch {
                Log.print.error("[FakeData] The incoming backup could not be built: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        guard FileManager.default.fileExists(atPath: target.path()) else {
            Log.print.notice("[FakeData] No incoming backup to open: launch once with fake accounts first")
            return
        }
        Log.print.notice("[FakeData] Opening the fake incoming backup (\(mode, privacy: .public))")
        presenter.receive(target)
    }

    /// A per-account export (only its extension matters to the import
    /// flow), opened in the flow as a picked file would be.
    private static func deliverAccountExport(to presenter: BackupImportPresenter, directory: URL) {
        let target = directory.appending(path: "fake-account.scexport")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("SCEX-fake".utf8).write(to: target, options: .atomic)
        } catch {
            Log.print.error("[FakeData] The fake .scexport could not be written: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard FeatureFlags.shared.isEnabled(.fullBackup) else { return }
        Log.print.notice("[FakeData] Opening a fake .scexport in the backup import")
        presenter.request = BackupImportRequest(source: .openFile, fileURL: target)
    }
}

// MARK: - Export

/// `missingCredential`: the Firebase accounts have no credentials.
@MainActor
struct FakeBackupCredentialsReader: BackupCredentialsReading {
    let base: BackupCredentialsReading

    func credentials(for account: AccountModel) -> BackupCredentials {
        account.providerType == .firebase ? .missing : base.credentials(for: account)
    }
}

/// `writeFailure`: the first export of the launch fails.
@MainActor
final class FakeBackupExporter: BackupExporting {
    private let base: BackupExporting
    private static var hasFailed = false

    init(base: BackupExporting) {
        self.base = base
    }

    func export(_ request: BackupExportRequest, progress: BackupExportProgressHandler?) async throws -> BackupExportResult {
        if !Self.hasFailed {
            Self.hasFailed = true
            Log.print.notice("[FakeData] Backup export: scripted write failure")
            throw BackupExportError.writeFailed
        }
        return try await base.export(request, progress: progress)
    }
}

// MARK: - Import

/// `newerSchema`: a file that opens reads as written by a newer app.
@MainActor
struct FakeBackupReader: BackupReading {
    let base: BackupReading
    let scenario: FakeBackupScenario

    func load(from url: URL) throws -> BackupFile {
        try base.load(from: url)
    }

    func open(_ file: BackupFile, password: String) async throws -> BackupPreview {
        let preview = try await base.open(file, password: password)
        if scenario == .newerSchema {
            Log.print.notice("[FakeData] Backup import: scripted newer schema")
            throw BackupReadError.newerSchema(BackupPayload.currentSchemaVersion + 1)
        }
        return preview
    }
}
// MARK: - Restore

/// `restoreFailure`: the first restore of the launch writes nothing.
@MainActor
final class FakeBackupRestorer: BackupRestoring {
    private let base: BackupRestoring
    private static var hasFailed = false

    init(base: BackupRestoring) {
        self.base = base
    }

    func restore(_ preview: BackupPreview, selection: BackupImportSelection,
                 progress: BackupRestoreProgressHandler?) async -> BackupImportReport {
        guard !Self.hasFailed else { return await base.restore(preview, selection: selection, progress: progress) }
        Self.hasFailed = true
        Log.print.notice("[FakeData] Backup import: scripted storage failure, nothing written")
        var report = BackupImportReport()
        report.accounts = preview.accounts.filter { selection.accountIds.contains($0.id) }.map {
            BackupImportedAccount(fileId: $0.id, name: $0.account.name, provider: $0.account.providerType,
                                  outcome: .failed(.storage), account: nil, needsSignIn: $0.needsSignIn,
                                  choice: $0.existingAccount == nil ? nil : selection.choice(for: $0.id))
        }
        report.sections = preview.dataItems.filter(selection.dataItems.contains).map {
            BackupImportedSection(item: $0, outcome: .failed(.storage))
        }
        report.stoppedWithoutChanges = true
        return report
    }
}

/// `itemFailure`: the first account save of each restore fails.
/// `@unchecked Sendable`: the only mutable state is behind `lock`.
final class FakeFailingAccountStorage: PersistentStorable, @unchecked Sendable {
    private let base: PersistentStorable
    private let lock = NSLock()
    private var failedOnce = false

    init(base: PersistentStorable) {
        self.base = base
    }

    /// `true` the first time only.
    private func takeFailure() -> Bool {
        lock.withLock {
            defer { failedOnce = true }
            return !failedOnce
        }
    }

    func save<T: Codable>(_ item: T, id: String) async throws {
        if T.self == AccountModel.self, takeFailure() {
            throw CocoaError(.fileWriteUnknown)
        }
        try await base.save(item, id: id)
    }

    func fetch<T: Codable>(_ type: T.Type, id: String) async throws -> T? { try await base.fetch(type, id: id) }
    func fetchAll<T: Codable>(_ type: T.Type) async throws -> [T] { try await base.fetchAll(type) }
    func delete<T: Codable>(_ type: T.Type, id: String) async throws { try await base.delete(type, id: id) }
    func deleteAll<T: Codable>(_ type: T.Type) async throws { try await base.deleteAll(type) }
    func saveRecords(_ records: [PersistedRecord], typeName: String) async throws { try await base.saveRecords(records, typeName: typeName) }
    func fetchRecords(typeName: String, accountId: String) async throws -> [PersistedRecord] {
        try await base.fetchRecords(typeName: typeName, accountId: accountId)
    }
    func fetchRecord(typeName: String, id: String) async throws -> PersistedRecord? { try await base.fetchRecord(typeName: typeName, id: id) }
    func deleteRecords(typeName: String, accountId: String, exceptIds: Set<String>) async throws {
        try await base.deleteRecords(typeName: typeName, accountId: accountId, exceptIds: exceptIds)
    }
    func deleteRecords(typeName: String, ids: Set<String>) async throws { try await base.deleteRecords(typeName: typeName, ids: ids) }
    func replaceRecords(
        _ records: [PersistedRecord],
        typeName: String,
        accountId: String,
        isInSlice: @Sendable (PersistedRecord) -> Bool
    ) async throws {
        try await base.replaceRecords(records, typeName: typeName, accountId: accountId, isInSlice: isInSlice)
    }
    func deleteAllRecords(accountId: String) async throws { try await base.deleteAllRecords(accountId: accountId) }
}

/// `firstSyncFailure`: the first account checked fails its first sync.
@MainActor
struct FakeBackupSyncChecker: BackupImportSyncChecking {
    let base: BackupImportSyncChecking

    func failedAccountIds(among accountIds: [String]) async -> Set<String> {
        var failed = await base.failedAccountIds(among: accountIds)
        if let first = accountIds.first {
            Log.print.notice("[FakeData] Backup import: scripted first sync failure")
            failed.insert(first)
        }
        return failed
    }
}

// MARK: - Push

/// `-StackFakeBackupPush <state>`: the push state of the import result.
enum FakeBackupPushState: String, CaseIterable, Sendable {
    case on
    case sync
    case permission
    case subscription
    case service

    static let argumentKey = "StackFakeBackupPush"

    /// `nil` outside the fake data mode or without (or with an unknown)
    /// argument.
    static let current: FakeBackupPushState? = {
        guard FakeDataMode.current.isEnabled else { return nil }
        let arguments = ProcessInfo.processInfo.arguments
        var raw: String?
        for (index, argument) in arguments.enumerated() where argument == "-\(argumentKey)" {
            let next = arguments.index(after: index)
            if next < arguments.endIndex { raw = arguments[next].lowercased() }
        }
        return raw.flatMap(FakeBackupPushState.init(rawValue:))
    }()

    var outcome: BackupPushReconnectOutcome {
        switch self {
        case .on:           return .reconnected(remaining: 0)
        case .sync:         return .reconnected(remaining: 2)
        case .permission:   return .waitingForIdentity
        case .subscription: return .waitingForSubscription
        case .service:      return .waitingForService
        }
    }
}

/// Answers `FakeBackupPushState.current`; stores nothing.
@MainActor
final class FakeBackupPushReconnector: BackupPushReconnecting {
    private let state: FakeBackupPushState

    init(state: FakeBackupPushState) {
        self.state = state
    }

    func save(_ pending: BackupPendingPush) async {}

    func reconnect() async -> BackupPushReconnectOutcome {
        Log.print.notice("[FakeData] Backup push: scripted \(self.state.rawValue, privacy: .public)")
        return state.outcome
    }
}

/// With `FakeBackupPushState`: every report says push settings were queued.
@MainActor
struct FakeBackupPushRestorer: BackupRestoring {
    let base: BackupRestoring

    func restore(_ preview: BackupPreview, selection: BackupImportSelection,
                 progress: BackupRestoreProgressHandler?) async -> BackupImportReport {
        var report = await base.restore(preview, selection: selection, progress: progress)
        if !report.stoppedWithoutChanges { report.hasPendingPush = true }
        return report
    }
}

// MARK: - Progress pacing

/// `-StackFakeBackupStepPause <seconds>`.
enum FakeBackupStepPause {
    static let argumentKey = "StackFakeBackupStepPause"

    /// `nil` outside the fake data mode or without a valid argument.
    static let current: TimeInterval? = {
        guard FakeDataMode.current.isEnabled else { return nil }
        let arguments = ProcessInfo.processInfo.arguments
        var raw: String?
        for (index, argument) in arguments.enumerated() where argument == "-\(argumentKey)" {
            let next = arguments.index(after: index)
            if next < arguments.endIndex { raw = arguments[next] }
        }
        guard let raw, let seconds = TimeInterval(raw), seconds >= 0 else { return nil }
        return min(seconds, 10)
    }()
}
#endif
