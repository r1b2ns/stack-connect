import Foundation

// MARK: - File

/// A picked or received backup file, read into memory (the security-scoped
/// URL is let go right away).
struct BackupFile: Equatable, Sendable {
    let data: Data
    /// Shown on the password screen; never logged.
    let fileName: String
}

// MARK: - Errors

/// Why a file can't be previewed (plan §6.6). Nothing was written.
enum BackupReadError: Error, Equatable {
    /// The file can't be read, isn't a StackConnect file, or is damaged.
    case unreadable
    /// The empty password didn't open it: the file has a password.
    case passwordRequired
    /// The password typed didn't open it (or the file is damaged: AES-GCM
    /// can't tell them apart).
    case wrongPassword
    /// A per-account `.scexport`, not a backup. `fileURL` is a copy in the
    /// temporary folder, for the per-account import (`AccountImporter`).
    case accountExport(fileURL: URL)
    /// Written by a newer version of the app.
    case newerSchema(Int)
}

// MARK: - Protocol

@MainActor
protocol BackupReading {
    /// Reads `url` (security-scoped when picked or received). A `.scexport`
    /// throws `accountExport` right away: it always has a password, and the
    /// per-account import asks for it.
    func load(from url: URL) throws -> BackupFile
    /// Decrypts (`""` for a file without password, plan D1), decodes,
    /// validates and compares the file with this device. Writes nothing.
    func open(_ file: BackupFile, password: String) async throws -> BackupPreview
}

// MARK: - Implementation

/// URL (+ password) → `BackupPreview` (plan `full-backup.md` §4.1, §5.1,
/// §6.1): decrypt, decode, validate and compare with this device. Writes
/// nothing to storage or the keychain.
///
/// - The PBKDF2 key derivation runs in a detached task that only sees the
///   file's bytes and the password, off the main actor.
/// - The decrypted payload is never printed (`logsPayload: false`).
/// - Duplicates use the per-account import's credential comparison
///   (`AccountCredentialValidator`), so both imports agree on what "the
///   same account" is.
/// - Accounts of a store this build can't add are left out and never named
///   (same rule as `AccountImporter`).
@MainActor
struct BackupReader: BackupReading {

    typealias Decryptor = @Sendable (Data, String) throws -> String

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let featureFlags: FeatureFlags
    private let temporaryDirectory: URL
    private let decrypt: Decryptor

    init(
        storage: PersistentStorable,
        keychain: KeyStorable,
        featureFlags: FeatureFlags = .shared,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        decrypt: @escaping Decryptor = { try AccountCrypto.decrypt(data: $0, password: $1, logsPayload: false) }
    ) {
        self.storage = storage
        self.keychain = keychain
        self.featureFlags = featureFlags
        self.temporaryDirectory = temporaryDirectory
        self.decrypt = decrypt
    }

    func load(from url: URL) throws -> BackupFile {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            Log.print.error("[Backup] A picked file could not be read: \(error.localizedDescription, privacy: .public)")
            throw BackupReadError.unreadable
        }
        guard !data.isEmpty else { throw BackupReadError.unreadable }
        if url.pathExtension.lowercased() == "scexport" {
            throw BackupReadError.accountExport(fileURL: try copyAccountExport(data))
        }
        return BackupFile(data: data, fileName: url.lastPathComponent)
    }

    func open(_ file: BackupFile, password: String) async throws -> BackupPreview {
        let decrypt = self.decrypt
        let data = file.data
        let json: String
        do {
            json = try await Task.detached(priority: .userInitiated) {
                try decrypt(data, password)
            }.value
        } catch let error as AccountCryptoError {
            switch error {
            case .invalidPassword, .decryptionFailed:
                throw password.isEmpty ? BackupReadError.passwordRequired : BackupReadError.wrongPassword
            case .invalidFileFormat, .unsupportedVersion, .encryptionFailed, .keyDerivationFailed:
                Log.print.notice("[Backup] A file could not be decrypted: not a StackConnect file or damaged")
                throw BackupReadError.unreadable
            }
        } catch {
            throw BackupReadError.unreadable
        }

        let payload: BackupPayload
        do {
            payload = try BackupPayload.decode(from: Data(json.utf8))
        } catch BackupPayloadError.notABackup(let isAccountExport) where isAccountExport {
            throw BackupReadError.accountExport(fileURL: try copyAccountExport(file.data))
        } catch BackupPayloadError.newerSchemaVersion(let version) {
            Log.print.notice("[Backup] The file was written by a newer app (schema \(version, privacy: .public))")
            throw BackupReadError.newerSchema(version)
        } catch {
            throw BackupReadError.unreadable
        }

        let preview = await makePreview(payload)
        let accountCount = preview.accounts.count
        let alreadyHere = preview.accounts.filter(\.isAlreadyHere).count
        let hidden = preview.hiddenAccountCount
        let sectionCount = payload.includedSections.count
        Log.print.info("[Backup] Opened a backup: \(sectionCount) sections, \(accountCount) accounts (\(alreadyHere) already here, \(hidden) hidden)")
        return preview
    }

    // MARK: - Preview

    private func makePreview(_ payload: BackupPayload) async -> BackupPreview {
        let stored = (try? await storage.fetchAll(AccountModel.self)) ?? []
        var accounts: [BackupPreviewAccount] = []
        var hidden = 0
        for entry in payload.sections.accounts ?? [] {
            let provider = entry.account.providerType
            // Never named: the copy doesn't say which store is missing.
            guard featureFlags.canAddAccounts(of: provider) else {
                hidden += 1
                continue
            }
            accounts.append(compare(entry, with: stored.filter { $0.providerType == provider }))
        }
        return BackupPreview(payload: payload, accounts: accounts, hiddenAccountCount: hidden)
    }

    /// "Already here", "Sign in again" or unusable.
    private func compare(_ entry: BackupAccountDTO, with sameProvider: [AccountModel]) -> BackupPreviewAccount {
        guard !entry.needsSignIn, let credentials = entry.credentials else {
            // A personal login has no credentials to compare: the same
            // store, sign-in method and name is the same account.
            let existing = entry.needsSignIn
                ? sameProvider.first { $0.authMethod == entry.account.authMethod && $0.name == entry.account.name }
                : nil
            return BackupPreviewAccount(entry: entry, existingAccount: existing, isUnusable: !entry.needsSignIn)
        }
        let validator = AccountCredentialValidator(keychain: keychain)
        switch validator.validate(credentials, providerType: entry.account.providerType, accountName: entry.account.name,
                                  existingAccounts: sameProvider, allowsCodeHosts: true) {
        case .success:
            return BackupPreviewAccount(entry: entry, existingAccount: nil, isUnusable: false)
        case .failure(let error) where error.reason == .duplicate:
            // The validator names the duplicate in its message only: find it
            // by asking about each candidate alone.
            let existing = sameProvider.first { candidate in
                if case .failure(let error) = validator.validate(credentials, providerType: entry.account.providerType,
                                                                  accountName: entry.account.name, existingAccounts: [candidate],
                                                                  allowsCodeHosts: true) {
                    return error.reason == .duplicate
                }
                return false
            }
            return BackupPreviewAccount(entry: entry, existingAccount: existing, isUnusable: false)
        case .failure:
            Log.print.notice("[Backup] An account of the file has unusable credentials")
            return BackupPreviewAccount(entry: entry, existingAccount: nil, isUnusable: true)
        }
    }

    // MARK: - Helpers

    /// A copy of a `.scexport` in the temporary folder: the per-account
    /// import reads it later, after the picked URL's access is gone.
    private func copyAccountExport(_ data: Data) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).scexport")
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            Log.print.error("[Backup] An account file could not be copied: \(error.localizedDescription, privacy: .public)")
            throw BackupReadError.unreadable
        }
        return url
    }
}

extension BackupReader {

    /// The reader over the app's real stores (wrapped by the DEBUG fake
    /// data mode's scenarios, `FakeBackupScenario`).
    static func live(
        storage: PersistentStorable = SwiftDataStorable.shared,
        keychain: KeyStorable = KeychainStorable.shared
    ) -> any BackupReading {
        let reader = BackupReader(storage: storage, keychain: keychain)
        #if DEBUG
        if let scenario = FakeBackupScenario.current {
            return FakeBackupReader(base: reader, scenario: scenario)
        }
        #endif
        return reader
    }
}
