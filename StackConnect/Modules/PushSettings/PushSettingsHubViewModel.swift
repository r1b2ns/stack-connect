import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol PushSettingsHubViewModelProtocol: ObservableObject {
    var uiState: PushSettingsHubUiState { get set }
    /// The GitHub, GitLab, Azure DevOps and App Store Connect rows' summaries, from the device
    /// only (stored accounts, turned-on repositories and apps); then, once
    /// the device is on the relay, the "Background checks" toggle
    /// (`GET /v1/alert-prefs`).
    func load() async
    /// Turns the relay's silent background pushes on or off
    /// (`background_sync`, `PUT /v1/alert-prefs`).
    func setBackgroundSync(_ isOn: Bool) async
}

// MARK: - UiState

/// A code host row's secondary text (GitHub, GitLab, Azure DevOps).
enum PushSettingsGitHubSummary: Equatable {
    case loading
    /// No account of the host connected (its screen says how to add one).
    case noAccount
    /// How many repositories of the host's accounts are turned on (0: off).
    case repositoriesOn(Int)
}

/// The App Store Connect row's secondary text.
enum PushSettingsAppStoreSummary: Equatable {
    case loading
    /// No App Store Connect account connected.
    case noAccount
    /// How many apps of the connected App Store Connect accounts are on
    /// (0: off).
    case appsOn(Int)
}

struct PushSettingsHubUiState: Equatable {
    var gitHub: PushSettingsGitHubSummary = .loading
    var gitLab: PushSettingsGitHubSummary = .loading
    /// Always shown, like GitHub and GitLab ("Not connected" without an
    /// account: its screen offers to connect one).
    var azureDevOps: PushSettingsGitHubSummary = .loading
    var appStoreConnect: PushSettingsAppStoreSummary = .loading
    /// Google Play: the apps of the accounts with "Release and rollout
    /// alerts" (ON by default) or "Revenue alerts" on.
    var googlePlay: PushSettingsAppStoreSummary = .loading
    /// The code hosts not supported yet, in `CodeHostKind` order ("Coming
    /// soon"), shown whether or not the user has an account on them.
    /// The build has a push relay (`PushRelayConfiguration`); without one
    /// the screen says push isn't configured.
    var isRelayConfigured = true
    var comingSoonHosts: [CodeHostKind] = CodeHostKind.allCases.filter { !CodeHostCIWebhookRegistrar.supportedHosts.contains($0) }
    /// "Background checks" (`background_sync`); `nil` (hidden) until the
    /// device is on the relay and its categories are known.
    var backgroundSync: Bool?
    var isUpdatingBackgroundSync = false
    var backgroundSyncError: String?

    var showsBackgroundSync: Bool { backgroundSync != nil }

    /// The code host rows, in `CodeHostKind` order: every supported host
    /// (GitHub, GitLab, Azure DevOps), with or without an account.
    var hostRows: [CodeHostKind] = CodeHostKind.allCases.filter { CodeHostCIWebhookRegistrar.supportedHosts.contains($0) }

    /// The summary of `host`'s row.
    func summary(of host: CodeHostKind) -> PushSettingsGitHubSummary {
        switch host {
        case .github:      return gitHub
        case .gitlab:      return gitLab
        case .azureDevOps: return azureDevOps
        }
    }
}

// MARK: - Implementation

/// Settings › Push: App Store Connect (`HomeRoute.pushSettingsAppStoreConnect`),
/// Google Play (`HomeRoute.pushSettingsGooglePlay`), then one row per code
/// host. GitHub, GitLab and Azure DevOps open their
/// settings (`HomeRoute.pushSettingsGitHub` / `.pushSettingsGitLab` /
/// `.pushSettingsAzureDevOps`); every row shows with or without an account
/// (each screen offers to connect one).
@MainActor
final class PushSettingsHubViewModel: PushSettingsHubViewModelProtocol {

    @Published var uiState = PushSettingsHubUiState()

    private let storage: PersistentStorable
    private let service: CIPushSubscriptionManaging
    private let appStorePush: AppStorePushManaging
    private let revenueHooks: AppStoreRevenueHookStoring
    private let playRevenueHooks: GooglePlayRevenueHookStoring
    private let playReleaseAlerts: any GooglePlayReleaseAlertsSettingsStoring

    private let relay: any PushRelayClienting
    private let preferences: PushAlertPreferencesStoring
    private let analytics: AnalyticsTracking

    init(storage: PersistentStorable? = nil, service: CIPushSubscriptionManaging? = nil, appStorePush: AppStorePushManaging? = nil,
         revenueHooks: AppStoreRevenueHookStoring? = nil,
         playRevenueHooks: GooglePlayRevenueHookStoring? = nil,
         playReleaseAlerts: (any GooglePlayReleaseAlertsSettingsStoring)? = nil,
         relay: (any PushRelayClienting)? = nil, preferences: PushAlertPreferencesStoring? = nil,
         analytics: AnalyticsTracking = AnalyticsService.shared) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.storage = storage
        self.preferences = preferences ?? PushAlertPreferencesStore(storage: storage)
        self.analytics = analytics
        self.service = service ?? CIPushSubscriptionService.shared
        self.appStorePush = appStorePush ?? AppStorePushService.shared
        self.revenueHooks = revenueHooks ?? AppStoreRevenueHookStore()
        self.playRevenueHooks = playRevenueHooks ?? GooglePlayRevenueHookStore()
        self.playReleaseAlerts = playReleaseAlerts ?? GooglePlayReleaseAlertsSettingsStore(storage: storage)
    }

    func load() async {
        uiState.isRelayConfigured = relay.isConfigured
        await loadSummaries()
        await loadBackgroundSync()
    }

    private func loadSummaries() async {
        let accounts: [AccountModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
        } catch {
            Log.print.error("[PushSettings] Accounts not read: \(error.localizedDescription, privacy: .public)")
            uiState.gitHub = .noAccount
            uiState.gitLab = .noAccount
            uiState.azureDevOps = .noAccount
            uiState.appStoreConnect = .noAccount
            uiState.googlePlay = .noAccount
            return
        }
        await loadAppStoreConnect(accounts)
        await loadGooglePlay(accounts)
        let subscriptions = await service.subscriptions()
        uiState.gitHub = Self.summary(of: .github, accounts: accounts, subscriptions: subscriptions)
        uiState.gitLab = Self.summary(of: .gitlab, accounts: accounts, subscriptions: subscriptions)
        uiState.azureDevOps = Self.summary(of: .azureDevOps, accounts: accounts, subscriptions: subscriptions)
    }

    /// `host`'s repositories on. Only the accounts still connected count (a
    /// deleted account's repositories are turned off with it).
    private static func summary(of host: CodeHostKind, accounts: [AccountModel],
                                subscriptions: [CIPushSubscription]) -> PushSettingsGitHubSummary {
        let ids = Set(accounts.filter { $0.providerType.codeHost == host }.map(\.id))
        guard !ids.isEmpty else { return .noAccount }
        return .repositoriesOn(subscriptions.filter { $0.host == host && ids.contains($0.accountId) }.count)
    }

    // MARK: - Background checks

    /// The stored value first (no wait), then the relay's (the source of
    /// truth). Hidden before the device registers with its first app or
    /// repository: the relay has no categories for it yet.
    private func loadBackgroundSync() async {
        guard relay.isConfigured, relay.isRegistered else {
            uiState.backgroundSync = nil
            return
        }
        if uiState.backgroundSync == nil {
            uiState.backgroundSync = await preferences.preferences().isOn(.backgroundSync)
        }
        do {
            let current = try await relay.alertPreferences()
            await preferences.save(current)
            uiState.backgroundSync = current.isOn(.backgroundSync)
            uiState.backgroundSyncError = nil
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushSettings] Alert preferences not read: \(relayError.category, privacy: .public)")
            uiState.backgroundSyncError = CIWebhookError.relay(relayError).message
        }
    }

    func setBackgroundSync(_ isOn: Bool) async {
        guard let current = uiState.backgroundSync, current != isOn, !uiState.isUpdatingBackgroundSync else { return }
        uiState.isUpdatingBackgroundSync = true
        uiState.backgroundSyncError = nil
        uiState.backgroundSync = isOn
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(PushAlertCategory.backgroundSync.rawValue),
                                                    AnalyticsParameterKey.enabled: .bool(isOn)]
        do {
            let saved = try await relay.updateAlertPreferences([.backgroundSync: isOn])
            await preferences.save(saved)
            uiState.backgroundSync = saved.isOn(.backgroundSync)
            analytics.track(.action(.toggleAlertCategory, on: .pushSettings, result: .success, parameters: parameters))
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushSettings] Background checks not saved: \(relayError.category, privacy: .public)")
            uiState.backgroundSync = !isOn
            uiState.backgroundSyncError = CIWebhookError.relay(relayError).message
            parameters[AnalyticsParameterKey.errorCategory] = .string(AppStorePushError.relay(relayError).analyticsCategory.rawValue)
            analytics.track(.action(.toggleAlertCategory, on: .pushSettings, result: .failure, parameters: parameters))
        }
        uiState.isUpdatingBackgroundSync = false
    }

    // MARK: - Summaries

    /// Apps on of the App Store Connect accounts still connected: an app
    /// counts once when its webhook alerts or its "Revenue alerts" (or
    /// both) are on.
    private func loadAppStoreConnect(_ accounts: [AccountModel]) async {
        let appleIds = Set(accounts.filter { $0.providerType == .apple }.map(\.id))
        guard !appleIds.isEmpty else {
            uiState.appStoreConnect = .noAccount
            return
        }
        let webhookApps = await appStorePush.entries().filter { appleIds.contains($0.accountId) }.map(\.appKey)
        let revenueApps = await revenueHooks.entries().filter { appleIds.contains($0.accountId) }.map(\.appKey)
        uiState.appStoreConnect = .appsOn(Set(webhookApps).union(revenueApps).count)
    }

    /// Apps of the Google Play accounts still connected with an alert on:
    /// every stored app (archived ones left out) of an account with "Release
    /// and rollout alerts" on, and the apps of its "Revenue alerts" hook.
    /// Each app counts once.
    private func loadGooglePlay(_ accounts: [AccountModel]) async {
        let playIds = Set(accounts.filter { $0.providerType == .googlePlay }.map(\.id))
        guard !playIds.isEmpty else {
            uiState.googlePlay = .noAccount
            return
        }
        var apps = Set(await playRevenueHooks.entries()
            .filter { playIds.contains($0.accountId) }
            .flatMap { entry in entry.apps.map { "\(entry.accountId)|\($0.packageName)" } })
        let releaseAlertsOff = await playReleaseAlerts.offAccountIds()
        for accountId in playIds.subtracting(releaseAlertsOff) {
            let items = ((try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: accountId))) ?? nil) ?? []
            apps.formUnion(items.filter { !$0.isArchived }.map { "\(accountId)|\($0.packageName)" })
        }
        uiState.googlePlay = .appsOn(apps.count)
    }
}
