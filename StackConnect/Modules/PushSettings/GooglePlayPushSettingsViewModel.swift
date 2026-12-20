import Foundation
import StackProtocols
import UserNotifications

// MARK: - Protocol

@MainActor
protocol GooglePlayPushSettingsViewModelProtocol: ObservableObject {
    var uiState: GooglePlayPushSettingsUiState { get set }
    /// The relay status, the revenue categories and the Google Play
    /// accounts with their apps (from the device: no Google call).
    func load() async
    /// "Activating your subscription…" › Try Again: the subscription is
    /// reported again and the status read again.
    func retryActivation() async
    /// The subscription flow of the status section's "See plans".
    func subscriptionFlowRequest() async -> PushSubscriptionFlowRequest
    /// The one-time prompt after the subscription lapsed: remove the
    /// webhooks (`removeWebhooks`), or keep them for 30 days.
    func answerLapsePrompt(removeWebhooks: Bool) async
    /// The webhook removal screen closed: the screen loads again.
    func webhookRemovalClosed() async
    /// Reads again whether notifications are allowed (back from iOS
    /// Settings).
    func refreshNotificationAuthorization() async
    /// An account's "Revenue alerts": on runs the Pub/Sub setup and opens
    /// the Play Console step; off removes the subscription and the hook.
    func setRevenueAlerts(_ isOn: Bool, accountId: String) async
    /// The last failed change of the account, again.
    func retry(accountId: String) async
    /// A hook category of the account (`PATCH`). Turning renewals on also
    /// turns the owner's "Subscription renewals" on (both are needed).
    func setCategory(_ category: GooglePlayRevenueCategory, isOn: Bool, accountId: String) async
    /// An owner-level revenue switch (`revenue` / `revenue_renewals`,
    /// shared with the App Store revenue alerts).
    func setAlertCategory(_ category: PushAlertCategory, isOn: Bool) async
    /// Opens the Play Console step of an account that is on.
    func showSetup(accountId: String)
    /// The no-account empty state's "Connect … Account": tracked, then the
    /// account wizard's entry on Google Play (the coordinator presents it).
    func connectAccount() -> AccountWizardEntry
    /// Polls the relay until Play Console's test notification arrives (3 s,
    /// up to 3 min); runs while the setup sheet is visible.
    func waitForTestNotification() async
    func dismissSetup()
    /// The topic was copied (by the coordinator): the sheet says so.
    func didCopyTopic()
    /// An account's "Release and rollout alerts" (local notifications of the
    /// background sync), saved on the device.
    func setReleaseAlerts(_ isOn: Bool, accountId: String) async
}

// MARK: - UiState

/// An account's action in flight, or the one that failed (for Retry).
enum GooglePlayRevenueRowAction: Equatable {
    case enable
    case disable
}

struct GooglePlayPushAccountSection: Identifiable, Equatable {
    let account: AccountModel
    /// The account's apps (archived ones left out), by name.
    var apps: [GooglePlayRevenueHookApp] = []
    var entry: GooglePlayRevenueHookEntry?
    var inFlight: GooglePlayRevenueRowAction?
    var failedAction: GooglePlayRevenueRowAction?
    var errorMessage: String?
    /// The error is someone else's to fix (Pub/Sub Admin, the Pub/Sub API,
    /// an organization policy): "Ask an Admin" shares the steps.
    var permissionRequest: StoreAccountPermissionRequest?
    var updatingCategories: Set<GooglePlayRevenueCategory> = []
    var categoryError: String?
    /// Why the account can't turn revenue alerts on (imported, Google
    /// sign-in); `nil` = eligible.
    var unavailableReason: String?
    /// "Release and rollout alerts": new releases, review results and
    /// staged rollout changes, checked by the background sync. ON by default
    /// and for every account (no relay or Google Cloud setup involved).
    var releaseAlertsOn = true
    var isUpdatingReleaseAlerts = false
    var releaseAlertsError: String?

    var id: String { account.id }
    var isOn: Bool { entry != nil }
    var isBusy: Bool { inFlight != nil }
    var isEligible: Bool { unavailableReason == nil }

    func isCategoryOn(_ category: GooglePlayRevenueCategory) -> Bool {
        entry?.isOn(category) ?? category.isOnByDefault
    }
}

/// Where the Play Console step stands.
enum GooglePlayRevenueTestState: Equatable {
    case waiting
    case received
    case timedOut
    case failed(String)
}

/// The setup sheet: the topic to paste in Play Console and whether its test
/// notification arrived.
struct GooglePlayRevenueSetup: Identifiable, Equatable {
    let accountId: String
    let accountName: String
    let topicName: String
    /// The apps the topic covers, by name: each needs the topic in Play
    /// Console.
    var appNames: [String] = []
    var state: GooglePlayRevenueTestState = .waiting
    var didCopy = false

    var id: String { accountId }

    /// "Share Steps": the Play Console step for someone with access to it.
    var shareRequest: StoreAccountPermissionRequest {
        .playConsoleNotifications(topicName: topicName, appNames: appNames)
    }
}

struct GooglePlayPushSettingsUiState: Equatable {
    var status: PushSettingsStatus = .loading
    var isLoading = false
    var accounts: [GooglePlayPushAccountSection] = []
    var showsOwnerId = false
    /// The subscription lapsed: "Remove webhooks" or "Keep for 30 days",
    /// once per lapse.
    var lapsePrompt: PushSettingsLapsePrompt?
    /// "Remove Webhooks" answered: the removal screen shows.
    var webhookRemoval: PushWebhookRemovalRequest?
    /// `/v1/alert-prefs`; `nil` until read.
    var alertPreferences: PushAlertPreferences?
    var alertPreferencesError: String?
    var updatingAlertCategories: Set<PushAlertCategory> = []
    var areNotificationsDenied = false
    var setup: GooglePlayRevenueSetup?
    /// Opened from an account's settings: only that account shows; `nil`
    /// (Settings › Push) for every Google Play account.
    var accountScope: String?
    /// Opened from an app or a project: only the accounts of its apps show
    /// (Google Play's alerts are set per account, never per app); `nil` for
    /// every Google Play account.
    var itemScope: PushSettingsItemScope?
    /// The first load is done (the empty state waits for it, so it never
    /// flashes before the accounts are read).
    var hasLoaded = false
    /// New accounts of the provider may be added (its flag): the empty
    /// state offers "Connect … Account".
    var canConnectAccount = true

    var hasAccounts: Bool { !accounts.isEmpty }

    /// The empty state's tile and wizard.
    var provider: ProviderType { .googlePlay }

    /// No Google Play account once loaded (Settings › Push, not one
    /// account's screen): the whole screen is the empty state.
    var showsEmptyState: Bool { hasLoaded && !isLoading && !hasAccounts && !isScoped }

    /// Limited to one account or to some apps' accounts (not Settings › Push).
    var isScoped: Bool { accountScope != nil || itemScope != nil }

    /// The screen's title: the scope's (an app), the scoped account's, else
    /// Google Play.
    var title: String { itemScope?.title ?? scopedAccountName ?? String(localized: "Google Play") }

    /// The scoped account's name (the screen's title) once loaded.
    var scopedAccountName: String? {
        guard let accountScope else { return nil }
        return accounts.first { $0.id == accountScope }?.account.name
    }
    var showsNotifications: Bool { alertPreferences != nil || alertPreferencesError != nil }

    /// The accounts receiving revenue alerts (their push hook is on): the
    /// "Receiving alerts" group, first. Empty: the group hides.
    var receivingAccounts: [GooglePlayPushAccountSection] { Self.grouped(accounts).receiving }

    /// The other accounts, each under its name as before.
    var otherAccounts: [GooglePlayPushAccountSection] { Self.grouped(accounts).others }

    /// An account receives (push) alerts once its revenue hook is on, after
    /// the change went through: a pending or failed toggle keeps it where it
    /// was. "Release and rollout alerts" are local notifications of the
    /// background sync (on by default), so they don't count.
    static func isReceiving(_ section: GooglePlayPushAccountSection) -> Bool {
        section.isOn
    }

    /// Splits `accounts` in order: receiving alerts, then the others.
    static func grouped(_ accounts: [GooglePlayPushAccountSection])
        -> (receiving: [GooglePlayPushAccountSection], others: [GooglePlayPushAccountSection]) {
        (accounts.filter(isReceiving), accounts.filter { !isReceiving($0) })
    }

    /// The owner-level switches that gate Google Play revenue alerts too.
    static let alertCategories: [PushAlertCategory] = [.revenue, .revenueRenewals]

    func isAlertCategoryOn(_ category: PushAlertCategory) -> Bool {
        alertPreferences?.isOn(category) ?? category.isOnByDefault
    }
}

// MARK: - Implementation

/// Settings › Push › Google Play (`GooglePlayPushSettingsView`): per Google
/// Play account, "Release and rollout alerts" (local, background sync) and
/// "Revenue alerts" on or off (Pub/Sub setup in the account's project), its
/// categories and the Play Console step.
@MainActor
final class GooglePlayPushSettingsViewModel: GooglePlayPushSettingsViewModelProtocol {

    @Published var uiState = GooglePlayPushSettingsUiState()

    private let storage: PersistentStorable
    private let service: GooglePlayRevenueAlertManaging
    private let relay: any PushRelayClienting
    private let injectedAccess: (any PushAccessResolving)?
    /// Built on first use (StoreKit, the sync and the stored accounts).
    private lazy var access: any PushAccessResolving = injectedAccess ?? PushAccessResolver.live()
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let notificationAuthorization: NotificationAuthorizationCenter
    private let releaseAlertsSettings: any GooglePlayReleaseAlertsSettingsStoring
    private let featureFlags: FeatureFlags

    init(
        storage: PersistentStorable? = nil,
        service: GooglePlayRevenueAlertManaging? = nil,
        relay: (any PushRelayClienting)? = nil,
        access: (any PushAccessResolving)? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        notificationAuthorization: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
        releaseAlertsSettings: (any GooglePlayReleaseAlertsSettingsStoring)? = nil,
        showsOwnerId: Bool = PushSettingsViewModel.isDebugBuild,
        accountScope: String? = nil,
        itemScope: PushSettingsItemScope? = nil,
        featureFlags: FeatureFlags = .shared
    ) {
        self.featureFlags = featureFlags
        self.storage = storage ?? SwiftDataStorable.shared
        self.releaseAlertsSettings = releaseAlertsSettings ?? GooglePlayReleaseAlertsSettingsStore(storage: self.storage)
        self.service = service ?? GooglePlayRevenueAlertService.shared
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.injectedAccess = access
        self.keychain = keychain
        self.analytics = analytics
        self.notificationAuthorization = notificationAuthorization
        uiState.showsOwnerId = showsOwnerId
        uiState.accountScope = accountScope
        uiState.itemScope = itemScope
    }

    // MARK: - Load

    func load() async {
        uiState.isLoading = true
        uiState.status = await loadStatus()
        uiState.accounts = await loadAccounts()
        uiState.canConnectAccount = featureFlags.canAddAccounts(of: .googlePlay)
        await loadAlertPreferences()
        await refreshNotificationAuthorization()
        uiState.hasLoaded = true
        uiState.isLoading = false
    }

    // MARK: - No account

    func connectAccount() -> AccountWizardEntry {
        Log.print.info("[PushSettings] Connect Google Play Account tapped from the empty state")
        analytics.track(.buttonTap(.pushSettingsConnectAccount, on: .pushSettingsGooglePlay,
                                   parameters: [AnalyticsParameterKey.kind: .string(ProviderType.googlePlay.rawValue)]))
        return .kind(.provider(.googlePlay))
    }

    func refreshNotificationAuthorization() async {
        uiState.areNotificationsDenied = await notificationAuthorization.authorizationStatus() == .denied
    }

    // MARK: - Subscription

    func retryActivation() async {
        guard uiState.status == .activating(isRetrying: false) else { return }
        Log.print.info("[GooglePlayPushSettings] Activation retried")
        uiState.status = .activating(isRetrying: true)
        uiState.status = await loadStatus()
    }

    func subscriptionFlowRequest() async -> PushSubscriptionFlowRequest {
        Log.print.info("[GooglePlayPushSettings] See plans tapped")
        return await access.subscriptionFlowRequest()
    }

    func answerLapsePrompt(removeWebhooks: Bool) async {
        uiState.lapsePrompt = nil
        Log.print.info("[GooglePlayPushSettings] Lapse prompt answered: \(removeWebhooks ? "remove" : "keep", privacy: .public)")
        guard removeWebhooks else { return }
        uiState.webhookRemoval = PushWebhookRemovalRequest(remover: access.webhookRemover)
    }

    func webhookRemovalClosed() async {
        uiState.webhookRemoval = nil
        await load()
    }

    private func loadStatus() async -> PushSettingsStatus {
        guard relay.isConfigured else { return .unavailable(message: PushRelayError.notConfiguredMessage) }
        guard relay.isRegistered else { return .notRegistered }
        do {
            let status = try await relay.deviceStatus()
            let resolved = await access.status(for: status)
            if uiState.lapsePrompt == nil, case .subscriptionRequired = resolved {
                uiState.lapsePrompt = access.lapsePrompt(for: status)
            }
            return resolved
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[GooglePlayPushSettings] Status not read: \(relayError.category, privacy: .public)")
            return .unavailable(message: CIWebhookError.relay(relayError).message)
        }
    }

    /// Why an account can't turn revenue alerts on, known without a
    /// request: imported (D7), or added with Google sign-in (no key to call
    /// Pub/Sub with). `nil` = eligible.
    func eligibilityError(for account: AccountModel) -> GooglePlayRevenueAlertError? {
        if account.origin != .created { return .importedAccount }
        if let credentials: GooglePlayCredentials = keychain.object(forKey: "credentials.\(account.id)"),
           credentials.googleLoginId != nil,
           credentials.serviceAccountJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .pubSub(.serviceAccountRequired)
        }
        return nil
    }

    /// What "Ask an Admin" shares for `error`, with the project and the
    /// service account email read from the account's key (never the key
    /// itself); `nil` when the person fixes it alone.
    func permissionRequest(for error: GooglePlayRevenueAlertError, account: AccountModel) -> StoreAccountPermissionRequest? {
        let serviceAccount = serviceAccount(of: account)
        return StoreAccountPermissionRequest.googlePlay(error, projectId: serviceAccount?.projectId,
                                                        serviceAccountEmail: serviceAccount?.clientEmail)
    }

    private func serviceAccount(of account: AccountModel) -> GooglePlayServiceAccount? {
        guard let credentials: GooglePlayCredentials = keychain.object(forKey: "credentials.\(account.id)") else { return nil }
        return try? GooglePlayServiceAccount(json: credentials.serviceAccountJSON)
    }

    /// The Google Play accounts (only the scoped one, if any) by name, each with its stored apps
    /// (archived ones left out) and its hook.
    private func loadAccounts() async -> [GooglePlayPushAccountSection] {
        let accounts: [AccountModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
                .filter { $0.providerType == .googlePlay }
                .scoped(to: uiState.accountScope)
                .scoped(toItems: uiState.itemScope)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            Log.print.error("[GooglePlayPushSettings] Accounts not read: \(error.localizedDescription, privacy: .public)")
            return []
        }
        let entries = await service.entries()
        var sections: [GooglePlayPushAccountSection] = []
        for account in accounts {
            let items = ((try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: account.id))) ?? nil) ?? []
            let apps = items
                .filter { !$0.isArchived }
                .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
                .map { GooglePlayRevenueHookApp(packageName: $0.packageName, name: $0.title ?? "") }
            sections.append(GooglePlayPushAccountSection(
                account: account,
                apps: apps,
                entry: entries.first { $0.accountId == account.id },
                unavailableReason: eligibilityError(for: account)?.message,
                releaseAlertsOn: await releaseAlertsSettings.isOn(accountId: account.id)
            ))
        }
        return sections
    }

    // MARK: - Owner categories

    private func loadAlertPreferences() async {
        guard relay.isRegistered else {
            uiState.alertPreferences = nil
            uiState.alertPreferencesError = nil
            return
        }
        do {
            uiState.alertPreferences = try await relay.alertPreferences()
            uiState.alertPreferencesError = nil
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[GooglePlayPushSettings] Alert preferences not read: \(relayError.category, privacy: .public)")
            uiState.alertPreferencesError = CIWebhookError.relay(relayError).message
        }
    }

    func setAlertCategory(_ category: PushAlertCategory, isOn: Bool) async {
        guard let preferences = uiState.alertPreferences, !uiState.updatingAlertCategories.contains(category),
              preferences.isOn(category) != isOn else { return }
        uiState.updatingAlertCategories.insert(category)
        uiState.alertPreferencesError = nil
        uiState.alertPreferences?.categories[category] = isOn
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(category.rawValue),
                                                    AnalyticsParameterKey.enabled: .bool(isOn)]
        do {
            uiState.alertPreferences = try await relay.updateAlertPreferences([category: isOn])
            analytics.track(.action(.toggleAlertCategory, on: .pushSettingsGooglePlay, result: .success, parameters: parameters))
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[GooglePlayPushSettings] Alert preference not saved: \(relayError.category, privacy: .public)")
            uiState.alertPreferences?.categories[category] = !isOn
            uiState.alertPreferencesError = CIWebhookError.relay(relayError).message
            parameters[AnalyticsParameterKey.errorCategory] = .string(AppStorePushError.relay(relayError).analyticsCategory.rawValue)
            analytics.track(.action(.toggleAlertCategory, on: .pushSettingsGooglePlay, result: .failure, parameters: parameters))
        }
        uiState.updatingAlertCategories.remove(category)
    }

    // MARK: - Release and rollout alerts

    func setReleaseAlerts(_ isOn: Bool, accountId: String) async {
        guard let section = section(accountId), !section.isUpdatingReleaseAlerts, section.releaseAlertsOn != isOn else { return }
        update(accountId) {
            $0.releaseAlertsOn = isOn
            $0.isUpdatingReleaseAlerts = true
            $0.releaseAlertsError = nil
        }
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(Self.releaseAlertsKind),
                                                    AnalyticsParameterKey.enabled: .bool(isOn)]
        do {
            try await releaseAlertsSettings.setOn(isOn, accountId: accountId)
            analytics.track(.action(.toggleAlertCategory, on: .pushSettingsGooglePlay, result: .success, parameters: parameters))
        } catch {
            Log.print.error("[GooglePlayPushSettings] Release alerts not saved: \(error.localizedDescription, privacy: .public)")
            update(accountId) {
                $0.releaseAlertsOn = !isOn
                $0.releaseAlertsError = String(localized: "The setting couldn't be saved. Try again.",
                                               comment: "Settings › Push › Google Play: saving 'Release and rollout alerts' on the device failed.")
            }
            parameters[AnalyticsParameterKey.errorCategory] = .string(AnalyticsErrorCategory.storage.rawValue)
            analytics.track(.action(.toggleAlertCategory, on: .pushSettingsGooglePlay, result: .failure, parameters: parameters))
        }
        update(accountId) { $0.isUpdatingReleaseAlerts = false }
    }

    /// The analytics `kind` of the release alerts toggle.
    static let releaseAlertsKind = "googleplay_releases"

    // MARK: - On / off

    func setRevenueAlerts(_ isOn: Bool, accountId: String) async {
        guard let section = section(accountId), !section.isBusy, section.isOn != isOn else { return }
        await perform(isOn ? .enable : .disable, accountId: accountId)
    }

    func retry(accountId: String) async {
        guard let section = section(accountId), !section.isBusy, let action = section.failedAction else { return }
        await perform(action, accountId: accountId)
    }

    private func perform(_ action: GooglePlayRevenueRowAction, accountId: String) async {
        guard let section = section(accountId) else { return }
        let account = section.account
        let wasRegistered = relay.isRegistered
        update(accountId) {
            $0.inFlight = action
            $0.errorMessage = nil
            $0.failedAction = nil
            $0.permissionRequest = nil
        }
        let name: AnalyticsAction = action == .enable ? .enableRevenueAlerts : .disableRevenueAlerts
        do {
            switch action {
            case .enable:
                if let error = eligibilityError(for: account) { throw error }
                let entry = try await service.enable(account: account, apps: section.apps, categories: [:])
                update(accountId) { $0.entry = entry }
                uiState.setup = GooglePlayRevenueSetup(accountId: accountId, accountName: account.name, topicName: entry.topicName,
                                                       appNames: entry.apps.map(\.displayName))
            case .disable:
                if let entry = section.entry {
                    try await service.disable(entry, account: account)
                }
                update(accountId) { $0.entry = nil }
            }
            analytics.track(.action(name, on: .pushSettingsGooglePlay, result: .success))
        } catch {
            let mapped = GooglePlayRevenueAlertError.from(error)
            let request = permissionRequest(for: mapped, account: account)
            update(accountId) {
                $0.errorMessage = mapped.message
                $0.failedAction = action
                $0.permissionRequest = request
            }
            analytics.track(.action(name, on: .pushSettingsGooglePlay, result: .failure,
                                    parameters: [AnalyticsParameterKey.errorCategory: .string(mapped.analyticsCategory.rawValue)]))
        }
        update(accountId) { $0.inFlight = nil }
        // The first account registered the device: its status and
        // categories now.
        if !wasRegistered || uiState.status == .notRegistered {
            uiState.status = await loadStatus()
        }
        if uiState.alertPreferences == nil {
            await loadAlertPreferences()
        }
        await refreshNotificationAuthorization()
    }

    // MARK: - Hook categories

    func setCategory(_ category: GooglePlayRevenueCategory, isOn: Bool, accountId: String) async {
        guard let section = section(accountId), let entry = section.entry, !section.updatingCategories.contains(category),
              entry.isOn(category) != isOn else { return }
        update(accountId) {
            $0.updatingCategories.insert(category)
            $0.categoryError = nil
            $0.entry?.categories[category.rawValue] = isOn
        }
        do {
            let updated = try await service.updateCategories([category: isOn], of: entry)
            update(accountId) { $0.entry = updated }
            // Renewals need the owner's switch too (off by default).
            if category == .renewal, isOn, !uiState.isAlertCategoryOn(.revenueRenewals) {
                await setAlertCategory(.revenueRenewals, isOn: true)
            }
            analytics.track(.action(.toggleAlertCategory, on: .pushSettingsGooglePlay, result: .success,
                                    parameters: [AnalyticsParameterKey.kind: .string(category.rawValue),
                                                 AnalyticsParameterKey.enabled: .bool(isOn)]))
        } catch {
            let mapped = GooglePlayRevenueAlertError.from(error)
            update(accountId) {
                $0.entry?.categories[category.rawValue] = !isOn
                $0.categoryError = mapped.message
            }
            analytics.track(.action(.toggleAlertCategory, on: .pushSettingsGooglePlay, result: .failure,
                                    parameters: [AnalyticsParameterKey.kind: .string(category.rawValue),
                                                 AnalyticsParameterKey.enabled: .bool(isOn),
                                                 AnalyticsParameterKey.errorCategory: .string(mapped.analyticsCategory.rawValue)]))
        }
        update(accountId) { $0.updatingCategories.remove(category) }
    }

    // MARK: - Play Console step

    func showSetup(accountId: String) {
        guard let section = section(accountId), let entry = section.entry else { return }
        uiState.setup = GooglePlayRevenueSetup(accountId: accountId, accountName: section.account.name, topicName: entry.topicName,
                                               appNames: entry.apps.map(\.displayName),
                                               state: entry.testReceived ? .received : .waiting)
    }

    func waitForTestNotification() async {
        guard let setup = uiState.setup, setup.state != .received, let entry = section(setup.accountId)?.entry else { return }
        uiState.setup?.state = .waiting
        let outcome = await service.waitForTest(entry)
        // The sheet was closed or opened for another account meanwhile.
        guard uiState.setup?.accountId == setup.accountId else { return }
        switch outcome {
        case .received(let updated):
            update(setup.accountId) { $0.entry = updated }
            uiState.setup?.state = .received
        case .timedOut:
            uiState.setup?.state = .timedOut
        case .failed(let error):
            uiState.setup?.state = .failed(error.message)
        case .cancelled:
            break
        }
    }

    func dismissSetup() {
        uiState.setup = nil
    }

    func didCopyTopic() {
        uiState.setup?.didCopy = true
    }

    // MARK: - Sections

    private func section(_ accountId: String) -> GooglePlayPushAccountSection? {
        uiState.accounts.first { $0.id == accountId }
    }

    private func update(_ accountId: String, _ change: (inout GooglePlayPushAccountSection) -> Void) {
        guard let index = uiState.accounts.firstIndex(where: { $0.id == accountId }) else { return }
        change(&uiState.accounts[index])
    }
}
