import Foundation

// MARK: - Conflict choice

/// What to do with an account of the file that is already on this device
/// (same credentials, plan D4). Raw values are analytics values
/// (`conflict_choice`): never rename one.
enum BackupConflictChoice: String, CaseIterable, Identifiable, Hashable, Sendable {
    /// The credentials are written under the local account's id and its
    /// fields are updated from the file: its offline data stays linked.
    case replace
    /// A new account, named "<name> (2)".
    case keepBoth = "keep_both"
    /// Nothing is written; the file's data that points at the account is
    /// linked to the local one.
    case skip

    var id: String { rawValue }

    /// The default for an account already here (plan D4).
    static let `default`: BackupConflictChoice = .replace
}

// MARK: - Preview

/// One account of the file, compared with this device.
struct BackupPreviewAccount: Identifiable, Equatable {
    let entry: BackupAccountDTO
    /// The account on this device with the same credentials ("Already
    /// here"): Replace / Keep both / Skip apply.
    let existingAccount: AccountModel?
    /// The credentials in the file don't pass the shape check (the same one
    /// as the per-account import): the account can't be imported.
    let isUnusable: Bool

    var id: String { entry.account.id }
    var account: BackupAccountModelDTO { entry.account }
    /// A personal login (Apple ID session, Google sign-in): it comes without
    /// credentials and asks for a sign-in ("Sign in again", plan D3).
    var needsSignIn: Bool { entry.needsSignIn }
    var isAlreadyHere: Bool { existingAccount != nil }
}

/// What a backup file holds, read and validated, compared with this device.
/// Built by `BackupReader` before anything is written (plan §6.1, D6).
///
/// Security: `payload` holds every credential of the file. Never log it.
struct BackupPreview: Equatable {

    let payload: BackupPayload
    /// The accounts listed, in the file's order. Accounts of a store this
    /// build can't add (`canAddAccounts(of:)`) are left out and never named.
    let accounts: [BackupPreviewAccount]
    /// How many accounts were left out because their store isn't available
    /// in this build.
    let hiddenAccountCount: Int

    var createdAt: Date { payload.createdAt }
    var appVersion: String { payload.appVersion }
    var isPasswordProtected: Bool { payload.passwordProtected }

    /// The data rows the file has, in display order.
    var dataItems: [BackupExportDataItem] {
        BackupExportDataItem.allCases.filter { item in
            item.sections.contains(where: payload.sections.contains)
        }
    }

    var counts: BackupPreviewCounts {
        BackupPreviewCounts(sections: payload.sections)
    }
}

/// The figures behind the one-line summaries of the preview's data rows.
struct BackupPreviewCounts: Equatable, Sendable {
    var projects = 0
    var projectGroups = 0
    /// Projects whose icon is a photo carried in the file.
    var projectPhotos = 0
    var nowWidgets = 0
    var homeWidgets = 0
    /// Favorite / archived flags (records, apps, repositories).
    var favorites = 0
    var watchedRepositories = 0
    var alertCategories = 0
    var authenticatorCodes = 0
    var replyTemplates = 0

    init(sections: BackupSections) {
        if let projects = sections.projects {
            self.projects = projects.projects.count
            projectGroups = projects.groups.count
            projectPhotos = projects.projects.filter { $0.icon?.type == .photo && projects.icons[$0.id.uuidString] != nil }.count
        }
        if let home = sections.home {
            nowWidgets = home.nowLayout?.widgets.count ?? 0
            homeWidgets = home.widgetConfigurations?.count ?? 0
        }
        favorites = (sections.annotations?.records.count ?? 0)
            + (sections.annotations?.appFlags.count ?? 0)
            + (sections.codeRepositories?.count ?? 0)
        if let push = sections.push {
            watchedRepositories = push.watchedRepositories.count
            alertCategories = push.alertCategories?.count ?? 0
        }
        authenticatorCodes = sections.authenticator?.count ?? 0
        replyTemplates = sections.preferences?.replyTemplates.count ?? 0
    }
}

// MARK: - Selection

/// What the user chose on the preview.
struct BackupImportSelection: Equatable, Sendable {
    /// The file's account ids to import (personal logins included).
    var accountIds: Set<String>
    /// The choice for each selected account already on this device, keyed by
    /// the file's account id. Missing means `BackupConflictChoice.default`.
    var conflictChoices: [String: BackupConflictChoice]
    var dataItems: Set<BackupExportDataItem>

    init(
        accountIds: Set<String> = [],
        conflictChoices: [String: BackupConflictChoice] = [:],
        dataItems: Set<BackupExportDataItem> = []
    ) {
        self.accountIds = accountIds
        self.conflictChoices = conflictChoices
        self.dataItems = dataItems
    }

    func choice(for accountId: String) -> BackupConflictChoice {
        conflictChoices[accountId] ?? .default
    }

    /// The sections to restore (the file may still lack some of them).
    var sections: Set<BackupSection> {
        var sections = Set(dataItems.flatMap(\.sections))
        if !accountIds.isEmpty { sections.insert(.accounts) }
        return sections
    }

    var itemCount: Int { accountIds.count + dataItems.count }
}
