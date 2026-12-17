import Foundation

// The App Store Connect webhook API (plan `realtime-push-alerts.md` §1 and
// §8, D6): `POST/GET/PATCH/DELETE /v1/webhooks`, `POST /v1/webhookPings`,
// `GET /v1/webhooks/{id}/deliveries`, `POST /v1/webhookDeliveries`. The calls
// are made with the user's own key, by the Rust core
// (`CoreAppStoreWebhookManager`); the app only sees these types.

// MARK: - Event types

/// The webhook event types the app registers (raw values are Apple's).
enum AppStoreWebhookEventType: String, CaseIterable, Sendable {
    case appVersionStateUpdated = "APP_STORE_VERSION_APP_VERSION_STATE_UPDATED"
    case buildUploadStateUpdated = "BUILD_UPLOAD_STATE_UPDATED"
    case externalBuildStateUpdated = "BUILD_BETA_DETAIL_EXTERNAL_BUILD_STATE_UPDATED"
    case feedbackScreenshotCreated = "BETA_FEEDBACK_SCREENSHOT_SUBMISSION_CREATED"
    case feedbackCrashCreated = "BETA_FEEDBACK_CRASH_SUBMISSION_CREATED"
}

// MARK: - Models

/// One webhook of an app (`GET /v1/apps/{id}/webhooks`). The secret is never
/// read back (Apple omits it).
struct AppStoreWebhook: Equatable, Sendable, Identifiable {
    let id: String
    var name: String
    var url: String
    var isEnabled: Bool
    /// Apple's raw event types (other tools' webhooks may carry types the
    /// app doesn't know).
    var eventTypes: [String]
}

/// `POST /v1/webhooks` (with the `app` relationship).
struct AppStoreWebhookDraft: Equatable, Sendable {
    let name: String
    /// HTTPS, without user or password (409 `ENTITY_ERROR.ATTRIBUTE.INVALID`
    /// otherwise).
    let url: String
    let secret: String
    let eventTypes: [String]
    let isEnabled: Bool
}

/// `PATCH /v1/webhooks/{id}`: only the non-`nil` attributes are sent.
struct AppStoreWebhookChanges: Equatable, Sendable {
    var name: String?
    var url: String?
    var secret: String?
    var eventTypes: [String]?
    var isEnabled: Bool?

    init(name: String? = nil, url: String? = nil, secret: String? = nil, eventTypes: [String]? = nil, isEnabled: Bool? = nil) {
        self.name = name
        self.url = url
        self.secret = secret
        self.eventTypes = eventTypes
        self.isEnabled = isEnabled
    }
}

/// `deliveryState` of a delivery.
enum AppStoreWebhookDeliveryState: String, Equatable, Sendable {
    /// Apple is still waiting for the endpoint.
    case pending = "PENDING"
    case succeeded = "SUCCEEDED"
    case failed = "FAILED"
}

/// One delivery (`GET /v1/webhooks/{id}/deliveries`). It carries no event
/// id (spike): a resend is identified by the delivery id only.
struct AppStoreWebhookDelivery: Equatable, Sendable, Identifiable {
    let id: String
    let state: AppStoreWebhookDeliveryState
    let createdDate: Date?
    let sentDate: Date?
    let errorMessage: String?
    /// A resend of an earlier delivery (`redelivery`).
    let isRedelivery: Bool
    /// The endpoint's answer, when it answered.
    let httpStatusCode: Int?

    init(id: String, state: AppStoreWebhookDeliveryState, createdDate: Date? = nil, sentDate: Date? = nil,
         errorMessage: String? = nil, isRedelivery: Bool = false, httpStatusCode: Int? = nil) {
        self.id = id
        self.state = state
        self.createdDate = createdDate
        self.sentDate = sentDate
        self.errorMessage = errorMessage
        self.isRedelivery = isRedelivery
        self.httpStatusCode = httpStatusCode
    }
}

// MARK: - App Store Server Notifications

/// An app's App Store Server Notifications URLs (`subscriptionStatusUrl*`
/// of `GET /v1/apps/{id}`): production and sandbox, each with its `"V1"` /
/// `"V2"` version. An empty field is `nil`.
struct AppStoreServerNotificationURLs: Equatable, Sendable {
    var productionUrl: String?
    var productionVersion: String?
    var sandboxUrl: String?
    var sandboxVersion: String?

    init(productionUrl: String? = nil, productionVersion: String? = nil, sandboxUrl: String? = nil, sandboxVersion: String? = nil) {
        self.productionUrl = productionUrl
        self.productionVersion = productionVersion
        self.sandboxUrl = sandboxUrl
        self.sandboxVersion = sandboxVersion
    }

    /// Neither URL is set (blank counts as unset): nothing to overwrite.
    var areBothURLsEmpty: Bool {
        Self.isBlank(productionUrl) && Self.isBlank(sandboxUrl)
    }

    static func isBlank(_ value: String?) -> Bool {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// One attribute of `AppStoreServerNotificationURLChanges`.
enum AppStoreServerNotificationFieldChange: Equatable, Sendable {
    /// Not sent: App Store Connect keeps what it has.
    case keep
    case set(String)
    /// Sent as `null`: emptied.
    case clear
}

/// `PATCH /v1/apps/{id}` of the server notification URLs: only the fields
/// that aren't `.keep` are sent. It overwrites whatever is set.
struct AppStoreServerNotificationURLChanges: Equatable, Sendable {
    var productionUrl: AppStoreServerNotificationFieldChange = .keep
    var productionVersion: AppStoreServerNotificationFieldChange = .keep
    var sandboxUrl: AppStoreServerNotificationFieldChange = .keep
    var sandboxVersion: AppStoreServerNotificationFieldChange = .keep

    var isEmpty: Bool {
        [productionUrl, productionVersion, sandboxUrl, sandboxVersion].allSatisfy { $0 == .keep }
    }
}

// MARK: - Errors

/// What the webhook endpoints answer, typed (the core maps Apple's statuses
/// and error codes to these).
enum AppStoreWebhookError: Error, Equatable, Sendable {
    /// 409 `STATE_ERROR.TOO_MANY_WEBHOOKS`: the app has 10 webhooks.
    case tooManyWebhooks
    /// 409 `ENTITY_ERROR.ATTRIBUTE.INVALID` (an `http://` URL, a bad name),
    /// with Apple's attribute pointer when known.
    case invalidAttribute(String?)
    /// 403: the key's role can't manage webhooks (Account Holder, Admin or
    /// App Manager needed).
    case forbidden
    /// 401: the key was refused.
    case unauthorized
    /// 404: the app or the webhook is gone.
    case notFound
    /// 5xx. Never trusted (D13): the change may have been applied.
    case server(statusCode: Int)
    /// 429.
    case rateLimited
    /// No answer (offline, timeout).
    case network

    /// Worth a retry later as is.
    var isRetryable: Bool {
        switch self {
        case .server, .rateLimited, .network: return true
        case .tooManyWebhooks, .invalidAttribute, .forbidden, .unauthorized, .notFound: return false
        }
    }

    /// 5xx: read back before deciding (D13).
    var isServerError: Bool {
        if case .server = self { return true }
        return false
    }
}

// MARK: - Manager

/// The webhook endpoints of one App Store Connect account (its key). One
/// instance per account (`AppStoreWebhookManagerMaking`).
@MainActor
protocol AppStoreWebhookManaging: AnyObject {
    /// `GET /v1/apps/{appId}/webhooks`: every webhook of the app, ours and
    /// other tools'.
    func webhooks(appId: String) async throws -> [AppStoreWebhook]
    /// `POST /v1/webhooks` for `appId`.
    func createWebhook(appId: String, draft: AppStoreWebhookDraft) async throws -> AppStoreWebhook
    /// `PATCH /v1/webhooks/{id}`.
    func updateWebhook(id: String, changes: AppStoreWebhookChanges) async throws -> AppStoreWebhook
    /// `DELETE /v1/webhooks/{id}`.
    func deleteWebhook(id: String) async throws
    /// `POST /v1/webhookPings`: a test event to the webhook (silently
    /// dropped by Apple when the webhook is disabled, D14).
    func ping(webhookId: String) async throws
    /// `GET /v1/webhooks/{id}/deliveries` with
    /// `filter[createdDateGreaterThanOrEqualTo]=since` (required by Apple).
    func deliveries(webhookId: String, since: Date) async throws -> [AppStoreWebhookDelivery]
    /// `POST /v1/webhookDeliveries` with the delivery as `template`.
    func resendDelivery(id: String) async throws
    /// The app's App Store Server Notifications URLs (API key only; Account
    /// Holder, Admin or App Manager).
    func serverNotificationURLs(appId: String) async throws -> AppStoreServerNotificationURLs
    /// Changes the app's App Store Server Notifications URLs: only the
    /// fields that aren't `.keep`. Returns them as App Store Connect now
    /// reports them.
    func updateServerNotificationURLs(appId: String, changes: AppStoreServerNotificationURLChanges) async throws -> AppStoreServerNotificationURLs
}

/// Builds the manager of an App Store Connect account from its stored key.
@MainActor
protocol AppStoreWebhookManagerMaking {
    /// `nil` when the account can't use the webhook endpoints: an Apple ID
    /// session account (they need an API key), a key missing from the
    /// Keychain, or a connection that failed.
    func makeManager(for account: AccountModel, keychain: KeyStorable) -> (any AppStoreWebhookManaging)?
}

/// The production factory: the Rust core's `Webhooks` capability, reached
/// through the account's App Store Connect provider built from its stored
/// key (`AppleAccountConnection`, like every other core-backed feature).
@MainActor
struct CoreAppStoreWebhookManagerFactory: AppStoreWebhookManagerMaking {

    /// `nil` = `BackendEnvironment.coreProviders`, read when a manager is
    /// built. Injected by tests.
    private let coreProviders: (any CoreProviderMaking)?

    init(coreProviders: (any CoreProviderMaking)? = nil) {
        self.coreProviders = coreProviders
    }

    func makeManager(for account: AccountModel, keychain: KeyStorable) -> (any AppStoreWebhookManaging)? {
        guard account.providerType == .apple else { return nil }
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(account.id)") else {
            Log.print.notice("[AppStoreWebhooks] No stored credentials for the account")
            return nil
        }
        let connection = AppleAccountConnection(
            credentials: credentials,
            coreProviders: coreProviders ?? BackendEnvironment.coreProviders
        )
        do {
            guard let core = try connection.webhooksCapability() else {
                // An Apple ID session account: the endpoints need an API key.
                Log.print.notice("[AppStoreWebhooks] Webhooks capability not available for the account")
                return nil
            }
            return CoreAppStoreWebhookManager(core: core)
        } catch {
            Log.print.error("[AppStoreWebhooks] Couldn't connect the account: \(AnalyticsErrorCategory(connectionError: error).rawValue, privacy: .public)")
            return nil
        }
    }
}
