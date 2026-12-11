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
    /// Every repository of `account`, best effort (the account is being
    /// deleted: its token is still in the Keychain).
    func removeAll(of account: AccountModel) async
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
    private lazy var registrar: CIWebhookRegistering = injectedRegistrar ?? GitHubCIWebhookRegistrar()
    private lazy var store: CIPushSubscriptionStoring = injectedStore ?? CIPushSubscriptionStore()
    private lazy var preferences: PushAlertPreferencesStoring = injectedPreferences ?? PushAlertPreferencesStore()
    private var observer: LiveActivityTokenObserving { injectedObserver ?? LiveActivityTokenObserver.shared }
    private var alerts: PushAlertTokenRefreshing { injectedAlerts ?? PushAlertTokenController.shared }
    private var storage: PersistentStorable { injectedStorage ?? SwiftDataStorable.shared }

    func subscriptions() async -> [CIPushSubscription] {
        await store.subscriptions()
    }

    func enable(repository: CodeRepository, account: AccountModel, scope: CIPushScope) async throws -> CIPushSubscription {
        let events = PushWebhookEvents.events(for: await preferences.preferences())
        let subscription = try await registrar.register(repository: repository, account: account, scope: scope, events: events)
        await store.save(subscription)
        await observer.refresh()
        await alerts.refresh()
        return subscription
    }

    func disable(_ subscription: CIPushSubscription, account: AccountModel?) async throws {
        try await registrar.unregister(subscription, account: account)
        await store.remove(repositoryId: subscription.repositoryId, accountId: subscription.accountId)
        await observer.refresh()
        await alerts.refresh()
    }

    func removeAll(of account: AccountModel) async {
        let owned = await store.subscriptions().filter { $0.accountId == account.id }
        guard !owned.isEmpty else { return }
        for subscription in owned {
            do {
                try await registrar.unregister(subscription, account: account)
            } catch {
                Log.print.error("[PushRelay] Webhook of a deleted account not removed: \((error as? CIWebhookError)?.analyticsCategory.rawValue ?? "unknown", privacy: .public)")
            }
            // Gone with the account either way.
            await store.remove(repositoryId: subscription.repositoryId, accountId: subscription.accountId)
        }
        await observer.refresh()
        await alerts.refresh()
    }

    func syncWebhookEvents() async {
        await updateEveryWebhook(events: PushWebhookEvents.events(for: await preferences.preferences()))
    }

    func applyAlertPreferences(_ newPreferences: PushAlertPreferences) async {
        let previous = PushWebhookEvents.events(for: await preferences.preferences())
        await preferences.save(newPreferences)
        let events = PushWebhookEvents.events(for: newPreferences)
        guard events != previous else { return }
        Log.print.info("[PushRelay] Alert categories changed: webhooks set to \(events.count) events")
        await updateEveryWebhook(events: events)
    }

    /// Every turned-on GitHub repository whose account is still stored.
    private func updateEveryWebhook(events: [String]) async {
        for subscription in await store.subscriptions() where subscription.host == .github {
            guard let account = (try? await storage.fetch(AccountModel.self, id: subscription.accountId)) ?? nil else { continue }
            do {
                try await registrar.updateEvents(of: subscription, account: account, events: events)
            } catch {
                // Best effort: the next launch, or turning it off and on, tries again.
                Log.print.notice("[PushRelay] Webhook events left as they are: \((error as? CIWebhookError)?.analyticsCategory.rawValue ?? "unknown", privacy: .public)")
            }
        }
    }
}
