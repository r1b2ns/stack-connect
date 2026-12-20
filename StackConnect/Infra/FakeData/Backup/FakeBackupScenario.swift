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
///
/// `-StackFakeBackupIncoming plain|protected` (`FakeBackupIncomingFile`):
/// at launch, exports the fake data to a backup (`protected`: password
/// `Northwind-Backup-2026`) and opens it as if it came from Files, so the
/// import runs without moving a file. With an empty fake store
/// (`-StackFakeDataEmpty YES`) the file of an earlier launch is opened
/// instead: the import onto a fresh device.
enum FakeBackupScenario: String, CaseIterable, Sendable {
    case missingCredential
    case writeFailure
    case newerSchema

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

/// `-StackFakeBackupIncoming plain|protected`.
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
        return raw == "plain" || raw == "protected" ? raw : nil
    }

    private static var delivered = false

    /// Builds (or reuses) the file and hands it to `presenter`, once per
    /// launch.
    static func deliverIfAsked(to presenter: BackupImportPresenter, storage: PersistentStorable = SwiftDataStorable.shared) async {
        guard !delivered, let mode else { return }
        delivered = true
        let directory = URL.documentsDirectory.appending(path: "FakeBackups", directoryHint: .isDirectory)
        let target = directory.appending(path: "fake-\(mode).scbackup")
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        if !accounts.isEmpty {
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

    func export(_ request: BackupExportRequest) async throws -> BackupExportResult {
        if !Self.hasFailed {
            Self.hasFailed = true
            Log.print.notice("[FakeData] Backup export: scripted write failure")
            throw BackupExportError.writeFailed
        }
        return try await base.export(request)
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
#endif
