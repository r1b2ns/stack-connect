import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol SettingsViewModelProtocol: ObservableObject {
    var uiState: SettingsUiState { get set }
    /// The "Summary" of the Accounts row (total, needing attention, per store).
    func loadAccountsSummary() async
    func setPreReviewChecklistEnabled(_ enabled: Bool)
    func setAnalyticsEnabled(_ enabled: Bool)
    /// "Delete All Accounts" tapped: asks for confirmation.
    func requestDeleteAllAccounts()
    /// The confirmation accepted: deletes every stored account (Google Play
    /// included, whatever the flag) with its data and saved keys. The View
    /// then pops to the root.
    func deleteAllAccounts() async
}

// MARK: - UiState

struct SettingsUiState {
    var appVersion: String = ""
    var buildNumber: String = ""
    var preReviewChecklistEnabled: Bool = true
    var analyticsEnabled: Bool = true
    /// Settings › Privacy › Audit (flag `networkAudit`).
    var showsNetworkAudit: Bool = false
    /// Settings › Authenticator Settings (flag `authenticator`).
    var showsAuthenticator: Bool = false
    /// Settings › Push: live CI runs per repository (flag `ciLiveActivity`).
    var showsPush: Bool = false
    /// The app-wide iCloud Sync row: a "coming soon" preview, shown OFF and
    /// disabled. Hidden in every build until the iCloud sync feature lands
    /// (see `SettingsViewModel.isICloudSyncPreviewBuild`).
    var showsICloudSync: Bool = false
    /// Always OFF: nothing syncs through iCloud yet.
    var iCloudSyncEnabled: Bool = false
    /// The Accounts row (Summary style). Visible accounts only.
    var accountsSummary: AccountsSummary = .empty
    /// At least one account is stored: "Delete All Accounts" shows.
    var hasStoredAccounts: Bool = false
    var showDeleteAllConfirmation: Bool = false

    /// "Delete All Accounts", in its own section near the bottom: only with
    /// accounts to delete.
    var showsDeleteAllAccounts: Bool { hasStoredAccounts }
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
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.keychain = keychain
        self.appSettings = appSettings
        self.analytics = analytics
        self.statusProvider = statusProvider ?? AccountStatusService(storage: storage, keychain: keychain)
        self.featureFlags = featureFlags

        let info = Bundle.main.infoDictionary
        uiState.appVersion = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        uiState.buildNumber = info?["CFBundleVersion"] as? String ?? "1"
        uiState.preReviewChecklistEnabled = appSettings.isEnabled(.preReviewChecklistEnabled)
        uiState.analyticsEnabled = analytics.isEnabled
        uiState.showsNetworkAudit = featureFlags.isEnabled(.networkAudit)
        uiState.showsAuthenticator = featureFlags.isEnabled(.authenticator)
        uiState.showsPush = featureFlags.isEnabled(.ciLiveActivity)
        uiState.showsICloudSync = showsICloudSync

        // Accounts added, imported or deleted, or a status changed.
        self.statusProvider.changes
            .merge(with: notificationCenter.publisher(for: .accountsDidChange).map { _ in () }.receive(on: DispatchQueue.main))
            .sink { [weak self] in
                Task { await self?.loadAccountsSummary() }
            }
            .store(in: &cancellables)

        // Remote Config changed a flag: the Authenticator and Push rows
        // follow in place.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in
                guard let self else { return }
                self.uiState.showsAuthenticator = self.featureFlags.isEnabled(.authenticator)
                self.uiState.showsPush = self.featureFlags.isEnabled(.ciLiveActivity)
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
            uiState.hasStoredAccounts = !accounts.isEmpty
        } catch {
            Log.print.error("[Settings] Failed to load the accounts summary: \(error.localizedDescription)")
        }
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

    func requestDeleteAllAccounts() {
        analytics.track(.buttonTap(.deleteAllAccounts, on: .settings))
        uiState.showDeleteAllConfirmation = true
    }

    func deleteAllAccounts() async {
        analytics.track(.buttonTap(.confirmDeleteAllAccounts, on: .settings))
        do {
            let result = try await AllAccountsDeleter.deleteAll(storage: storage, keychain: keychain)
            analytics.track(.action(
                .deleteAllAccounts,
                on: .settings,
                result: result.failedCount == 0 ? .success : .failure,
                parameters: [
                    AnalyticsParameterKey.count: .int(result.count),
                    AnalyticsParameterKey.failedCount: .int(result.failedCount)
                ]
            ))
        } catch {
            Log.print.error("[Settings] Failed to delete all accounts: \(error.localizedDescription)")
            analytics.track(.action(.deleteAllAccounts, on: .settings, result: .failure))
        }
        await loadAccountsSummary()
    }

    /// Delegates to the tracker, which owns the setting and the opt-out
    /// "last event"; the ViewModel never writes `AppSetting.analyticsEnabled`.
    func setAnalyticsEnabled(_ enabled: Bool) {
        analytics.setEnabled(enabled)
        uiState.analyticsEnabled = analytics.isEnabled
        Log.print.info("[Settings] Usage analytics enabled: \(enabled)")
    }
}
