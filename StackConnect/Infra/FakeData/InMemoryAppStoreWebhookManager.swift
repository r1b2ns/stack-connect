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

    private func makeId() -> String {
        defer { nextId += 1 }
        return "wh-\(nextId)"
    }
}

/// The fake data mode's factory: one in-memory backend for every App Store
/// Connect account.
@MainActor
final class FakeAppStoreWebhookManagerFactory: AppStoreWebhookManagerMaking {

    private let manager = InMemoryAppStoreWebhookManager()

    func makeManager(for account: AccountModel, keychain: KeyStorable) -> (any AppStoreWebhookManaging)? {
        account.providerType == .apple ? manager : nil
    }
}
#endif
