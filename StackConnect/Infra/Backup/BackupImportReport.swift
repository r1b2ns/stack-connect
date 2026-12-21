import Foundation

/// Why an item of the file was not imported. Never carries file content.
enum BackupImportFailure: String, Equatable, Sendable {
    /// The credentials in the file don't pass the shape check.
    case invalidCredentials
    /// Saving failed on this device (storage or keychain).
    case storage
}

/// What happened to one item of the import.
enum BackupImportOutcome: Equatable, Sendable {
    case imported
    /// Left as it is on purpose ("Skip" for an account already here).
    case skipped
    case failed(BackupImportFailure)
}

/// One account of the import.
struct BackupImportedAccount: Identifiable, Equatable {
    /// The account's id in the file.
    let fileId: String
    let name: String
    let provider: ProviderType
    let outcome: BackupImportOutcome
    /// The account on this device once imported (or the one skipped for).
    let account: AccountModel?
    /// A personal login, saved without its sign-in ("Sign in", plan D3).
    let needsSignIn: Bool
    /// The choice used for an account already here; `nil` for a new one.
    let choice: BackupConflictChoice?

    var id: String { fileId }
}

/// One data row of the import.
struct BackupImportedSection: Identifiable, Equatable {
    let item: BackupExportDataItem
    let outcome: BackupImportOutcome
    var id: String { item.rawValue }
}

/// What a restore did (plan `full-backup.md` §6.3): every selected item with
/// its outcome, and the dependent data left out (§6.4).
struct BackupImportReport: Equatable {
    var accounts: [BackupImportedAccount] = []
    var sections: [BackupImportedSection] = []
    /// Project items whose account is not on this device: kept and shown
    /// as unavailable in their project.
    var unavailableProjectItems = 0
    /// Home and Now widgets bound to an account that was not imported:
    /// dropped from the layout.
    var droppedWidgets = 0
    /// Followed repositories of an account that was not imported: dropped.
    var droppedWatchedRepositories = 0
    /// Favorites / archived marks waiting for the first sync of their
    /// account (plan §6.5).
    var pendingAppFlags = 0
    /// The file had the app lock on but this device can't evaluate the
    /// policy (no passcode): it stays off.
    var appLockNotApplied = false
    /// The projects written (new or replaced), for the onboarding's "Your
    /// projects are back".
    var importedProjectIds: [UUID] = []
    /// Push settings were queued for `BackupPushReconnector` (hooks or alert
    /// categories to send): the result screen shows where they stand.
    var hasPendingPush = false
    /// The onboarding profile the file set (`onboarding.profile`), if any.
    var restoredProfile: String?
    /// The file turned the app lock on here (the onboarding skips its step).
    var turnedOnAppLock = false
    /// Nothing was written at all and at least one item failed on storage:
    /// "Import stopped. Nothing was changed on this iPhone."
    var stoppedWithoutChanges = false

    var importedCount: Int {
        accounts.filter { $0.outcome == .imported }.count + sections.filter { $0.outcome == .imported }.count
    }

    var failedCount: Int {
        accounts.filter { if case .failed = $0.outcome { return true }; return false }.count
            + sections.filter { if case .failed = $0.outcome { return true }; return false }.count
    }

    /// Every item the user selected.
    var totalCount: Int { accounts.count + sections.count }

    /// The conflict choice used, for `conflict_choice`: the only one used,
    /// `mixed` when several, `none` when no account was already here.
    var conflictChoiceValue: String {
        let choices = Set(accounts.compactMap(\.choice))
        switch choices.count {
        case 0:  return "none"
        case 1:  return choices.first?.rawValue ?? "none"
        default: return "mixed"
        }
    }
}
