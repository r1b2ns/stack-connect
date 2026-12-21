import Foundation

// The steps a backup export and import go through, and the events the
// exporter / restorer report while they run, for the progress screens
// (`BackupExportProgressView`, `BackupImportProgressView`). Events are real
// progress, never timed: the screens only pace how fast they show them.

// MARK: - Export

/// A step of an export, in order. Only the ones of the selection run.
enum BackupExportStep: String, CaseIterable, Sendable {
    case accounts
    case projects
    case home
    case favorites
    case push
    case authenticator
    case preferences
    case encrypting
    case saving

    /// The steps an export of `sections` goes through, in order.
    static func steps(for sections: Set<BackupSection>) -> [BackupExportStep] {
        allCases.filter { step in
            switch step {
            case .accounts:      return sections.contains(.accounts)
            case .projects:      return sections.contains(.projects)
            case .home:          return sections.contains(.home)
            case .favorites:     return sections.contains(.annotations) || sections.contains(.codeRepositories)
            case .push:          return sections.contains(.push)
            case .authenticator: return sections.contains(.authenticator)
            case .preferences:   return sections.contains(.preferences)
            case .encrypting, .saving: return true
            }
        }
    }
}

/// What a running export reports.
enum BackupExportEvent: Equatable, Sendable {
    case started(BackupExportStep)
    /// `count` / `secondCount`: what the step read (accounts; projects and
    /// groups; watched repositories; codes…), `0` when it counts nothing.
    case finished(BackupExportStep, count: Int = 0, secondCount: Int = 0)
}

typealias BackupExportProgressHandler = @MainActor (BackupExportEvent) -> Void

// MARK: - Import

/// A step of an import, in order. `preparing` and `finishing` always run;
/// the others when the selection has them and the file holds them.
enum BackupImportStep: String, CaseIterable, Sendable {
    case preparing
    case accounts
    case favorites
    case projects
    case home
    case push
    case authenticator
    case preferences
    /// The result screen's own last step: the restored push settings are
    /// sent and the accounts start syncing.
    case finishing

    /// The data row a step restores, `nil` for the others.
    var dataItem: BackupExportDataItem? {
        switch self {
        case .favorites:     return .favorites
        case .projects:      return .projects
        case .home:          return .home
        case .push:          return .push
        case .authenticator: return .authenticator
        case .preferences:   return .preferences
        case .preparing, .accounts, .finishing: return nil
        }
    }

    static func steps(for selection: BackupImportSelection, present: Set<BackupExportDataItem>) -> [BackupImportStep] {
        allCases.filter { step in
            switch step {
            case .preparing, .finishing: return true
            case .accounts:              return !selection.accountIds.isEmpty
            default:
                guard let item = step.dataItem else { return false }
                return selection.dataItems.contains(item) && present.contains(item)
            }
        }
    }
}

/// What a running restore reports.
enum BackupRestoreEvent: Equatable {
    case started(BackupImportStep)
    /// `succeeded` is `false` when part of the step could not be written
    /// (the accounts step: an account was not imported).
    case finished(BackupImportStep, succeeded: Bool)
    case accountStarted(fileId: String)
    case accountFinished(BackupImportedAccount)
}

typealias BackupRestoreProgressHandler = @MainActor (BackupRestoreEvent) -> Void
