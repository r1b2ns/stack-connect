import Foundation

/// Turns repositories on and off for the CI Live Activity over push
/// (Settings › Push): the webhooks (`CIWebhookRegistering`), the list kept
/// on the device (`CIPushSubscriptionStoring`) and the token forwarding
/// (`LiveActivityTokenObserving` for the Live Activities,
/// `PushAlertTokenRefreshing` for the alert pushes), which start with the
/// first repository.
@MainActor
protocol CIPushSubscriptionManaging: AnyObject {
    func subscriptions() async -> [CIPushSubscription]
    /// Creates (or updates, for a new scope) the repository's webhook.
    func enable(repository: CodeRepository, account: AccountModel, scope: CIPushScope) async throws -> CIPushSubscription
    func disable(_ subscription: CIPushSubscription, account: AccountModel?) async throws
    /// Every hook of `account`, best effort, never throwing (the account is
    /// being deleted: its token is still in the Keychain). `repositories`
    /// is the account's stored repository list, read before the cascade
    /// drops it: the relay hooks of those repositories the device list lost
    /// track of go too. Reports the host webhooks it tried to remove and
    /// those left on the host.
    @discardableResult
    func removeAll(of account: AccountModel, repositories: [CodeRepository]) async -> PushHookRemovalReport
    /// Brings every turned-on repository's webhook events up to date with
    /// the stored alert categories (no network for them), best effort (once
    /// per launch, `PushAlertTokenController`).
    func syncWebhookEvents() async
    /// The relay now holds `preferences` (read, or saved from Settings ›
    /// Push): they are stored, and when the events they need changed, every
    /// turned-on repository's webhook is patched, best effort.
    func applyAlertPreferences(_ preferences: PushAlertPreferences) async
}

@MainActor
final class CIPushSubscriptionService: CIPushSubscriptionManaging {

    static let shared = CIPushSubscriptionService()

    /// `shared`, except in a unit-test host (which must not reach the relay
    /// nor the simulator's real store): `AccountCascadeDeleter`'s default.
    static var forAccountDeletion: (any CIPushSubscriptionManaging)? {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ? nil : shared
    }

    private let injectedRegistrar: CIWebhookRegistering?
    private let injectedStore: CIPushSubscriptionStoring?
    private let injectedObserver: LiveActivityTokenObserving?
    private let injectedAlerts: PushAlertTokenRefreshing?
    private let injectedStorage: PersistentStorable?
    private let injectedPreferences: PushAlertPreferencesStoring?

    init(
        registrar: CIWebhookRegistering? = nil,
        store: CIPushSubscriptionStoring? = nil,
        observer: LiveActivityTokenObserving? = nil,
        alerts: PushAlertTokenRefreshing? = nil,
        storage: PersistentStorable? = nil,
        preferences: PushAlertPreferencesStoring? = nil
    ) {
        self.injectedRegistrar = registrar
        self.injectedStore = store
        self.injectedObserver = observer
        self.injectedAlerts = alerts
        self.injectedStorage = storage
        self.injectedPreferences = preferences
    }

    /// Built on first use: the DEBUG fake data mode swaps the backends at
    /// launch, before.
    private lazy var registrar: CIWebhookRegistering = injectedRegistrar ?? CodeHostCIWebhookRegistrar()
    private lazy var store: CIPushSubscriptionStoring = injectedStore ?? CIPushSubscriptionStore()
    private lazy var preferences: PushAlertPreferencesStoring = injectedPreferences ?? PushAlertPreferencesStore()
    private var observer: LiveActivityTokenObserving { injectedObserver ?? LiveActivityTokenObserver.shared }
    private var alerts: PushAlertTokenRefreshing { injectedAlerts ?? PushAlertTokenController.shared }
    private var storage: PersistentStorable { injectedStorage ?? SwiftDataStorable.shared }

    func subscriptions() async -> [CIPushSubscription] {
        await store.subscriptions()
    }

    func enable(repository: CodeRepository, account: AccountModel, scope: CIPushScope) async throws -> CIPushSubscription {
        let events = PushWebhookEvents.events(for: await preferences.preferences(), host: repository.host)
        let subscription = try await registrar.register(repository: repository, account: account, scope: scope, events: events)
        await store.save(subscription)
        await observer.refresh()
        await alerts.refresh()
        return subscription
    }

    /// The repository's webhook and relay hook, then its row; on Azure
    /// DevOps, the last turned-on repository of its project also takes the
    /// project's pipeline subscriptions and relay project hook with it.
    /// Subscriptions Azure refused to delete don't stop it: thrown
    /// (`subscriptionsLeftOnHost`) once the repository is off.
    func disable(_ subscription: CIPushSubscription, account: AccountModel?) async throws {
        var leftover: CIWebhookError?
        do {
            try await registrar.unregister(subscription, account: account)
        } catch let error as CIWebhookError where error.leavesSubscriptionsOnHost {
            leftover = error
        }
        await store.remove(repositoryId: subscription.repositoryId, accountId: subscription.accountId)
        if let projectId = Self.azureProjectId(of: subscription),
           !(await store.subscriptions()).contains(where: { Self.azureProjectId(of: $0) == projectId }) {
            do {
                try await registrar.releaseAzureProject(projectId: projectId, repository: CodeHostCIWebhookRegistrar.repository(of: subscription),
                                                        account: account)
            } catch let error as CIWebhookError where error.leavesSubscriptionsOnHost {
                leftover = leftover ?? error
            } catch {
                // The repository is off either way; the project's set stays
                // until a repository of it is turned on and off again.
                Log.print.notice("[PushRelay] Azure DevOps project subscriptions not removed: \(Self.category(of: error), privacy: .public)")
            }
        }
        await observer.refresh()
        await alerts.refresh()
        if let leftover { throw leftover }
    }

    /// The Azure DevOps project GUID (lowercased) of `subscription`; `nil`
    /// on another host or when unknown.
    static func azureProjectId(of subscription: CIPushSubscription) -> String? {
        guard subscription.host == .azureDevOps, let projectId = subscription.externalProjectId, !projectId.isEmpty else { return nil }
        return projectId.lowercased()
    }

    /// In this order, each step whatever the one before answered:
    /// 1. the relay hooks: the account's turned-on repositories, plus the
    ///    relay's hooks the device list doesn't know of that belong to the
    ///    account (its id, when the relay lists it; else one of its
    ///    `repositories`, case-insensitively for Azure DevOps, that no other
    ///    account has turned on). The relay hook is what starts the Live
    ///    Activities, so it never waits on the host;
    /// 2. the host's webhooks / Azure DevOps service hooks delivering to
    ///    those hooks' URLs, with the token still stored;
    /// 3. the account's rows of the device list.
    @discardableResult
    func removeAll(of account: AccountModel, repositories: [CodeRepository]) async -> PushHookRemovalReport {
        let all = await store.subscriptions()
        let owned = all.filter { $0.accountId == account.id }
        let others = all.filter { $0.accountId != account.id }
        let orphans = await orphanRelayHooks(of: account, owned: owned, others: others, repositories: repositories)
        guard !owned.isEmpty || !orphans.isEmpty else { return .none }
        // The relay keeps one hook per repository: another account that
        // turned the same repository on shares it, and keeps it.
        let otherHookIds = Set(others.map(\.hookId))
        let removable = owned.filter { !otherHookIds.contains($0.hookId) }

        var relayFailures = 0
        var failedRelayHookIds = Set<String>()
        for hookId in removable.map(\.hookId) + orphans.map(\.hookId) {
            do {
                try await registrar.deleteRelayHook(id: hookId)
            } catch {
                relayFailures += 1
                failedRelayHookIds.insert(hookId)
                Log.print.error("[PushRelay] Relay hook of a deleted account not removed: \(Self.category(of: error), privacy: .public)")
            }
        }

        let known = Dictionary(repositories.map { (CodeRepository.comparableId($0.id), $0) }, uniquingKeysWith: { first, _ in first })
        var hostWebhooks: [(url: String, hookId: String, repository: CodeRepository)] = removable.map {
            ($0.hookURL, $0.hookId, CodeHostCIWebhookRegistrar.repository(of: $0))
        }
        for hook in orphans {
            guard let repository = known[CodeRepository.comparableId(hook.repositoryId)] else { continue }
            hostWebhooks.append((hook.url, hook.hookId, repository))
        }
        var hostFailures = 0
        var leftovers: [AccountDeletionLeftover] = []
        for webhook in hostWebhooks {
            do {
                try await registrar.removeHostWebhook(url: webhook.url, in: webhook.repository, account: account)
            } catch {
                hostFailures += 1
                // The repository's web page (from the stored list when the
                // subscription's copy has none), never the delivery URL.
                let page = known[CodeRepository.comparableId(webhook.repository.id)] ?? webhook.repository
                leftovers.append(AccountDeletionLeftover(
                    name: webhook.repository.fullPath,
                    settingsURL: webhook.repository.host.webhookSettingsURL(for: page),
                    isDisconnected: !failedRelayHookIds.contains(webhook.hookId),
                    itemId: webhook.hookId
                ))
                Log.print.notice("[PushRelay] Webhook of a deleted account left on the host: \(Self.category(of: error), privacy: .public)")
            }
        }

        // Azure DevOps projects none of the other accounts' repositories
        // still use: their pipeline subscriptions and relay project hook.
        let otherProjects = Set(others.compactMap(Self.azureProjectId(of:)))
        var released = Set<String>()
        var projectCount = 0
        for subscription in owned {
            guard let projectId = Self.azureProjectId(of: subscription), !otherProjects.contains(projectId),
                  released.insert(projectId).inserted else { continue }
            projectCount += 1
            let repository = CodeHostCIWebhookRegistrar.repository(of: subscription)
            do {
                try await registrar.releaseAzureProject(projectId: projectId, repository: repository, account: account)
            } catch {
                hostFailures += 1
                let page = known[CodeRepository.comparableId(repository.id)] ?? repository
                let leftOnHost = (error as? CIWebhookError)?.leavesSubscriptionsOnHost ?? false
                leftovers.append(AccountDeletionLeftover(
                    name: Self.azureProjectName(of: subscription),
                    settingsURL: CodeHostKind.azureDevOps.webhookSettingsURL(for: page),
                    // Refused deletes: the relay project hook went anyway.
                    isDisconnected: leftOnHost,
                    itemId: "azure-project:\(projectId)"
                ))
                Log.print.notice("[PushRelay] Azure DevOps project subscriptions of a deleted account left on the host: \(Self.category(of: error), privacy: .public)")
            }
        }

        // Gone with the account either way.
        for subscription in owned {
            await store.remove(repositoryId: subscription.repositoryId, accountId: subscription.accountId)
        }
        Log.print.info("[PushRelay] Deleted account's hooks: \(owned.count) listed, \(orphans.count) found on the relay, \(relayFailures) relay and \(hostFailures) host removals failed")
        await observer.refresh()
        await alerts.refresh()
        return PushHookRemovalReport(total: hostWebhooks.count + projectCount, leftovers: leftovers)
    }

    /// "organization/project" of an Azure DevOps repository path
    /// ("organization/project/repository").
    static func azureProjectName(of subscription: CIPushSubscription) -> String {
        let components = subscription.repositoryName.split(separator: "/")
        return components.count >= 3 ? components.prefix(2).joined(separator: "/") : subscription.repositoryName
    }

    /// The relay's CI hooks of `account` missing from the device list
    /// (`owned`): a list that lost a row, an older build's leftovers. An
    /// unreadable relay list finds none.
    private func orphanRelayHooks(of account: AccountModel, owned: [CIPushSubscription], others: [CIPushSubscription],
                                  repositories: [CodeRepository]) async -> [PushRelayHookSummary] {
        guard let host = account.providerType.codeHost else { return [] }
        let hooks: [PushRelayHookSummary]
        do {
            hooks = try await registrar.relayHooks()
        } catch {
            Log.print.notice("[PushRelay] Relay hooks not listed for a deleted account: \(Self.category(of: error), privacy: .public)")
            return []
        }
        let ownedHookIds = Set(owned.map(\.hookId))
        let otherHookIds = Set(others.map(\.hookId))
        let otherRepositoryIds = Set(others.map { CodeRepository.comparableId($0.repositoryId) })
        let accountRepositoryIds = Set(repositories.map { CodeRepository.comparableId($0.id) })
        return hooks.filter { hook in
            guard !ownedHookIds.contains(hook.hookId), !otherHookIds.contains(hook.hookId) else { return false }
            if let accountId = hook.accountId { return accountId == account.id }
            let repositoryId = CodeRepository.comparableId(hook.repositoryId)
            return hook.host == host.rawValue
                && accountRepositoryIds.contains(repositoryId)
                && !otherRepositoryIds.contains(repositoryId)
        }
    }

    private static func category(of error: Error) -> String {
        (error as? CIWebhookError)?.analyticsCategory.rawValue ?? "unknown"
    }

    // MARK: - Re-registration

    private let reRegistration = PushRelayReRegistrationRebuild()

    /// Called once at launch: every `.pushRelayDeviceReRegistered` runs
    /// `recreateHooksAfterReRegistration()`.
    func startObservingRelayReRegistration(center: NotificationCenter = .default) {
        reRegistration.observe(center: center) { [weak self] in await self?.recreateEveryHook() }
    }

    /// The relay registered the device again (it no longer knew it): the
    /// old owner's relay hooks are gone, and every turned-on repository's
    /// webhook delivers to a URL that answers 404/410. Each repository whose
    /// account is still stored is registered again with its scope and
    /// events (a new relay hook, the host webhook created for the new URL
    /// and secret, on Azure DevOps the project set too); the webhook of the
    /// old URL is removed from the host, and the stored row now carries the
    /// new hook. Best effort: a repository that fails keeps its old row
    /// (turning it off and on again repairs it).
    func recreateHooksAfterReRegistration() async {
        await reRegistration.run { [weak self] in await self?.recreateEveryHook() }
    }

    private func recreateEveryHook() async {
        let subscriptions = await store.subscriptions()
        guard !subscriptions.isEmpty else { return }
        let currentPreferences = await preferences.preferences()
        var recreated = 0
        for subscription in subscriptions {
            guard let account = (try? await storage.fetch(AccountModel.self, id: subscription.accountId)) ?? nil else { continue }
            let repository = CodeHostCIWebhookRegistrar.repository(of: subscription)
            let events = PushWebhookEvents.events(for: currentPreferences, host: subscription.host)
            do {
                var renewed = try await registrar.register(repository: repository, account: account, scope: subscription.scope, events: events)
                renewed.enabledAt = subscription.enabledAt
                if renewed.hookURL != subscription.hookURL {
                    do {
                        try await registrar.removeHostWebhook(url: subscription.hookURL, in: repository, account: account)
                    } catch {
                        Log.print.notice("[PushRelay] Old webhook left on the host: \(Self.category(of: error), privacy: .public)")
                    }
                }
                await store.save(renewed)
                recreated += 1
            } catch {
                Log.print.error("[PushRelay] Webhook not created again: \(Self.category(of: error), privacy: .public)")
            }
        }
        Log.print.info("[PushRelay] Webhooks created again after re-registration: \(recreated, privacy: .public) of \(subscriptions.count, privacy: .public)")
        await removeStaleAzureSubscriptions()
        await observer.refresh()
        await alerts.refresh()
    }

    /// Azure DevOps: once every repository has its new hooks, each project's
    /// subscriptions still delivering to a forgotten relay hook go (the old
    /// project hook's pipeline subscriptions, and any per-repository one the
    /// rebuild left). The URLs in use now stay. Best effort per project.
    private func removeStaleAzureSubscriptions() async {
        let subscriptions = await store.subscriptions().filter { $0.host == .azureDevOps }
        var byProject: [String: [CIPushSubscription]] = [:]
        for subscription in subscriptions {
            guard let projectId = Self.azureProjectId(of: subscription) else { continue }
            byProject[projectId, default: []].append(subscription)
        }
        guard !byProject.isEmpty else { return }
        var keeping = Set(subscriptions.map(\.hookURL))
        for projectId in byProject.keys {
            if let url = await registrar.azureProjectHookURL(projectId: projectId) { keeping.insert(url) }
        }
        for (projectId, owned) in byProject.sorted(by: { $0.key < $1.key }) {
            guard let first = owned.first,
                  let account = (try? await storage.fetch(AccountModel.self, id: first.accountId)) ?? nil else { continue }
            do {
                try await registrar.removeStaleAzureSubscriptions(projectId: projectId, repository: CodeHostCIWebhookRegistrar.repository(of: first),
                                                                  account: account, keeping: keeping)
            } catch {
                // Stale subscriptions only fail their deliveries; the next rebuild tries again.
                Log.print.notice("[PushRelay] Azure DevOps stale subscriptions not removed: \(Self.category(of: error), privacy: .public)")
            }
        }
    }

    func syncWebhookEvents() async {
        await updateEveryWebhook(preferences: await preferences.preferences(), hosts: CodeHostCIWebhookRegistrar.supportedHosts)
    }

    func applyAlertPreferences(_ newPreferences: PushAlertPreferences) async {
        let previous = await preferences.preferences()
        await preferences.save(newPreferences)
        // Only the hosts whose list changed (a GitHub-only category leaves
        // the GitLab hooks alone, and the other way round).
        let changed = CodeHostCIWebhookRegistrar.supportedHosts.filter { host in
            PushWebhookEvents.events(for: newPreferences, host: host) != PushWebhookEvents.events(for: previous, host: host)
        }
        guard !changed.isEmpty else { return }
        Log.print.info("[PushRelay] Alert categories changed: webhooks of \(changed.count) hosts updated")
        await updateEveryWebhook(preferences: newPreferences, hosts: changed)
    }

    /// Every turned-on repository of `hosts` whose account is still stored,
    /// with its host's events for `preferences`.
    private func updateEveryWebhook(preferences: PushAlertPreferences, hosts: Set<CodeHostKind>) async {
        for subscription in await store.subscriptions() where hosts.contains(subscription.host) {
            guard let account = (try? await storage.fetch(AccountModel.self, id: subscription.accountId)) ?? nil else { continue }
            let events = PushWebhookEvents.events(for: preferences, host: subscription.host)
            do {
                try await registrar.updateEvents(of: subscription, account: account, events: events)
            } catch {
                // Best effort: the next launch, or turning it off and on, tries again.
                Log.print.notice("[PushRelay] Webhook events left as they are: \((error as? CIWebhookError)?.analyticsCategory.rawValue ?? "unknown", privacy: .public)")
            }
        }
    }
}
