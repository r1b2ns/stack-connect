import Combine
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

/// "To finish on this iPhone": where the restored push alerts stand
/// (`BackupPushReconnector`). Raw values are accessibility values: never
/// rename one.
enum BackupPushRestoreState: String, Equatable {
    /// Every hook was made again: alerts work on this iPhone.
    case on
    /// Some hooks wait for their account's first sync (or failed once):
    /// they come back on their own.
    case waitingForSync
    /// This iPhone isn't registered for notifications yet.
    case waitingForPermission
    /// The push service says there is no active subscription.
    case waitingForSubscription
    /// The subscription couldn't be checked (offline).
    case waitingForService

    init(_ outcome: BackupPushReconnectOutcome) {
        switch outcome {
        case .nothingPending, .reconnected(remaining: 0): self = .on
        case .reconnected:                                 self = .waitingForSync
        case .waitingForIdentity:                          self = .waitingForPermission
        case .waitingForSubscription:                      self = .waitingForSubscription
        case .waitingForService:                           self = .waitingForService
        }
    }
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
    /// `nil` when the backup brought no push settings (or before the first
    /// check).
    var push: BackupPushRestoreState?
    /// The app-blocking progress while `phase == .importing`. Set from the
    /// ViewModel's init, so `.importing` always has one to show.
    var progress: BackupProgressUiState?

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
    private var cancellables: Set<AnyCancellable> = []
    private let stepPause: TimeInterval
    private let sleep: @MainActor (TimeInterval) async -> Void
    /// The accounts of the running restore, in order (the accounts step).
    private var progressAccountIds: [String] = []
    private var failedAccounts: [BackupImportedAccount] = []

    init(
        preview: BackupPreview,
        selection: BackupImportSelection,
        restorer: BackupRestoring? = nil,
        syncChecker: BackupImportSyncChecking? = nil,
        pushReconnector: BackupPushReconnecting? = nil,
        dependencies: PushOnboardingDependencies? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        notificationCenter: NotificationCenter = .default,
        stepPause: TimeInterval = BackupProgressPacing.stepPause,
        sleep: @escaping @MainActor (TimeInterval) async -> Void = BackupProgressPacing.sleep,
        onImported: ((BackupImportReport) -> Void)? = nil
    ) {
        let dependencies = dependencies ?? PushOnboardingDependencies.current()
        self.onImported = onImported ?? { BackupImportPresenter.shared.didImport($0) }
        self.preview = preview
        self.selection = selection
        self.restorer = restorer ?? BackupRestorer.live()
        self.syncChecker = syncChecker ?? BackupImportSyncChecker.live()
        self.pushReconnector = pushReconnector ?? BackupPushReconnector.live
        self.purchasing = dependencies.purchasing
        self.entitlementReporter = dependencies.entitlementReporter
        self.subscriptions = dependencies.subscriptions
        self.permission = dependencies.permission
        self.keychain = keychain
        self.analytics = analytics
        self.stepPause = stepPause
        self.sleep = sleep
        // The first frame is already the progress screen ("Preparing"
        // running): with no progress the `.importing` body would be empty and
        // SwiftUI would never run the `.task` that calls `start()`.
        var progress = makeProgress()
        progress.update(BackupImportStep.preparing.rawValue, state: .active)
        uiState.progress = progress
        // What the push alerts wait for may arrive while the screen shows:
        // the device registered (after Allow), a subscription became active.
        Publishers.Merge(
            notificationCenter.publisher(for: .pushRelayDeviceRegistered),
            notificationCenter.publisher(for: .pushEntitlementActivated)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            Task { await self?.refreshPush() }
        }
        .store(in: &cancellables)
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
        uiState.progress = makeProgress()
        let report = await restoreShowingProgress()
        self.report = report
        track(report)
        guard !report.stoppedWithoutChanges else {
            uiState.progress = nil
            uiState.phase = .stopped
            return
        }
        uiState.importedCount = report.importedCount
        uiState.totalCount = report.totalCount
        uiState.imported = Self.importedLines(report)
        uiState.notImported = Self.notImportedLines(report)
        uiState.notes = Self.notes(report)
        uiState.attention = attentionRows(report)

        // "Updating StackConnect": the push settings go, the accounts start
        // syncing (`AccountsChange`, posted by the restorer).
        let finishing = BackupImportStep.finishing.rawValue
        uiState.progress?.update(finishing, state: .active)
        uiState.notifications = await permission.authorizationStatus()
        await refreshPush()
        uiState.progress?.update(finishing, state: .done)
        await sleep(stepPause)

        uiState.progress = nil
        uiState.phase = .done
        if report.importedCount > 0 { onImported(report) }
        await checkFirstSync(report)
        // The first sync stored the apps the store hooks wait for.
        if uiState.push == .waitingForSync { await refreshPush() }
    }

    /// Sends the restored push settings that can go now and shows where
    /// they stand (on the progress screen's push step too while it shows).
    private func refreshPush() async {
        guard report?.hasPendingPush == true else { return }
        let state = BackupPushRestoreState(await pushReconnector.reconnect())
        uiState.push = state
        uiState.progress?.update(BackupImportStep.push.rawValue, state: state == .on ? .done : .warning,
                                 detail: BackupProgressCopy.pushDetail(state))
    }

    // MARK: Progress

    /// Runs the restore and moves the progress screen with its events, each
    /// finished step (and account) shown at least `stepPause`.
    private func restoreShowingProgress() async -> BackupImportReport {
        let (events, continuation) = AsyncStream.makeStream(of: BackupRestoreEvent.self)
        let restorer = self.restorer
        let preview = self.preview
        let selection = self.selection
        let task = Task { @MainActor () -> BackupImportReport in
            defer { continuation.finish() }
            return await restorer.restore(preview, selection: selection, progress: { continuation.yield($0) })
        }
        for await event in events {
            await show(event)
        }
        return await task.value
    }

    private func show(_ event: BackupRestoreEvent) async {
        switch event {
        case .started(let step):
            uiState.progress?.update(step.rawValue, state: .active)
        case .accountStarted(let fileId):
            let total = progressAccountIds.count
            let index = (progressAccountIds.firstIndex(of: fileId) ?? 0) + 1
            uiState.progress?.eyebrow = BackupProgressCopy.importAccountsEyebrow(index, of: total)
            uiState.progress?.update(BackupImportStep.accounts.rawValue, state: .active,
                                     detail: BackupProgressCopy.importingAccount(index, of: total))
            uiState.progress?.activeFraction = total > 0 ? Double(index - 1) / Double(total) : 0
            uiState.progress?.updateAccount(fileId, status: .importing)
        case .accountFinished(let account):
            let total = progressAccountIds.count
            let index = (progressAccountIds.firstIndex(of: account.fileId) ?? 0) + 1
            uiState.progress?.activeFraction = total > 0 ? Double(index) / Double(total) : 1
            uiState.progress?.updateAccount(account.fileId, status: Self.status(of: account))
            if case .failed = account.outcome { failedAccounts.append(account) }
            await sleep(stepPause)
        case .finished(let step, let succeeded):
            var detail: String?
            switch step {
            case .accounts:
                uiState.progress?.eyebrow = BackupProgressCopy.eyebrow
                if let failed = failedAccounts.first, case .failed(let failure) = failed.outcome {
                    detail = failedAccounts.count == 1 ? BackupProgressCopy.notImported(failed.name, failure: failure) : BackupProgressCopy.someNotImported
                } else {
                    detail = BackupProgressCopy.accountCount(progressAccountIds.count)
                }
            default:
                if !succeeded { detail = BackupProgressCopy.sectionFailed }
            }
            uiState.progress?.update(step.rawValue, state: succeeded ? .done : .warning, detail: detail)
            await sleep(stepPause)
        }
    }

    static func status(of account: BackupImportedAccount) -> BackupProgressAccount.Status {
        switch account.outcome {
        case .imported:
            if account.needsSignIn { return .importedSignIn }
            return account.choice == .replace ? .replaced : .imported
        case .skipped:
            return .skipped
        case .failed(let failure):
            return .failed(failure)
        }
    }

    private func makeProgress() -> BackupProgressUiState {
        let selected = preview.accounts.filter { selection.accountIds.contains($0.id) }
        progressAccountIds = selected.map(\.id)
        failedAccounts = []
        let steps = BackupImportStep.steps(for: selection, present: Set(preview.dataItems)).map { step in
            StackBlockingTaskStep(id: step.rawValue, title: BackupProgressCopy.importTitle(of: step), detail: BackupProgressCopy.importDetail(of: step))
        }
        let date = preview.createdAt.formatted(date: .abbreviated, time: .omitted)
        return BackupProgressUiState(
            kind: .import,
            eyebrow: BackupProgressCopy.eyebrow,
            title: BackupProgressCopy.importTitle,
            subtitle: [BackupProgressCopy.backupFrom(date), BackupProgressCopy.itemCount(selection.itemCount)].joined(separator: " · "),
            steps: steps,
            // One account: the steps say it all; several: one row each.
            accounts: selected.count > 1
                ? selected.map { BackupProgressAccount(id: $0.id, name: $0.account.name, provider: $0.account.providerType) }
                : []
        )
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
            // The subscription is back: the alerts waiting for it go now.
            await refreshPush()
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
            // The device is on the relay now: the push settings of the
            // backup go there (once the subscription is active).
            await refreshPush()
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
