import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol SettingsViewModelProtocol: ObservableObject {
    var uiState: SettingsUiState { get set }
    /// The "Summary" of the Accounts row (total, needing attention, per store).
    func loadAccountsSummary() async
    /// Settings › Backup: whether it shows (flag `fullBackup`) and the last
    /// backup's date.
    func loadBackupSummary()
    func setPreReviewChecklistEnabled(_ enabled: Bool)
    func setAnalyticsEnabled(_ enabled: Bool)
    /// The "Share usage analytics" switch moved: ON applies right away, OFF
    /// presents the opt-out sheet first and leaves analytics ON until it is
    /// confirmed (`confirmAnalyticsOptOut`).
    func requestAnalyticsChange(_ enabled: Bool)
    /// The opt-out sheet's "Turn Off": tracked, then analytics turned off.
    func confirmAnalyticsOptOut()
    /// The opt-out sheet's "Keep On": closes it, analytics stay ON.
    func keepAnalyticsOn()
    /// The opt-out sheet went away without a choice (swiped down): analytics
    /// stay ON. Safe to call more than once.
    func cancelAnalyticsOptOut()
    /// The opt-out sheet's Audit button: closes it, analytics stay ON, and
    /// asks for the Audit once the sheet is gone (`takePendingNetworkAudit`).
    func openNetworkAuditFromAnalyticsOptOut()
    /// Called when the opt-out sheet is gone: `true` once if its Audit button
    /// was tapped, so the view navigates to the Audit.
    func takePendingNetworkAudit() -> Bool
    /// "Open iOS Settings" tapped: tracks it and asks `navigator` (the
    /// Settings coordinator) to leave for the app's page in iOS Settings.
    func openSystemSettings(via navigator: SystemSettingsOpening)
    /// "Delete All Accounts" tapped: asks for confirmation.
    func requestDeleteAllAccounts()
    /// The confirmation accepted: a factory reset. Every stored account
    /// (Google Play included, whatever the flag) and every other app data
    /// (projects, widgets, caches, keys, preferences) goes, then the whole
    /// UI starts over from its zero state (`AppSessionResetting`).
    func deleteAllAccounts() async
}

// MARK: - UiState

struct SettingsUiState {
    var appVersion: String = ""
    var buildNumber: String = ""
    var preReviewChecklistEnabled: Bool = true
    var analyticsEnabled: Bool = true
    /// The usage analytics opt-out sheet, presented when the switch is
    /// turned OFF. Analytics stay ON (and the switch shows ON) until it is
    /// confirmed.
    var showAnalyticsOptOut: Bool = false
    /// The opt-out sheet's Audit button was tapped: the Audit opens once the
    /// sheet is dismissed.
    var pendingNetworkAudit: Bool = false
    /// Settings › Privacy › Audit (flag `networkAudit`).
    var showsNetworkAudit: Bool = false
    /// The app-wide iCloud Sync row: a "coming soon" preview, shown OFF and
    /// disabled. Hidden in every build until the iCloud sync feature lands
    /// (see `SettingsViewModel.isICloudSyncPreviewBuild`).
    var showsICloudSync: Bool = false
    /// Always OFF: nothing syncs through iCloud yet.
    var iCloudSyncEnabled: Bool = false
    /// Settings › Backup (flag `fullBackup`, live).
    var showsBackup: Bool = false
    /// When the last backup was saved somewhere (`backup.lastExportAt`).
    var lastBackupAt: Date?
    /// The Accounts row (Summary style). Visible accounts only.
    var accountsSummary: AccountsSummary = .empty
    var showDeleteAllConfirmation: Bool = false
    /// How many Authenticator codes the reset deletes too. Read from the
    /// store when the confirmation is requested (never on every render).
    var deleteAllAuthenticatorCodeCount: Int = 0
    /// The reset runs: Settings shows a progress overlay and takes no tap.
    var isDeletingAll: Bool = false

    /// The Delete All confirmation's message. Warns about the Authenticator
    /// codes only when there are some: losing them can lock the user out of
    /// other services. Without codes the Authenticator is not mentioned.
    var deleteAllConfirmationMessage: String {
        let base = String(localized: "This deletes every account, its saved keys and all app data, such as projects and widgets, from this device. It can't be undone.",
                          comment: "Settings: message of the Delete All Accounts confirmation (a full reset: accounts and every other app data).")
        guard deleteAllAuthenticatorCodeCount > 0 else { return base }
        let codes = String(localized: "\(deleteAllAuthenticatorCodeCount) Authenticator codes are deleted too. Make sure you can still sign in to those services another way.",
                           comment: "Settings: appended to the Delete All Accounts confirmation when the Authenticator holds codes (plural: how many codes).")
        return base + "\n\n" + codes
    }
}

// MARK: - Implementation

@MainActor
final class SettingsViewModel: SettingsViewModelProtocol {

    @Published var uiState = SettingsUiState()

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let appSettings: AppSettings
    private let analytics: AnalyticsTracking
    private let statusProvider: AccountStatusProviding
    private let featureFlags: FeatureFlags
    private let dataResetter: AppDataResetting
    private let appSession: AppSessionResetting
    private let deletion: AccountDeletionPresenting
    /// Resolved on use: the fake data mode swaps `AuthenticatorStore.shared`
    /// at launch.
    private let authenticatorStore: () -> AuthenticatorStoring
    private let backupExportStore: BackupLastExportStoring
    private var cancellables = Set<AnyCancellable>()

    init(
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        appSettings: AppSettings = .shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        statusProvider: AccountStatusProviding? = nil,
        notificationCenter: NotificationCenter = .default,
        showsICloudSync: Bool = SettingsViewModel.isICloudSyncPreviewBuild,
        dataResetter: AppDataResetting? = nil,
        appSession: AppSessionResetting? = nil,
        authenticator: AuthenticatorStoring? = nil,
        deletion: AccountDeletionPresenting? = nil,
        backupExportStore: BackupLastExportStoring? = nil,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.keychain = keychain
        self.appSettings = appSettings
        self.analytics = analytics
        self.statusProvider = statusProvider ?? AccountStatusService(storage: storage, keychain: keychain)
        self.featureFlags = featureFlags
        self.dataResetter = dataResetter ?? AppDataResetter.live(storage: storage, keychain: keychain)
        self.appSession = appSession ?? AppResetSession.shared
        self.deletion = deletion ?? AccountDeletionSession.shared
        self.authenticatorStore = { authenticator ?? AuthenticatorStore.shared }
        self.backupExportStore = backupExportStore ?? BackupLastExportStore()

        let info = Bundle.main.infoDictionary
        uiState.appVersion = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        uiState.buildNumber = info?["CFBundleVersion"] as? String ?? "1"
        uiState.preReviewChecklistEnabled = appSettings.isEnabled(.preReviewChecklistEnabled)
        uiState.analyticsEnabled = analytics.isEnabled
        uiState.showsNetworkAudit = featureFlags.isEnabled(.networkAudit)
        uiState.showsICloudSync = showsICloudSync
        loadBackupSummary()

        // Remote Config changed a flag: Settings › Backup follows in place.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.loadBackupSummary() }
            .store(in: &cancellables)

        // Accounts added, imported or deleted, or a status changed.
        self.statusProvider.changes
            .merge(with: notificationCenter.publisher(for: .accountsDidChange).map { _ in () }.receive(on: DispatchQueue.main))
            .sink { [weak self] in
                Task { await self?.loadAccountsSummary() }
            }
            .store(in: &cancellables)
    }

    /// The iCloud Sync preview row is hidden in every build (Debug included)
    /// while the feature is still being built on its own branch. Flip this
    /// back on (e.g. `#if DEBUG` → `true`) to bring the preview row back.
    static var isICloudSyncPreviewBuild: Bool { false }

    func loadAccountsSummary() async {
        do {
            let accounts: [AccountModel] = try await storage.fetchAll(AccountModel.self)
            uiState.accountsSummary = AccountsSummary(
                accounts: accounts,
                statuses: statusProvider.statuses(for: accounts)
            )
        } catch {
            Log.print.error("[Settings] Failed to load the accounts summary: \(error.localizedDescription)")
        }
    }

    func loadBackupSummary() {
        uiState.showsBackup = featureFlags.isEnabled(.fullBackup)
        uiState.lastBackupAt = backupExportStore.lastExportAt
    }

    func setPreReviewChecklistEnabled(_ enabled: Bool) {
        uiState.preReviewChecklistEnabled = enabled
        appSettings.setEnabled(enabled, for: .preReviewChecklistEnabled)
        analytics.track(.action(
            .togglePreReviewChecklist,
            on: .settings,
            parameters: [AnalyticsParameterKey.enabled: .bool(enabled)]
        ))
        Log.print.info("[Settings] Pre-review checklist enabled: \(enabled)")
    }

    func openSystemSettings(via navigator: SystemSettingsOpening) {
        analytics.track(.buttonTap(.openSystemSettings, on: .settings))
        Log.print.info("[Settings] Opening the app's page in iOS Settings")
        navigator.openSystemSettings()
    }

    func requestDeleteAllAccounts() {
        analytics.track(.buttonTap(.deleteAllAccounts, on: .settings))
        uiState.deleteAllAuthenticatorCodeCount = authenticatorCodeCount()
        uiState.showDeleteAllConfirmation = true
    }

    /// One Keychain read, when the confirmation is requested. A failed read
    /// counts as none: the reset still runs, the warning just isn't shown.
    private func authenticatorCodeCount() -> Int {
        do {
            return try authenticatorStore().loadAll().count
        } catch {
            Log.print.error("[Settings] Failed to count the Authenticator codes: \(error.localizedDescription)")
            return 0
        }
    }

    func deleteAllAccounts() async {
        guard !uiState.isDeletingAll else { return }
        analytics.track(.buttonTap(.confirmDeleteAllAccounts, on: .settings))
        uiState.showDeleteAllConfirmation = false
        uiState.isDeletingAll = true
        // Behind the app-blocking account deletion screen: each account,
        // then the rest of the reset, then the UI starts over (whatever is
        // left, from what the stores hold) while the screen still covers it.
        let report = await deletion.resetAllAccounts(using: dataResetter) { [weak self] in
            await self?.loadAccountsSummary()
            self?.uiState.isDeletingAll = false
            self?.appSession.didResetAppData()
        }
        uiState.isDeletingAll = false
        // Another deletion was running: the reset never started, nothing
        // to report.
        guard !report.wasIgnored else { return }
        let extra: [String: AnalyticsValue] = [
            AnalyticsParameterKey.warningCount: .int(report.warningCount),
            AnalyticsParameterKey.durationBucket: .string(AnalyticsDurationBucket(seconds: report.duration).rawValue)
        ]
        if let result = report.reset {
            // Success once everything local is gone; `failedCount` counts
            // the accounts whose remote cleanup (webhooks, relay hooks)
            // failed.
            analytics.track(.action(
                .deleteAllAccounts,
                on: .settings,
                result: .success,
                parameters: extra.merging([
                    AnalyticsParameterKey.count: .int(result.accountCount),
                    AnalyticsParameterKey.failedCount: .int(result.failedAccountCount)
                ]) { _, new in new }
            ))
        } else {
            Log.print.error("[Settings] Factory reset incomplete")
            analytics.track(.action(.deleteAllAccounts, on: .settings, result: .failure, parameters: extra))
        }
    }

    // MARK: - Usage analytics opt-out

    func requestAnalyticsChange(_ enabled: Bool) {
        guard !enabled else {
            setAnalyticsEnabled(true)
            return
        }
        guard uiState.analyticsEnabled, !uiState.showAnalyticsOptOut else { return }
        // The switch snaps back to ON: nothing changes until confirmed.
        uiState.analyticsEnabled = analytics.isEnabled
        uiState.showAnalyticsOptOut = true
        analytics.track(.screenView(.analyticsOptOut))
        Log.print.info("[Settings] Usage analytics opt-out sheet presented")
    }

    func confirmAnalyticsOptOut() {
        guard uiState.showAnalyticsOptOut else { return }
        // Before turning analytics off: the event still goes out.
        analytics.track(.buttonTap(.turnOffAnalytics, on: .analyticsOptOut))
        uiState.showAnalyticsOptOut = false
        setAnalyticsEnabled(false)
    }

    func keepAnalyticsOn() {
        guard uiState.showAnalyticsOptOut else { return }
        analytics.track(.buttonTap(.keepAnalyticsOn, on: .analyticsOptOut))
        closeAnalyticsOptOut()
    }

    func cancelAnalyticsOptOut() {
        closeAnalyticsOptOut()
    }

    func openNetworkAuditFromAnalyticsOptOut() {
        guard uiState.showAnalyticsOptOut, uiState.showsNetworkAudit else { return }
        analytics.track(.buttonTap(.networkAudit, on: .analyticsOptOut))
        uiState.pendingNetworkAudit = true
        closeAnalyticsOptOut()
    }

    func takePendingNetworkAudit() -> Bool {
        guard uiState.pendingNetworkAudit else { return false }
        uiState.pendingNetworkAudit = false
        return true
    }

    /// Closes the sheet without touching the setting; the switch shows what
    /// the tracker holds (ON).
    private func closeAnalyticsOptOut() {
        uiState.showAnalyticsOptOut = false
        uiState.analyticsEnabled = analytics.isEnabled
    }

    /// Delegates to the tracker, which owns the setting and the opt-out
    /// "last event"; the ViewModel never writes `AppSetting.analyticsEnabled`.
    func setAnalyticsEnabled(_ enabled: Bool) {
        analytics.setEnabled(enabled)
        uiState.analyticsEnabled = analytics.isEnabled
        Log.print.info("[Settings] Usage analytics enabled: \(enabled)")
    }
}
