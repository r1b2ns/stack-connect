import Foundation

// MARK: - Request / Result

/// What the user chose on the export screen.
struct BackupExportRequest: Equatable, Sendable {
    let selection: BackupSelection
    /// `nil` or empty: no password (plan D1), the payload is encrypted with
    /// an empty password, so any StackConnect can open it.
    let password: String?

    init(selection: BackupSelection, password: String?) {
        self.selection = selection
        self.password = password
    }

    var isPasswordProtected: Bool {
        !(password ?? "").isEmpty
    }
}

/// A written backup file.
struct BackupExportResult: Equatable, Sendable {
    /// The `.scbackup` file in the temporary directory. The caller hands it
    /// to the share sheet and deletes it when the sheet closes.
    let fileURL: URL
    let summary: BackupExportSummary
    let byteCount: Int
}

// MARK: - Errors

/// Why no file was written. Logged only; never carries credential material.
enum BackupExportError: Error, Equatable {
    /// No section selected.
    case nothingSelected
    /// Stored data couldn't be read.
    case readFailed
    case serializationFailed
    case encryptionFailed
    /// The file couldn't be written.
    case writeFailed
}

// MARK: - Protocol

@MainActor
protocol BackupExporting {
    /// Builds the payload of `request.selection`, encrypts it and writes the
    /// `.scbackup` file, reporting each step (`BackupExportStep`).
    func export(_ request: BackupExportRequest, progress: BackupExportProgressHandler?) async throws -> BackupExportResult
}

extension BackupExporting {
    func export(_ request: BackupExportRequest) async throws -> BackupExportResult {
        try await export(request, progress: nil)
    }
}

// MARK: - Implementation

/// Selection + optional password → `BackupPayload` JSON → `AccountCrypto`
/// (the `.scexport` container, unchanged) → `StackConnect-<yyyy-MM-dd>.scbackup`
/// in `directory` (plan `full-backup.md` §4, §5.1). Mirrors `AccountExporter`.
///
/// The PBKDF2 key derivation (600 000 rounds) runs in a detached task that
/// only sees the JSON and the password, off the main actor.
@MainActor
struct BackupExporter: BackupExporting {

    private let snapshotBuilder: BackupSnapshotBuilding
    private let directory: URL
    private let now: () -> Date
    private let encrypt: @Sendable (String, String) throws -> Data

    init(
        snapshotBuilder: BackupSnapshotBuilding,
        directory: URL = FileManager.default.temporaryDirectory,
        now: @escaping () -> Date = Date.init,
        encrypt: @escaping @Sendable (String, String) throws -> Data = { try AccountCrypto.encrypt(json: $0, password: $1) }
    ) {
        self.snapshotBuilder = snapshotBuilder
        self.directory = directory
        self.now = now
        self.encrypt = encrypt
    }

    func export(_ request: BackupExportRequest, progress: BackupExportProgressHandler?) async throws -> BackupExportResult {
        guard !request.selection.sections.isEmpty else { throw BackupExportError.nothingSelected }

        let snapshot: BackupSnapshot
        do {
            snapshot = try await snapshotBuilder.build(request.selection, passwordProtected: request.isPasswordProtected, progress: progress)
        } catch {
            throw BackupExportError.readFailed
        }

        guard let jsonData = try? snapshot.payload.encoded(),
              let json = String(data: jsonData, encoding: .utf8) else {
            Log.print.error("[Backup] The backup payload could not be serialized")
            throw BackupExportError.serializationFailed
        }

        progress?(.started(.encrypting))
        // An unprotected backup is encrypted with an empty password (D1).
        let password = request.isPasswordProtected ? (request.password ?? "") : ""
        let encrypt = self.encrypt
        let encrypted: Data
        do {
            encrypted = try await Task.detached(priority: .userInitiated) {
                try encrypt(json, password)
            }.value
        } catch {
            Log.print.error("[Backup] The backup could not be encrypted: \(error.localizedDescription, privacy: .public)")
            throw BackupExportError.encryptionFailed
        }

        progress?(.finished(.encrypting))

        progress?(.started(.saving))
        let fileURL = directory.appendingPathComponent(BackupFileType.fileName(for: now()))
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try encrypted.write(to: fileURL, options: [.atomic, .completeFileProtection])
        } catch {
            Log.print.error("[Backup] The backup file could not be written: \(error.localizedDescription, privacy: .public)")
            throw BackupExportError.writeFailed
        }

        progress?(.finished(.saving, count: encrypted.count))
        Log.print.info("[Backup] Wrote a backup file (\(encrypted.count) bytes, password: \(request.isPasswordProtected, privacy: .public))")
        return BackupExportResult(fileURL: fileURL, summary: snapshot.summary, byteCount: encrypted.count)
    }
}

extension BackupExporter {

    /// The exporter over the app's real stores (wrapped by the DEBUG fake
    /// data mode's scenarios, `FakeBackupScenario`).
    static func live(
        storage: PersistentStorable = SwiftDataStorable.shared,
        keychain: KeyStorable = KeychainStorable.shared
    ) -> any BackupExporting {
        let exporter = BackupExporter(snapshotBuilder: BackupSnapshotBuilder(
            storage: storage,
            credentialsReader: liveCredentialsReader(keychain: keychain),
            preferences: UserDefaultsStorable(),
            collapseStore: AccountGroupCollapseStore(defaults: UserDefaultsStorable.sharedDefaults),
            iconStore: StackProjectIconFileStore.shared,
            authenticatorStore: AuthenticatorStore.shared,
            pushHooks: .live
        ))
        #if DEBUG
        if FakeBackupScenario.current == .writeFailure {
            return FakeBackupExporter(base: exporter)
        }
        #endif
        return exporter
    }

    /// The credentials reader over the keychain (DEBUG fake data mode:
    /// `missingCredential` drops the Firebase accounts' credentials).
    static func liveCredentialsReader(keychain: KeyStorable = KeychainStorable.shared) -> any BackupCredentialsReading {
        let reader = BackupCredentialsReader(keychain: keychain)
        #if DEBUG
        if FakeBackupScenario.current == .missingCredential {
            return FakeBackupCredentialsReader(base: reader)
        }
        #endif
        return reader
    }
}
