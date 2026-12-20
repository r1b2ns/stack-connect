import SwiftUI

/// The import flow's screens, pushed on its own stack (the flow is a sheet:
/// Settings, an incoming file and the onboarding all open it).
enum BackupImportRoute: Hashable {
    /// What the file holds and what to import.
    case preview(BackupImportSession)
    /// The restore of `selection`, then what came over.
    case result(BackupImportSession, BackupImportSelection)
}

/// A file opened in the flow: the preview the next screens share.
/// Identity-hashed (the payload is large and holds secrets: it is never
/// hashed or compared field by field for navigation).
@MainActor
final class BackupImportSession: Hashable, Identifiable {
    let id = UUID()
    let preview: BackupPreview
    let source: BackupImportSource

    init(preview: BackupPreview, source: BackupImportSource) {
        self.preview = preview
        self.source = source
    }

    nonisolated static func == (lhs: BackupImportSession, rhs: BackupImportSession) -> Bool {
        lhs.id == rhs.id
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// The account wizard over the flow: a `.scexport` to import, an account to
/// connect by hand, or one to sign in to again.
struct BackupWizardRequest: Identifiable {
    let id = UUID()
    let entry: AccountWizardEntry
    /// A `.scexport` the wizard opens on (its password is asked there).
    var importFileURL: URL?
}

/// Navigation of the import flow. The flow never navigates to another
/// module: the account wizard is presented over it (as every screen that
/// connects an account does), and closing goes back to where the flow was
/// opened from.
@MainActor
final class BackupImportCoordinator: ObservableObject {

    @Published var path = NavigationPath()
    @Published var wizard: BackupWizardRequest?

    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    func showPreview(_ session: BackupImportSession) {
        path.append(BackupImportRoute.preview(session))
    }

    /// "Import N items": the restore runs on the result screen.
    func confirmImport(_ session: BackupImportSession, selection: BackupImportSelection) {
        path.append(BackupImportRoute.result(session, selection))
    }

    /// "Import stopped": Back to selection (the preview).
    func backToSelection() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }

    /// Result: Sign in / Reconnect an imported account.
    func presentWizard(_ entry: AccountWizardEntry) {
        wizard = BackupWizardRequest(entry: entry)
    }

    /// A `.scexport` picked instead of a backup: the per-account import.
    func importAccountFile(_ url: URL) {
        wizard = BackupWizardRequest(entry: .kind(.importFile), importFileURL: url)
    }

    /// "Connect accounts manually" (forgot password).
    func connectAccountsManually() {
        wizard = BackupWizardRequest(entry: .chooseKind)
    }

    func dismissWizard() {
        wizard = nil
    }

    func close() {
        onClose()
    }
}
