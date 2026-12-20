import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol BackupImportResultViewModelProtocol: ObservableObject {
    var uiState: BackupImportResultUiState { get set }

    /// Runs the restore once (the screen appeared).
    func start() async
    /// "Import stopped": Try again.
    func retry() async
    /// "Import stopped": Back to selection (tracked; the caller pops).
    func backToSelection()
    /// "Needs attention": the wizard entry that fixes `row` (tracked), or
    /// `nil` when the account can't be fixed in place.
    func fix(_ row: BackupImportAttentionRow) -> AccountWizardEntry?
    /// The wizard closed: the row's account is checked again.
    func wizardClosed() async
    func restorePurchases() async
    func allowNotifications() async
    /// "Done" (tracked; the caller closes the flow).
    func done()
}

// MARK: - UiState

enum BackupImportResultPhase: Equatable {
    case importing
    /// Storage refused the first writes: nothing was changed.
    case stopped
    case done
}

/// An imported account that needs the user before it works here.
struct BackupImportAttentionRow: Identifiable, Equatable {
    enum Reason: Equatable {
        /// A personal login, imported without its sign-in (D3).
        case signIn
        /// Its first sync failed (expired token, revoked key).
        case reconnect
    }

    let account: AccountModel
    let reason: Reason
    /// The wizard can fix it here; else "later in Settings › Accounts".
    let canFix: Bool

    var id: String { account.id }
}

/// A line of the imported or not imported lists.
struct BackupImportResultLine: Identifiable, Equatable {
    let id: String
    let title: String
    let systemImage: String
    let detail: String?
}

/// "To finish on this iPhone": Restore purchases.
enum BackupRestorePurchasesState: Equatable {
    case idle
    case working
    case restored
    case message(String)
}

struct BackupImportResultUiState {
    var phase: BackupImportResultPhase = .importing
    var importedCount = 0
    var totalCount = 0
    var attention: [BackupImportAttentionRow] = []
    /// The first sync of the restored accounts is running.
    var isCheckingAccounts = false
    var imported: [BackupImportResultLine] = []
    var notImported: [BackupImportResultLine] = []
    /// What was left out or waits (dropped widgets, unavailable project
    /// items, pending marks, app lock).
    var notes: [String] = []
    var restorePurchases: BackupRestorePurchasesState = .idle
    /// `nil` until read; the row shows while not authorized.
    var notifications: PushNotificationAuthorization?

    var showsAllowNotifications: Bool { notifications != nil && notifications != .authorized }
}

// MARK: - Implementation

/// Backup import · result (plan `full-backup.md` §6.3, §6.6): runs the
/// restore, then says what came over, what needs attention and what to
/// finish on this iPhone.
@MainActor
final class BackupImportResultViewModel: BackupImportResultViewModelProtocol {

    @Published var uiState = BackupImportResultUiState()

    private let preview: BackupPreview
    private let selection: BackupImportSelection
    private let restorer: BackupRestoring
    private let syncChecker: BackupImportSyncChecking
    private let pushReconnector: BackupPushReconnecting
    private let purchasing: any PushPurchaseRestoring
    private let entitlementReporter: any PushEntitlementReporting
    private let subscriptions: (any SupporterStatusRefreshing)?
    private let permission: any PushNotificationPermissionRequesting
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    /// Something was written: the onboarding goes on with it
    /// (`BackupImportPresenter.didImport`).
    private let onImported: (BackupImportReport) -> Void
    private var didStart = false
    private var report: BackupImportReport?
    /// Accounts whose first sync failed.
    private var failedSyncIds: Set<String> = []

    init(
        preview: BackupPreview,
        selection: BackupImportSelection,
        restorer: BackupRestoring? = nil,
        syncChecker: BackupImportSyncChecking? = nil,
        pushReconnector: BackupPushReconnecting? = nil,
        dependencies: PushOnboardingDependencies? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        onImported: ((BackupImportReport) -> Void)? = nil
    ) {
        let dependencies = dependencies ?? PushOnboardingDependencies.current()
        self.onImported = onImported ?? { BackupImportPresenter.shared.didImport($0) }
        self.preview = preview
        self.selection = selection
        self.restorer = restorer ?? BackupRestorer.live()
        self.syncChecker = syncChecker ?? BackupImportSyncChecker.live()
        self.pushReconnector = pushReconnector ?? BackupPushReconnector.shared
        self.purchasing = dependencies.purchasing
        self.entitlementReporter = dependencies.entitlementReporter
        self.subscriptions = dependencies.subscriptions
        self.permission = dependencies.permission
        self.keychain = keychain
        self.analytics = analytics
    }

    // MARK: Restore

    func start() async {
        guard !didStart else { return }
        didStart = true
        await runRestore()
    }

    func retry() async {
        analytics.track(.buttonTap(.tryAgain, on: .backupImportResult))
        await runRestore()
    }

    func backToSelection() {
        analytics.track(.buttonTap(.back, on: .backupImportResult))
    }

    private func runRestore() async {
        uiState.phase = .importing
        let report = await restorer.restore(preview, selection: selection)
        self.report = report
        track(report)
        guard !report.stoppedWithoutChanges else {
            uiState.phase = .stopped
            return
        }
        uiState.importedCount = report.importedCount
        uiState.totalCount = report.totalCount
        uiState.imported = Self.importedLines(report)
        uiState.notImported = Self.notImportedLines(report)
        uiState.notes = Self.notes(report)
        uiState.attention = attentionRows(report)
        uiState.phase = .done
        if report.importedCount > 0 { onImported(report) }
        uiState.notifications = await permission.authorizationStatus()
        await checkFirstSync(report)
    }

    /// The first sync of the accounts that came with their keys.
    private func checkFirstSync(_ report: BackupImportReport) async {
        let ids = report.accounts.compactMap { $0.outcome == .imported && !$0.needsSignIn ? $0.account?.id : nil }
        guard !ids.isEmpty else { return }
        uiState.isCheckingAccounts = true
        failedSyncIds = await syncChecker.failedAccountIds(among: ids)
        uiState.isCheckingAccounts = false
        uiState.attention = attentionRows(report)
    }

    private func attentionRows(_ report: BackupImportReport) -> [BackupImportAttentionRow] {
        report.accounts.compactMap { result -> BackupImportAttentionRow? in
            guard result.outcome == .imported, let account = result.account else { return nil }
            if result.needsSignIn {
                return BackupImportAttentionRow(account: account, reason: .signIn, canFix: AccountWizardConfig.canReconnect(account))
            }
            if failedSyncIds.contains(account.id) {
                return BackupImportAttentionRow(account: account, reason: .reconnect, canFix: AccountWizardConfig.canReconnect(account))
            }
            return nil
        }
    }

    // MARK: Needs attention

    func fix(_ row: BackupImportAttentionRow) -> AccountWizardEntry? {
        guard row.canFix else { return nil }
        analytics.track(.buttonTap(row.reason == .signIn ? .signInAgain : .reconnectAccount, on: .backupImportResult))
        return .reconnect(row.account)
    }

    func wizardClosed() async {
        guard let report else { return }
        // A sign-in done: its row goes once credentials are stored.
        let stillFailing = await syncChecker.failedAccountIds(among: uiState.attention.filter { $0.reason == .reconnect }.map(\.account.id))
        failedSyncIds = stillFailing
        var rows = attentionRows(report)
        rows.removeAll { $0.reason == .signIn && keychain.presence(forKey: "credentials.\($0.account.id)") == .present }
        uiState.attention = rows
    }

    // MARK: To finish

    func restorePurchases() async {
        guard uiState.restorePurchases != .working else { return }
        analytics.track(.buttonTap(.pushSubscriptionRestore, on: .backupImportResult))
        uiState.restorePurchases = .working
        switch await purchasing.restore() {
        case .restored(let entitlement):
            await entitlementReporter.report(entitlement)
            await subscriptions?.refreshSupporterState()
            uiState.restorePurchases = .restored
        case .nothingToRestore:
            uiState.restorePurchases = .message(PushOnboardingCopy.nothingToRestore)
        case .failed:
            uiState.restorePurchases = .message(PushOnboardingCopy.restoreFailed)
        }
    }

    func allowNotifications() async {
        analytics.track(.buttonTap(.allowNotifications, on: .backupImportResult))
        let allowed = await permission.requestAuthorization()
        uiState.notifications = await permission.authorizationStatus()
        if allowed {
            // The device is on the relay now: the followed repositories and
            // alert categories of the backup go there.
            await pushReconnector.reconnect()
        }
    }

    func done() {
        analytics.track(.buttonTap(.done, on: .backupImportResult))
    }

    // MARK: - Analytics

    private func track(_ report: BackupImportReport) {
        var parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.importedBucket: .string(AnalyticsCountBucket(count: report.importedCount).rawValue),
            AnalyticsParameterKey.failedBucket: .string(AnalyticsCountBucket(count: report.failedCount).rawValue),
            AnalyticsParameterKey.conflictChoice: .string(report.conflictChoiceValue)
        ]
        if report.stoppedWithoutChanges {
            parameters.merge(AnalyticsErrorCategory.storage.parameters) { $1 }
            analytics.track(.action(.importBackupResult, on: .backupImportResult, result: .failure, parameters: parameters))
        } else {
            analytics.track(.action(.importBackupResult, on: .backupImportResult, result: .success, parameters: parameters))
        }
    }

    // MARK: - Lines

    static func importedLines(_ report: BackupImportReport) -> [BackupImportResultLine] {
        let accounts = report.accounts.filter { $0.outcome == .imported }.map { result in
            BackupImportResultLine(id: "account.\(result.fileId)", title: result.name, systemImage: result.provider.iconName,
                                   detail: result.provider.displayName)
        }
        let sections = report.sections.filter { $0.outcome == .imported }.map { section in
            BackupImportResultLine(id: "section.\(section.item.rawValue)", title: section.item.title, systemImage: section.item.systemImage, detail: nil)
        }
        return accounts + sections
    }

    static func notImportedLines(_ report: BackupImportReport) -> [BackupImportResultLine] {
        var lines: [BackupImportResultLine] = []
        for result in report.accounts {
            switch result.outcome {
            case .imported:
                continue
            case .skipped:
                lines.append(BackupImportResultLine(id: "account.\(result.fileId)", title: result.name, systemImage: result.provider.iconName,
                                                    detail: String(localized: "backup.import.result.skipped", defaultValue: "Skipped: kept as it was on this iPhone",
                                                                   comment: "Backup import result: an account already here that the user chose to skip.")))
            case .failed(let failure):
                lines.append(BackupImportResultLine(id: "account.\(result.fileId)", title: result.name, systemImage: result.provider.iconName,
                                                    detail: failureText(failure)))
            }
        }
        for section in report.sections {
            if case .failed(let failure) = section.outcome {
                lines.append(BackupImportResultLine(id: "section.\(section.item.rawValue)", title: section.item.title,
                                                    systemImage: section.item.systemImage, detail: failureText(failure)))
            }
        }
        return lines
    }

    static func failureText(_ failure: BackupImportFailure) -> String {
        switch failure {
        case .invalidCredentials:
            return String(localized: "backup.import.result.invalidCredentials", defaultValue: "The keys in the backup are not valid",
                          comment: "Backup import result: why an account was not imported.")
        case .storage:
            return String(localized: "backup.import.result.storageFailed", defaultValue: "Could not be saved on this iPhone",
                          comment: "Backup import result: why an item was not imported.")
        }
    }

    static func notes(_ report: BackupImportReport) -> [String] {
        var notes: [String] = []
        if report.unavailableProjectItems > 0 {
            notes.append(String(localized: "backup.import.result.unavailableItems", defaultValue: "Project items of accounts not imported: \(report.unavailableProjectItems). They stay in their projects as unavailable.",
                                comment: "Backup import result: project items whose account is not on this iPhone; the argument is how many."))
        }
        if report.droppedWidgets > 0 {
            notes.append(String(localized: "backup.import.result.droppedWidgets", defaultValue: "Widgets of accounts not imported: \(report.droppedWidgets). They were left off the Home.",
                                comment: "Backup import result: widgets dropped because their account was not imported; the argument is how many."))
        }
        if report.droppedWatchedRepositories > 0 {
            notes.append(String(localized: "backup.import.result.droppedRepositories", defaultValue: "Followed repositories of accounts not imported: \(report.droppedWatchedRepositories).",
                                comment: "Backup import result: followed repositories dropped because their account was not imported; the argument is how many."))
        }
        if report.pendingAppFlags > 0 {
            notes.append(String(localized: "backup.import.result.pendingMarks", defaultValue: "Favorite and archived apps come back after their accounts sync.",
                                comment: "Backup import result: app marks applied after the first sync."))
        }
        if report.appLockNotApplied {
            notes.append(String(localized: "backup.import.result.appLock", defaultValue: "App lock stays off: set a passcode on this iPhone to turn it on.",
                                comment: "Backup import result: the app lock was on in the backup but this iPhone has no passcode."))
        }
        return notes
    }
}
