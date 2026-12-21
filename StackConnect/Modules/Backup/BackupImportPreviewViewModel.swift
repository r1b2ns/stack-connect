import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol BackupImportPreviewViewModelProtocol: ObservableObject {
    var uiState: BackupImportPreviewUiState { get set }

    func toggleAccount(id: String)
    func selectAllAccounts()
    func deselectAllAccounts()
    /// Replace / Keep both / Skip of an account already here.
    func setChoice(_ choice: BackupConflictChoice, forAccount id: String)
    func toggleDataItem(_ item: BackupExportDataItem)
    /// "Import N items": the selection to restore, `nil` when nothing is
    /// selected.
    func confirm() -> BackupImportSelection?
}

// MARK: - UiState

/// One account row of the preview.
struct BackupImportAccountRow: Identifiable, Equatable {
    let preview: BackupPreviewAccount
    var isSelected: Bool
    var choice: BackupConflictChoice = .default

    var id: String { preview.id }
    var name: String { preview.account.name }
    var provider: ProviderType { preview.account.providerType }

    /// "App Store Connect · Developer · 3 apps".
    var subtitle: String {
        var parts = [provider.displayName]
        if provider.supportsAccountRole, preview.account.role != .unspecified {
            parts.append(preview.account.role.displayName)
        }
        if let apps = preview.account.appsBundles, !apps.isEmpty {
            parts.append(String(localized: "backup.import.account.apps", defaultValue: "Apps: \(apps.count)",
                                comment: "Backup import preview: how many apps an account is limited to; the argument is the count."))
        }
        return parts.joined(separator: " · ")
    }

    /// The row can be picked (its credentials passed the check).
    var isSelectable: Bool { !preview.isUnusable }
}

/// One data row of the preview.
struct BackupImportDataRow: Identifiable, Equatable {
    let item: BackupExportDataItem
    let summary: String
    var isSelected: Bool

    var id: String { item.rawValue }
}

struct BackupImportPreviewUiState {
    let createdAt: Date
    let appVersion: String
    let isPasswordProtected: Bool
    var accounts: [BackupImportAccountRow]
    var dataRows: [BackupImportDataRow]
    /// Accounts of a store this build doesn't offer, left out unnamed.
    let hiddenAccountCount: Int
    /// The file's onboarding profile: always imported, shown read-only.
    var profile: OnboardingProfile? = nil

    var selectableAccounts: [BackupImportAccountRow] { accounts.filter(\.isSelectable) }
    var selectedAccountCount: Int { accounts.filter(\.isSelected).count }
    var allAccountsSelected: Bool {
        !selectableAccounts.isEmpty && selectableAccounts.allSatisfy(\.isSelected)
    }
    var itemCount: Int { selectedAccountCount + dataRows.filter(\.isSelected).count }
    var canImport: Bool { itemCount > 0 }
}

// MARK: - Implementation

/// Backup import · preview and selection (plan `full-backup.md` §6.1).
/// Every usable account and every data section of the file start selected;
/// an account already here starts on Replace (D4).
@MainActor
final class BackupImportPreviewViewModel: BackupImportPreviewViewModelProtocol {

    @Published var uiState: BackupImportPreviewUiState

    private let analytics: AnalyticsTracking

    init(preview: BackupPreview, analytics: AnalyticsTracking = AnalyticsService.shared) {
        self.analytics = analytics
        let counts = preview.counts
        uiState = BackupImportPreviewUiState(
            createdAt: preview.createdAt,
            appVersion: preview.appVersion,
            isPasswordProtected: preview.isPasswordProtected,
            accounts: preview.accounts.map { BackupImportAccountRow(preview: $0, isSelected: !$0.isUnusable) },
            dataRows: preview.dataItems.map { BackupImportDataRow(item: $0, summary: Self.summary(of: $0, counts: counts), isSelected: true) },
            hiddenAccountCount: preview.hiddenAccountCount,
            profile: preview.payload.onboardingProfile
        )
    }

    func toggleAccount(id: String) {
        guard let index = uiState.accounts.firstIndex(where: { $0.id == id }),
              uiState.accounts[index].isSelectable else { return }
        uiState.accounts[index].isSelected.toggle()
    }

    func selectAllAccounts() {
        analytics.track(.buttonTap(.selectAll, on: .backupImportPreview))
        for index in uiState.accounts.indices where uiState.accounts[index].isSelectable {
            uiState.accounts[index].isSelected = true
        }
    }

    func deselectAllAccounts() {
        analytics.track(.buttonTap(.selectNone, on: .backupImportPreview))
        for index in uiState.accounts.indices {
            uiState.accounts[index].isSelected = false
        }
    }

    func setChoice(_ choice: BackupConflictChoice, forAccount id: String) {
        guard let index = uiState.accounts.firstIndex(where: { $0.id == id }),
              uiState.accounts[index].preview.isAlreadyHere,
              uiState.accounts[index].choice != choice else { return }
        analytics.track(.buttonTap(.backupConflictChoice, on: .backupImportPreview,
                                   parameters: [AnalyticsParameterKey.conflictChoice: .string(choice.rawValue)]))
        uiState.accounts[index].choice = choice
    }

    func toggleDataItem(_ item: BackupExportDataItem) {
        guard let index = uiState.dataRows.firstIndex(where: { $0.item == item }) else { return }
        uiState.dataRows[index].isSelected.toggle()
    }

    func confirm() -> BackupImportSelection? {
        guard uiState.canImport else { return nil }
        analytics.track(.buttonTap(.confirmImport, on: .backupImportPreview))
        let selected = uiState.accounts.filter(\.isSelected)
        let choices = Dictionary(uniqueKeysWithValues: selected
            .filter(\.preview.isAlreadyHere)
            .map { ($0.id, $0.choice) })
        return BackupImportSelection(
            accountIds: Set(selected.map(\.id)),
            conflictChoices: choices,
            dataItems: Set(uiState.dataRows.filter(\.isSelected).map(\.item))
        )
    }

    // MARK: - Summaries

    static func summary(of item: BackupExportDataItem, counts: BackupPreviewCounts) -> String {
        switch item {
        case .projects:
            if counts.projectPhotos > 0 {
                return String(localized: "backup.import.data.projects.summary", defaultValue: "Projects: \(counts.projects) · Groups: \(counts.projectGroups) · Photo icons: \(counts.projectPhotos)",
                              comment: "Backup import preview: summary of the Projects row; the arguments are how many projects, groups and photo icons the file has.")
            }
            return String(localized: "backup.import.data.projects.summaryNoPhotos", defaultValue: "Projects: \(counts.projects) · Groups: \(counts.projectGroups) · Icons included",
                          comment: "Backup import preview: summary of the Projects row when no project uses a photo; the arguments are how many projects and groups the file has.")
        case .home:
            return String(localized: "backup.import.data.home.summary", defaultValue: "Now widgets: \(counts.nowWidgets) · Home widgets: \(counts.homeWidgets) · Replaces the current layout",
                          comment: "Backup import preview: summary of the Home row; the arguments are how many Now and Home widgets the file has.")
        case .favorites:
            return String(localized: "backup.import.data.favorites.summary", defaultValue: "Pinned or archived: \(counts.favorites)",
                          comment: "Backup import preview: summary of the Favorites and archived row; the argument is how many marks the file has.")
        case .push:
            return String(localized: "backup.import.data.push.summary", defaultValue: "Followed repositories: \(counts.watchedRepositories) · Alert categories: \(counts.alertCategories)",
                          comment: "Backup import preview: summary of the Push row; the arguments are how many repositories and alert categories the file has.")
        case .authenticator:
            return String(localized: "backup.import.data.authenticator.summary", defaultValue: "Codes: \(counts.authenticatorCodes)",
                          comment: "Backup import preview: summary of the Authenticator row; the argument is how many codes the file has.")
        case .preferences:
            return String(localized: "backup.import.data.preferences.summary", defaultValue: "App settings · Reply templates: \(counts.replyTemplates)",
                          comment: "Backup import preview: summary of the Preferences row; the argument is how many reply templates the file has.")
        }
    }
}
