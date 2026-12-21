import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol BackupImportViewModelProtocol: ObservableObject {
    var uiState: BackupImportUiState { get set }

    /// "Choose File": shows the file picker.
    func chooseFile()
    /// The picker closed with a file: reads it. Returns the preview when it
    /// opened without a password.
    func filePicked(_ url: URL) async -> BackupPreview?
    func filePickerCancelled()
    func filePickerFailed()
    /// A file received from outside the app (`onOpenURL`), opened once.
    func openIncomingFile(_ url: URL) async -> BackupPreview?
    /// Password screen: "Open". Returns the preview when the password is right.
    func openWithPassword() async -> BackupPreview?
    /// Password screen: "Cancel", back to "Choose file".
    func cancelPassword()
    /// "Another File" (wrong password, forgot password, alerts).
    func anotherFile()
    func forgotPassword()
    func dismissForgotPassword()
    /// Forgot password: "Connect Accounts Manually" (tracked; the caller
    /// opens the wizard).
    func connectAccountsManually()
    /// "This file is not a backup": the `.scexport` to import, or `nil`
    /// (tracked; the caller opens the wizard).
    func importAccountFile() -> URL?
    /// "Update StackConnect": "Open the App Store" (tracked; the caller
    /// opens it).
    func openAppStore()
    func dismissAlert()
}

// MARK: - UiState

enum BackupImportPhase: Equatable {
    /// "Choose file".
    case pick
    /// Reading the file or trying a password (PBKDF2, under a second).
    case opening
    /// The file has a password.
    case password
}

/// The file errors with their own alert (plan §6.6).
enum BackupImportAlert: Equatable, Identifiable {
    /// A per-account `.scexport`: Import the account / Choose another file.
    case notABackup(fileURL: URL)
    /// Could not read the file: Choose another file / Cancel.
    case unreadable
    /// Written by a newer app: Open the App Store / Cancel.
    case newerSchema

    var id: String {
        switch self {
        case .notABackup:  return "notABackup"
        case .unreadable:  return "unreadable"
        case .newerSchema: return "newerSchema"
        }
    }
}

struct BackupImportUiState {
    var phase: BackupImportPhase = .pick
    /// The picked file's name, on the password screen.
    var fileName: String?
    var password = ""
    /// "Incorrect password or damaged file", under the field.
    var showsWrongPassword = false
    var showsFilePicker = false
    var showsForgotPassword = false
    var alert: BackupImportAlert?

    var canOpen: Bool {
        phase == .password && !password.isEmpty
    }
}

// MARK: - Implementation

/// Backup import · choose file, password and file errors (plan
/// `full-backup.md` §5.2, §6.6). Nothing is written here: the reader only
/// decrypts and compares.
@MainActor
final class BackupImportViewModel: BackupImportViewModelProtocol {

    @Published var uiState = BackupImportUiState()

    private let reader: BackupReading
    private let analytics: AnalyticsTracking
    private let source: BackupImportSource
    private let removeFile: (URL) -> Void
    /// The file being opened (kept for the password attempts).
    private var file: BackupFile?
    /// A received file is opened once, even if the screen appears again.
    private var openedIncomingURL: URL?

    init(
        source: BackupImportSource,
        reader: BackupReading? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        removeFile: @escaping (URL) -> Void = { try? FileManager.default.removeItem(at: $0) }
    ) {
        self.source = source
        self.reader = reader ?? BackupReader.live()
        self.analytics = analytics
        self.removeFile = removeFile
    }

    // MARK: Picking

    func chooseFile() {
        analytics.track(.buttonTap(.chooseBackupFile, on: .backupImport))
        uiState.showsFilePicker = true
    }

    func filePicked(_ url: URL) async -> BackupPreview? {
        analytics.track(.action(.pickBackupFile, on: .backupImport, result: .success))
        return await read(url)
    }

    func filePickerCancelled() {
        analytics.track(.action(.pickBackupFile, on: .backupImport, result: .cancelled))
    }

    func filePickerFailed() {
        analytics.track(.action(.pickBackupFile, on: .backupImport, result: .failure,
                                parameters: AnalyticsErrorCategory.unknown.parameters))
        uiState.alert = .unreadable
    }

    func openIncomingFile(_ url: URL) async -> BackupPreview? {
        guard openedIncomingURL != url else { return nil }
        openedIncomingURL = url
        return await read(url)
    }

    // MARK: Password

    func openWithPassword() async -> BackupPreview? {
        guard uiState.canOpen, let file else { return nil }
        analytics.track(.buttonTap(.openBackup, on: .backupImport))
        uiState.showsWrongPassword = false
        uiState.phase = .opening
        return await open(file, password: uiState.password)
    }

    func cancelPassword() {
        analytics.track(.buttonTap(.cancel, on: .backupImport))
        analytics.track(.action(.importBackup, on: .backupImport, result: .cancelled, parameters: baseParameters(password: true)))
        reset()
    }

    func anotherFile() {
        analytics.track(.buttonTap(.anotherBackupFile, on: .backupImport))
        reset()
        uiState.showsFilePicker = true
    }

    func forgotPassword() {
        analytics.track(.buttonTap(.forgotBackupPassword, on: .backupImport))
        uiState.showsForgotPassword = true
    }

    func dismissForgotPassword() {
        uiState.showsForgotPassword = false
    }

    func connectAccountsManually() {
        analytics.track(.buttonTap(.connectAccountsManually, on: .backupImport))
        uiState.showsForgotPassword = false
    }

    // MARK: Alerts

    func importAccountFile() -> URL? {
        guard case .notABackup(let url) = uiState.alert else { return nil }
        analytics.track(.buttonTap(.importAccountFile, on: .backupImport))
        uiState.alert = nil
        return url
    }

    func openAppStore() {
        analytics.track(.buttonTap(.openAppStore, on: .backupImport))
        uiState.alert = nil
    }

    func dismissAlert() {
        // A `.scexport` copy nobody will import goes away.
        if case .notABackup(let url) = uiState.alert { removeFile(url) }
        uiState.alert = nil
    }

    // MARK: - Private

    private func read(_ url: URL) async -> BackupPreview? {
        reset()
        uiState.phase = .opening
        let file: BackupFile
        do {
            file = try reader.load(from: url)
        } catch {
            handle(error, password: false)
            return nil
        }
        self.file = file
        uiState.fileName = file.fileName
        // A file without a password opens with an empty one (plan D1).
        return await open(file, password: "")
    }

    private func open(_ file: BackupFile, password: String) async -> BackupPreview? {
        do {
            let preview = try await reader.open(file, password: password)
            analytics.track(.action(.importBackup, on: .backupImport, result: .success,
                                    parameters: baseParameters(password: !password.isEmpty)))
            uiState.password = ""
            uiState.phase = .pick
            return preview
        } catch {
            handle(error, password: !password.isEmpty)
            return nil
        }
    }

    private func handle(_ error: Error, password: Bool) {
        let readError = error as? BackupReadError ?? .unreadable
        switch readError {
        case .passwordRequired:
            // Not a failure: the file has a password, ask for it.
            uiState.phase = .password
            return
        case .wrongPassword:
            uiState.phase = .password
            uiState.showsWrongPassword = true
        case .accountExport(let url):
            uiState.phase = .pick
            uiState.alert = .notABackup(fileURL: url)
        case .newerSchema:
            uiState.phase = .pick
            uiState.alert = .newerSchema
        case .unreadable:
            uiState.phase = .pick
            uiState.alert = .unreadable
        }
        var parameters = baseParameters(password: password)
        parameters.merge(Self.errorCategory(for: readError).parameters) { $1 }
        analytics.track(.action(.importBackup, on: .backupImport, result: .failure, parameters: parameters))
    }

    private func reset() {
        file = nil
        uiState.phase = .pick
        uiState.fileName = nil
        uiState.password = ""
        uiState.showsWrongPassword = false
        uiState.showsForgotPassword = false
    }

    private func baseParameters(password: Bool) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.source: .string(source.rawValue),
            AnalyticsParameterKey.password: .string(password ? "yes" : "no")
        ]
    }

    static func errorCategory(for error: BackupReadError) -> AnalyticsErrorCategory {
        switch error {
        case .wrongPassword, .passwordRequired: return .wrongPassword
        case .unreadable, .accountExport:       return .invalidFile
        case .newerSchema:                      return .unsupportedVersion
        }
    }
}
