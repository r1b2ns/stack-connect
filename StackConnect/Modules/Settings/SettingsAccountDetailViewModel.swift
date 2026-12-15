import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol SettingsAccountDetailViewModelProtocol: ObservableObject {
    var uiState: SettingsAccountDetailUiState { get set }
    /// Re-reads the account and its status (edits made in Account Settings,
    /// a reconnect that worked).
    func load() async
    /// The confirmation accepted: deletes the account behind the
    /// app-blocking account deletion screen (`AccountDeletionPresenting`).
    /// - Returns: whether the account is gone.
    func deleteAccount() async -> Bool
    /// Builds the export file.
    func exportAccountWithRules(exportName: String, rules: AccountRules, password: String, expirationDate: Date?, appsBundles: [String]?) async -> URL?
    func appsForExport() async -> [ExportableApp]
}

// MARK: - UiState

struct SettingsAccountDetailUiState {
    var account: AccountModel
    /// `nil` when the account works (connected).
    var status: AccountStatus?
    /// "Sign in again" (Apple ID session, Google login) or "Re-import File"
    /// (expired shared account): the wizard's `.reconnect` can fix it here.
    var reconnectMethod: AccountWizardMethod?
    /// "Update Token" for a working code host account (flag
    /// `codeHostCIWrites`): a token with CI write access replaces the
    /// read-only one. Off while "Update Token" already shows as the fix.
    var canUpdateToken = false
    /// "Push Notifications": the push settings of the account's provider
    /// (flag `ciLiveActivity`), `nil` (hidden) when off or for Firebase.
    var pushSettings: AccountPushSettingsDestination?
    var showDeleteConfirmation = false
    var shareItem: ShareableFileURL?

    /// Certificates, Identifiers, Devices and Profiles: App Store Connect
    /// accounts whose rules include provisioning and can view it (same rule
    /// as the split view sidebar, `RootAccountSection.sections(for:)`).
    var showsProvisioningTools: Bool {
        Self.showsProvisioningTools(for: account)
    }

    static func showsProvisioningTools(for account: AccountModel) -> Bool {
        account.providerType == .apple
            && account.ruleResources.contains(.provisioning)
            && account.canView(.provisioning)
    }

    /// Why Export is off, or `nil` when the account can be exported.
    var exportUnavailableReason: String? {
        Self.exportUnavailableReason(for: account)
    }

    static func exportUnavailableReason(for account: AccountModel) -> String? {
        guard !account.isExportable else { return nil }
        if let reason = account.exportUnavailableReason { return reason }
        if account.authMethod == .googleSignIn {
            return String(localized: "Accounts added with a Google account can't be exported: the sign-in is your personal Google login. Share a service account key instead.",
                          comment: "Account detail: why a Google sign-in account has no export.")
        }
        if account.origin == .imported {
            return String(localized: "Accounts imported from a file can't be exported again.",
                          comment: "Account detail: why an imported account has no export.")
        }
        return String(localized: "\(account.providerType.displayName) accounts can't be exported.",
                      comment: "Account detail: why the account's store has no export. The placeholder is the store, e.g. Firebase.")
    }
}

// MARK: - Implementation

/// An account's settings (the gear of its content screen, the `manage`
/// deep link, the split view's account item): its status, "Sign in again"
/// when its sign-in is disconnected, its details, the App Store Connect
/// provisioning tools, Export (off with why when it can't be exported) and
/// Delete.
@MainActor
final class SettingsAccountDetailViewModel: SettingsAccountDetailViewModelProtocol {

    @Published var uiState: SettingsAccountDetailUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let exporter: AccountExporting
    private let analytics: AnalyticsTracking
    private let featureFlags: FeatureFlags
    private let statusProvider: AccountStatusProviding
    private let deletion: AccountDeletionPresenting
    private var cancellables = Set<AnyCancellable>()

    init(
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        exporter: AccountExporting? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        statusProvider: AccountStatusProviding? = nil,
        notificationCenter: NotificationCenter = .default,
        flagChanges: AnyPublisher<Void, Never>? = nil,
        deletion: AccountDeletionPresenting? = nil
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = SettingsAccountDetailUiState(account: account)
        self.deletion = deletion ?? AccountDeletionSession.shared
        self.storage = storage
        self.keychain = keychain
        self.exporter = exporter ?? AccountExporter(keychain: keychain)
        self.analytics = analytics
        self.featureFlags = featureFlags
        self.statusProvider = statusProvider ?? AccountStatusService(storage: storage, keychain: keychain)
        refreshStatus()

        self.statusProvider.changes
            .merge(with: notificationCenter.publisher(for: .accountsDidChange).map { _ in () }.receive(on: DispatchQueue.main))
            .sink { [weak self] in
                Task { await self?.load() }
            }
            .store(in: &cancellables)

        // Remote Config changed `codeBrowsing` / `codeHostCIWrites` /
        // `ciLiveActivity`: "Update Token" and "Push Notifications" follow
        // in place.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.refreshStatus() }
            .store(in: &cancellables)
    }

    func load() async {
        if var stored: AccountModel = try? await storage.fetch(AccountModel.self, id: uiState.account.id) {
            stored.fillMissingRules()
            uiState.account = stored
        }
        refreshStatus()
    }

    private func refreshStatus() {
        uiState.status = statusProvider.statuses(for: [uiState.account])[uiState.account.id]
        uiState.reconnectMethod = Self.reconnectMethod(for: uiState.account, status: uiState.status, keychain: keychain)
        uiState.canUpdateToken = Self.canUpdateToken(uiState.account, reconnectMethod: uiState.reconnectMethod, featureFlags: featureFlags)
        uiState.pushSettings = AccountPushSettingsDestination.available(for: uiState.account, featureFlags: featureFlags)
    }

    /// A code host account (token) whose reconnect isn't already offered,
    /// when a write needs a new token: CI writes (`codeHostCIWrites`) or
    /// pull request reviews and merges (on with `codeBrowsing`).
    static func canUpdateToken(_ account: AccountModel, reconnectMethod: AccountWizardMethod?, featureFlags: FeatureFlags) -> Bool {
        (featureFlags.allowsCodeHostCIWrites || featureFlags.allowsCodePullRequestReviews)
            && account.providerType.codeHost != nil
            && account.authMethod == .accessToken
            && account.origin != .imported
            && reconnectMethod == nil
    }

    /// The way to fix a disconnected account from here, or `nil` (see
    /// `AccountReconnect.method(for:status:keychain:)`).
    static func reconnectMethod(for account: AccountModel, status: AccountStatus?, keychain: KeyStorable) -> AccountWizardMethod? {
        AccountReconnect.method(for: account, status: status, keychain: keychain)
    }

    func deleteAccount() async -> Bool {
        analytics.track(.buttonTap(.confirmDelete, on: .accountDetail))
        let account = uiState.account
        let storage = storage
        let keychain = keychain
        let report = await deletion.deleteAccount(account) { progress in
            try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain, progress: progress)
        }
        // Another deletion was running: nothing happened, nothing to report.
        guard !report.wasIgnored else { return false }
        if report.succeeded {
            Log.print.info("[AccountDetail] Deleted account and related data: \(account.name)")
        } else {
            Log.print.error("[AccountDetail] Failed to delete account")
        }
        analytics.track(.action(
            .deleteAccount,
            on: .accountDetail,
            result: report.succeeded ? .success : .failure,
            parameters: AnalyticsParameterKey.accountDeletionParameters(kind: account.providerType, report: report)
        ))
        return report.succeeded
    }

    func exportAccountWithRules(exportName: String, rules: AccountRules, password: String, expirationDate: Date?, appsBundles: [String]?) async -> URL? {
        guard uiState.account.isExportable else { return nil }
        let url: URL?
        do {
            url = try exporter.export(AccountExportRequest(
                account: uiState.account,
                exportName: exportName,
                rules: rules,
                password: password,
                expirationDate: expirationDate,
                appsBundles: appsBundles
            ))
        } catch {
            Log.print.error("[AccountDetail] Export failed: \(String(describing: error))")
            url = nil
        }
        analytics.track(.action(
            .exportAccount,
            on: .exportAccount,
            result: url == nil ? .failure : .success,
            parameters: AnalyticsParameterKey.exportParameters(expirationDate: expirationDate, appsBundles: appsBundles)
        ))
        return url
    }

    /// Apps of the account, sorted by name, for the export scope picker.
    func appsForExport() async -> [ExportableApp] {
        await ExportableAppsLoader.apps(for: uiState.account, storage: storage)
    }
}
