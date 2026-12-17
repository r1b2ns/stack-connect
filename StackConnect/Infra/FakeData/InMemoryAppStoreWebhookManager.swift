#if DEBUG
import Foundation

/// The App Store Connect webhook endpoints in memory: the DEBUG fake data
/// mode (no call leaves the device) and the unit tests (scripted failures,
/// recorded calls). Behaves like Apple's: 10 webhooks per app (409),
/// HTTPS URLs only, pings to a disabled webhook dropped without a delivery
/// (D14), a resend adds a `redelivery` record.
@MainActor
final class InMemoryAppStoreWebhookManager: AppStoreWebhookManaging {

    enum Call: Equatable {
        case list(appId: String)
        case create(appId: String, name: String)
        case update(id: String)
        case delete(id: String)
        case ping(id: String)
        case deliveries(id: String)
        case resend(id: String)
        case fetchServerNotificationURLs(appId: String)
        case updateServerNotificationURLs(appId: String, changes: AppStoreServerNotificationURLChanges)
    }

    /// Webhooks per app id.
    var webhooksByApp: [String: [AppStoreWebhook]] = [:]
    /// Deliveries per webhook id.
    var deliveriesByWebhook: [String: [AppStoreWebhookDelivery]] = [:]
    /// Thrown by the next call of that kind (then cleared), before or after
    /// the change is applied (`appliesBeforeFailing`, D13: a 5xx that was in
    /// fact applied).
    var listErrors: [AppStoreWebhookError] = []
    var createError: AppStoreWebhookError?
    var updateError: AppStoreWebhookError?
    var deleteError: AppStoreWebhookError?
    var pingError: AppStoreWebhookError?
    var deliveriesError: AppStoreWebhookError?
    var resendError: AppStoreWebhookError?
    /// App Store Server Notifications URLs per app id.
    var serverNotificationURLsByApp: [String: AppStoreServerNotificationURLs] = [:]
    var fetchServerNotificationURLsError: AppStoreWebhookError?
    var updateServerNotificationURLsError: AppStoreWebhookError?
    var appliesBeforeFailing = false
    /// A ping of an enabled webhook records a succeeded delivery.
    var pingRecordsDelivery = true

    private(set) var calls: [Call] = []
    private var nextId = 1
    private let now: () -> Date

    static let maxWebhooksPerApp = 10

    init(now: @escaping () -> Date = { Date() }) {
        self.now = now
    }

    func webhooks(appId: String) async throws -> [AppStoreWebhook] {
        calls.append(.list(appId: appId))
        if !listErrors.isEmpty { throw listErrors.removeFirst() }
        return webhooksByApp[appId] ?? []
    }

    func createWebhook(appId: String, draft: AppStoreWebhookDraft) async throws -> AppStoreWebhook {
        calls.append(.create(appId: appId, name: draft.name))
        if let error = takeError(\.createError), !appliesBeforeFailing { throw error }
        guard (webhooksByApp[appId]?.count ?? 0) < Self.maxWebhooksPerApp else { throw AppStoreWebhookError.tooManyWebhooks }
        guard draft.url.hasPrefix("https://") else { throw AppStoreWebhookError.invalidAttribute("/data/attributes/url") }
        let webhook = AppStoreWebhook(id: makeId(), name: draft.name, url: draft.url, isEnabled: draft.isEnabled,
                                      eventTypes: draft.eventTypes)
        webhooksByApp[appId, default: []].append(webhook)
        if let error = lastAppliedError { lastAppliedError = nil; throw error }
        return webhook
    }

    func updateWebhook(id: String, changes: AppStoreWebhookChanges) async throws -> AppStoreWebhook {
        calls.append(.update(id: id))
        if let error = takeError(\.updateError), !appliesBeforeFailing { throw error }
        guard let (appId, index) = locate(id) else { throw AppStoreWebhookError.notFound }
        var webhook = webhooksByApp[appId]![index]
        if let name = changes.name { webhook.name = name }
        if let url = changes.url {
            guard url.hasPrefix("https://") else { throw AppStoreWebhookError.invalidAttribute("/data/attributes/url") }
            webhook.url = url
        }
        if let eventTypes = changes.eventTypes { webhook.eventTypes = eventTypes }
        if let isEnabled = changes.isEnabled { webhook.isEnabled = isEnabled }
        webhooksByApp[appId]![index] = webhook
        if let error = lastAppliedError { lastAppliedError = nil; throw error }
        return webhook
    }

    func deleteWebhook(id: String) async throws {
        calls.append(.delete(id: id))
        if let error = takeError(\.deleteError), !appliesBeforeFailing { throw error }
        guard let (appId, index) = locate(id) else { throw AppStoreWebhookError.notFound }
        webhooksByApp[appId]!.remove(at: index)
        deliveriesByWebhook[id] = nil
        if let error = lastAppliedError { lastAppliedError = nil; throw error }
    }

    func ping(webhookId: String) async throws {
        calls.append(.ping(id: webhookId))
        if let error = takeError(\.pingError) { throw error }
        guard let (appId, index) = locate(webhookId) else { throw AppStoreWebhookError.notFound }
        // A disabled webhook accepts the ping (201) and drops it (D14).
        guard webhooksByApp[appId]![index].isEnabled, pingRecordsDelivery else { return }
        deliveriesByWebhook[webhookId, default: []].append(
            AppStoreWebhookDelivery(id: makeId(), state: .succeeded, createdDate: now(), sentDate: now(), httpStatusCode: 200)
        )
    }

    func deliveries(webhookId: String, since: Date) async throws -> [AppStoreWebhookDelivery] {
        calls.append(.deliveries(id: webhookId))
        if let error = takeError(\.deliveriesError) { throw error }
        guard locate(webhookId) != nil else { throw AppStoreWebhookError.notFound }
        return (deliveriesByWebhook[webhookId] ?? []).filter { ($0.createdDate ?? .distantFuture) >= since }
    }

    func resendDelivery(id: String) async throws {
        calls.append(.resend(id: id))
        if let error = takeError(\.resendError) { throw error }
        guard let webhookId = deliveriesByWebhook.first(where: { $0.value.contains { $0.id == id } })?.key else {
            throw AppStoreWebhookError.notFound
        }
        deliveriesByWebhook[webhookId, default: []].append(
            AppStoreWebhookDelivery(id: makeId(), state: .succeeded, createdDate: now(), sentDate: now(), isRedelivery: true,
                                    httpStatusCode: 200)
        )
    }

    func serverNotificationURLs(appId: String) async throws -> AppStoreServerNotificationURLs {
        calls.append(.fetchServerNotificationURLs(appId: appId))
        if let error = fetchServerNotificationURLsError {
            fetchServerNotificationURLsError = nil
            throw error
        }
        return serverNotificationURLsByApp[appId] ?? AppStoreServerNotificationURLs()
    }

    /// Like App Store Connect: HTTPS URLs and `V1` / `V2` versions only.
    func updateServerNotificationURLs(appId: String, changes: AppStoreServerNotificationURLChanges) async throws -> AppStoreServerNotificationURLs {
        calls.append(.updateServerNotificationURLs(appId: appId, changes: changes))
        if let error = updateServerNotificationURLsError {
            updateServerNotificationURLsError = nil
            throw error
        }
        var urls = serverNotificationURLsByApp[appId] ?? AppStoreServerNotificationURLs()
        func apply(_ change: AppStoreServerNotificationFieldChange, to value: inout String?, isURL: Bool) throws {
            switch change {
            case .keep:
                return
            case .clear:
                value = nil
            case .set(let new):
                if isURL ? !new.hasPrefix("https://") : !["V1", "V2"].contains(new) {
                    throw AppStoreWebhookError.invalidAttribute(nil)
                }
                value = new
            }
        }
        try apply(changes.productionUrl, to: &urls.productionUrl, isURL: true)
        try apply(changes.productionVersion, to: &urls.productionVersion, isURL: false)
        try apply(changes.sandboxUrl, to: &urls.sandboxUrl, isURL: true)
        try apply(changes.sandboxVersion, to: &urls.sandboxVersion, isURL: false)
        serverNotificationURLsByApp[appId] = urls
        return urls
    }

    // MARK: - Fake data mode

    /// The webhooks behind `entries` (the stored hook directory): this
    /// manager starts empty at every launch, so the apps turned on in an
    /// earlier fake session keep theirs. Webhooks already known are left
    /// as they are.
    func restoreWebhooks(of entries: [AppStoreHookEntry]) {
        for entry in entries where locate(entry.webhookId) == nil {
            webhooksByApp[entry.appId, default: []].append(AppStoreWebhook(
                id: entry.webhookId, name: AppStoreWebhookRegistrar.namePrefix, url: "https://relay.invalid/asc/\(entry.hookId)",
                isEnabled: entry.isEnabled, eventTypes: entry.eventTypes
            ))
        }
    }

    // MARK: - Private

    /// The error of a change applied before failing (D13), thrown after it.
    private var lastAppliedError: AppStoreWebhookError?

    private func takeError(_ keyPath: ReferenceWritableKeyPath<InMemoryAppStoreWebhookManager, AppStoreWebhookError?>) -> AppStoreWebhookError? {
        guard let error = self[keyPath: keyPath] else { return nil }
        self[keyPath: keyPath] = nil
        if appliesBeforeFailing {
            lastAppliedError = error
        }
        return error
    }

    private func locate(_ id: String) -> (String, Int)? {
        for (appId, webhooks) in webhooksByApp {
            if let index = webhooks.firstIndex(where: { $0.id == id }) { return (appId, index) }
        }
        return nil
    }

    /// A new id, never one already used (restored webhooks keep theirs).
    private func makeId() -> String {
        while true {
            let id = "wh-\(nextId)"
            nextId += 1
            let isUsed = locate(id) != nil || deliveriesByWebhook.values.contains { $0.contains { $0.id == id } }
            if !isUsed { return id }
        }
    }
}

/// The fake data mode's factory: one in-memory backend for every App Store
/// Connect account.
@MainActor
final class FakeAppStoreWebhookManagerFactory: AppStoreWebhookManagerMaking {

    private let manager: InMemoryAppStoreWebhookManager

    /// `manager`: the one App Store Connect of the session (the revenue
    /// seed sets its server notification URLs, `FakeRevenueCatalog`).
    init(manager: InMemoryAppStoreWebhookManager = InMemoryAppStoreWebhookManager()) {
        self.manager = manager
    }

    func makeManager(for account: AccountModel, keychain: KeyStorable) -> (any AppStoreWebhookManaging)? {
        account.providerType == .apple ? manager : nil
    }
}
#endif
