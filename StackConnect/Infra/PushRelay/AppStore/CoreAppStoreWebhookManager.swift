import Foundation
import StackCoreRust

// MARK: - Manager

/// `AppStoreWebhookManaging` over the Rust core's `Webhooks` capability: the
/// calls run with the account's own key, inside the core. This type only maps
/// the app's models to and from the core's records
/// (`AppStoreWebhookCoreMapping`) and the core's `StackError` to
/// `AppStoreWebhookError`.
///
/// Logs never carry a webhook's URL, secret or App Store Connect's message
/// (it may echo the URL): only the operation and the error's reason.
@MainActor
final class CoreAppStoreWebhookManager: AppStoreWebhookManaging {

    /// Most deliveries read per webhook (App Store Connect's page size cap).
    static let deliveriesLimit: UInt32 = 200

    private let core: any WebhooksProtocol

    init(core: any WebhooksProtocol) {
        self.core = core
    }

    func webhooks(appId: String) async throws -> [AppStoreWebhook] {
        let infos = try await call("list") { try await self.core.fetchWebhooks(appId: appId) }
        return infos.map(AppStoreWebhookCoreMapping.webhook)
    }

    func createWebhook(appId: String, draft: AppStoreWebhookDraft) async throws -> AppStoreWebhook {
        let create = AppStoreWebhookCoreMapping.create(appId: appId, draft: draft)
        let info = try await call("create") { try await self.core.createWebhook(create: create) }
        return AppStoreWebhookCoreMapping.webhook(info)
    }

    func updateWebhook(id: String, changes: AppStoreWebhookChanges) async throws -> AppStoreWebhook {
        let update = AppStoreWebhookCoreMapping.update(changes)
        let info = try await call("update") { try await self.core.updateWebhook(webhookId: id, update: update) }
        return AppStoreWebhookCoreMapping.webhook(info)
    }

    func deleteWebhook(id: String) async throws {
        try await call("delete") { try await self.core.deleteWebhook(webhookId: id) }
    }

    func ping(webhookId: String) async throws {
        _ = try await call("ping") { try await self.core.pingWebhook(webhookId: webhookId) }
    }

    func deliveries(webhookId: String, since: Date) async throws -> [AppStoreWebhookDelivery] {
        let createdSince = AppStoreWebhookCoreMapping.createdSince(since)
        let infos = try await call("deliveries") {
            try await self.core.fetchWebhookDeliveries(webhookId: webhookId, createdSince: createdSince, limit: Self.deliveriesLimit)
        }
        return infos.map(AppStoreWebhookCoreMapping.delivery)
    }

    func resendDelivery(id: String) async throws {
        _ = try await call("resend") { try await self.core.redeliverWebhookDelivery(deliveryId: id) }
    }

    func serverNotificationURLs(appId: String) async throws -> AppStoreServerNotificationURLs {
        let urls = try await call("server_notification_urls.fetch") { try await self.core.fetchServerNotificationUrls(appId: appId) }
        return AppStoreWebhookCoreMapping.serverNotificationURLs(urls)
    }

    func updateServerNotificationURLs(appId: String, changes: AppStoreServerNotificationURLChanges) async throws -> AppStoreServerNotificationURLs {
        let update = AppStoreWebhookCoreMapping.serverNotificationUpdate(changes)
        let urls = try await call("server_notification_urls.update") {
            try await self.core.updateServerNotificationUrls(appId: appId, update: update)
        }
        return AppStoreWebhookCoreMapping.serverNotificationURLs(urls)
    }

    // MARK: - Private

    /// Runs a core call, turning its `StackError` into `AppStoreWebhookError`.
    /// Anything else (cancellation) passes through.
    private func call<T>(_ operation: String, _ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as StackError {
            let mapped = AppStoreWebhookCoreMapping.error(error)
            Log.print.error("[AppStoreWebhooks] \(operation, privacy: .public) failed: \(String(describing: mapped), privacy: .public)")
            throw mapped
        }
    }
}

// MARK: - Mapping

/// App models <-> the core's webhook records. Pure: no I/O.
enum AppStoreWebhookCoreMapping {

    // MARK: Webhooks

    /// An attribute App Store Connect omitted reads as empty / off.
    static func webhook(_ info: WebhookInfo) -> AppStoreWebhook {
        AppStoreWebhook(
            id: info.id,
            name: info.name ?? "",
            url: info.url ?? "",
            isEnabled: info.enabled ?? false,
            eventTypes: info.eventTypes.map(rawEventType)
        )
    }

    static func create(appId: String, draft: AppStoreWebhookDraft) -> WebhookCreate {
        WebhookCreate(
            appId: appId,
            name: draft.name,
            url: draft.url,
            secret: draft.secret,
            eventTypes: draft.eventTypes.map(eventType(raw:)),
            enabled: draft.isEnabled
        )
    }

    /// Only the set attributes: the core sends just those.
    static func update(_ changes: AppStoreWebhookChanges) -> WebhookUpdate {
        WebhookUpdate(
            name: changes.name,
            url: changes.url,
            secret: changes.secret,
            eventTypes: changes.eventTypes?.map(eventType(raw:)),
            enabled: changes.isEnabled
        )
    }

    // MARK: Server notification URLs

    /// A blank field reads as `nil` (empty in App Store Connect).
    static func serverNotificationURLs(_ urls: AppServerNotificationUrls) -> AppStoreServerNotificationURLs {
        func nonBlank(_ value: String?) -> String? {
            AppStoreServerNotificationURLs.isBlank(value) ? nil : value
        }
        return AppStoreServerNotificationURLs(
            productionUrl: nonBlank(urls.productionUrl),
            productionVersion: nonBlank(urls.productionVersion),
            sandboxUrl: nonBlank(urls.sandboxUrl),
            sandboxVersion: nonBlank(urls.sandboxVersion)
        )
    }

    static func serverNotificationUpdate(_ changes: AppStoreServerNotificationURLChanges) -> AppServerNotificationUrlsUpdate {
        AppServerNotificationUrlsUpdate(
            productionUrl: fieldChange(changes.productionUrl),
            productionVersion: fieldChange(changes.productionVersion),
            sandboxUrl: fieldChange(changes.sandboxUrl),
            sandboxVersion: fieldChange(changes.sandboxVersion)
        )
    }

    static func fieldChange(_ change: AppStoreServerNotificationFieldChange) -> ServerNotificationFieldChange {
        switch change {
        case .keep:           return .keep
        case .set(let value): return .set(value: value)
        case .clear:          return .clear
        }
    }

    // MARK: Event types

    /// Apple's raw value (`BUILD_UPLOAD_STATE_UPDATED`) → the core's type; a
    /// value the core doesn't know stays verbatim (`.unknown(raw:)`).
    static func eventType(raw: String) -> WebhookEventType {
        webhookEventTypeFromRaw(raw: raw)
    }

    /// The core's type → Apple's raw value.
    static func rawEventType(_ eventType: WebhookEventType) -> String {
        webhookEventTypeRaw(eventType: eventType)
    }

    // MARK: Deliveries

    static func delivery(_ info: WebhookDeliveryInfo) -> AppStoreWebhookDelivery {
        AppStoreWebhookDelivery(
            id: info.id,
            state: deliveryState(info.deliveryState),
            createdDate: date(info.createdDate),
            sentDate: date(info.sentDate),
            errorMessage: info.errorMessage,
            isRedelivery: info.redelivery ?? false,
            httpStatusCode: info.responseStatusCode.map(Int.init)
        )
    }

    /// A state the core doesn't know (or none) reads as pending: only
    /// `FAILED` deliveries are resent, so an unknown one is never resent by
    /// mistake.
    static func deliveryState(_ state: WebhookDeliveryState?) -> AppStoreWebhookDeliveryState {
        switch state {
        case .succeeded:         return .succeeded
        case .failed:            return .failed
        case .pending, .unknown, nil: return .pending
        }
    }

    // MARK: Dates

    /// `filter[createdDateGreaterThanOrEqualTo]`: an ISO 8601 date-time with
    /// a numeric offset, in UTC (`2026-12-10T08:00:00+00:00`), the form the
    /// core documents and tests. Seconds precision: the filter is inclusive
    /// and the caller already queries with a margin (D12).
    static func createdSince(_ date: Date) -> String {
        createdSinceFormatter.string(from: date)
    }

    /// App Store Connect's dates: ISO 8601 with an offset, with or without
    /// fractional seconds (`2026-12-10T08:00:00.123-08:00`).
    static func date(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        return fractionalFormatter.date(from: string) ?? plainFormatter.date(from: string)
    }

    // `DateFormatter` / `ISO8601DateFormatter` are thread-safe for formatting
    // and parsing (Foundation guarantees it since iOS 7); they're never
    // mutated after creation.
    nonisolated(unsafe) private static let createdSinceFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return formatter
    }()

    nonisolated(unsafe) private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) private static let plainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    // MARK: Errors

    /// The core's error as the registrar reads it.
    static func error(_ error: StackError) -> AppStoreWebhookError {
        switch error {
        case .Webhook(let reason, let status, let message):
            switch reason {
            case .tooManyWebhooks:  return .tooManyWebhooks
            case .invalidAttribute: return .invalidAttribute(attributePointer(in: message))
            case .forbidden:        return .forbidden
            case .unauthorized:     return .unauthorized
            case .notFound:         return .notFound
            case .rateLimited:      return .rateLimited
            case .serverError:      return .server(statusCode: Int(status))
            }
        case .Http(let status, _):
            return webhookError(httpStatus: Int(status))
        case .Network:
            return .network
        case .InvalidCredentials, .Auth, .SessionExpired:
            return .unauthorized
        case .PendingAgreements:
            // The Account Holder must accept the agreements: not a retry.
            return .forbidden
        case .Decode:
            // A 2xx App Store Connect answered but the core couldn't read:
            // the write may have been applied, so read back first (D13).
            return .server(statusCode: 0)
        case .Unsupported, .SubmissionNotRemovable, .ReleaseNotFound:
            return .invalidAttribute(nil)
        }
    }

    /// Statuses the core leaves as `Http` (not one of the webhook reasons).
    static func webhookError(httpStatus status: Int) -> AppStoreWebhookError {
        switch status {
        case 401:       return .unauthorized
        case 403:       return .forbidden
        case 404:       return .notFound
        case 429:       return .rateLimited
        case 400..<500: return .invalidAttribute(nil)
        default:        return .server(statusCode: status)
        }
    }

    /// `errors[0].source.pointer` when the core passed App Store Connect's raw
    /// JSON body (it does when no `detail` was given), else `nil`.
    static func attributePointer(in message: String) -> String? {
        guard let start = message.firstIndex(of: "{"),
              let data = String(message[start...]).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errors = object["errors"] as? [[String: Any]],
              let source = errors.first?["source"] as? [String: Any],
              let pointer = source["pointer"] as? String, !pointer.isEmpty else {
            return nil
        }
        return pointer
    }
}
