import Foundation

// The StackConnect relay (plan `push-subscription.md`): the only component
// that holds the APNs key. It receives the CI hosts' webhooks and starts,
// updates and ends the CI Live Activities over push. The app registers this
// device, forwards its ActivityKit push tokens and creates the webhooks; the
// user's code host tokens never leave the device.

// MARK: - Configuration

enum PushRelayConfiguration {

    /// The Info.plist key carrying the relay's host (`PUSH_RELAY_HOST`, from
    /// the git-ignored `Configs/Relay.xcconfig`).
    static let infoPlistKey = "StackPushRelayHost"

    /// The relay's base URL (`https://<host>`); `nil` when the build carries
    /// no host: push is unavailable and no request is made. Tests and the
    /// DEBUG fake data mode never reach it (`BackendEnvironment.pushRelay`).
    static let baseURL: URL? = baseURL(infoDictionary: Bundle.main.infoDictionary)

    /// The build has a relay.
    static var isConfigured: Bool { baseURL != nil }

    /// `https://<host>` from `infoDictionary`, `nil` when the key is missing,
    /// empty, unexpanded (`$(...)`) or not a plain host.
    static func baseURL(infoDictionary: [String: Any]?) -> URL? {
        guard let host = (infoDictionary?[infoPlistKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty, !host.contains("$("), !host.contains("/"), !host.contains(":") else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        return components.url
    }
}

/// The APNs environment the device's tokens belong to: a DEBUG build
/// (Xcode) gets sandbox tokens; TestFlight and the App Store get production
/// ones.
enum PushRelayEnvironment: String, Codable, Sendable, CaseIterable {
    case sandbox
    case production

    static var current: PushRelayEnvironment {
        #if DEBUG
        return .sandbox
        #else
        return .production
        #endif
    }
}

// MARK: - Identity

/// This device on the relay, answered by `POST /v1/devices` and kept in the
/// Keychain (`PushRelayIdentityStore`). `deviceSecret` authenticates every
/// other call (`Authorization: Bearer`); the relay stores only its hash.
struct PushRelayIdentity: Codable, Equatable, Sendable {
    let ownerId: String
    let deviceId: String
    let deviceSecret: String
    let environment: PushRelayEnvironment
}

/// `GET /v1/devices/me`.
struct PushRelayDeviceStatus: Codable, Equatable, Sendable {
    let ownerId: String
    let deviceId: String
    let environment: PushRelayEnvironment
    /// The owner may receive pushes: on the relay's allowlist for now (the
    /// subscription later, plan Phase 7).
    let canPush: Bool
    let hasPushToStartToken: Bool
    /// The relay holds this device's APNs token for alert pushes (code host
    /// notifications, Phase 3). `false` when an older relay leaves it out.
    var hasAlertToken = false
    /// The relay holds the app review Live Activity's push-to-start token
    /// (Phase 4). `false` when an older relay leaves it out.
    var hasReviewPushToStartToken = false
    /// The relay holds an App Attest key for this device. `false` when an
    /// older relay leaves it out.
    var attested = false
    /// The relay will refuse this device's write calls until it attests
    /// (`POST /v1/devices/me/attest`). `false` when an older relay leaves it
    /// out.
    var needsAttestation = false
    /// The owner's push subscription; `nil` without one (or from an older
    /// relay).
    var entitlement: PushRelayEntitlement?
}

/// `entitlement` of `GET /v1/devices/me`: the owner's push subscription as
/// the relay last saw it (App Store Server Notifications). Dates are unix
/// seconds on the wire.
struct PushRelayEntitlement: Codable, Equatable, Sendable {
    /// `active`, `grace`, `billing_retry`, `expired`, `revoked`, ...
    let status: String
    var productId: String?
    var expiresAt: Date?
    var graceUntil: Date?
    var autoRenew: Bool?
    var lapsedAt: Date?

    private enum CodingKeys: String, CodingKey {
        case status, productId, expiresAt, graceUntil, autoRenew, lapsedAt
    }

    init(status: String, productId: String? = nil, expiresAt: Date? = nil, graceUntil: Date? = nil,
         autoRenew: Bool? = nil, lapsedAt: Date? = nil) {
        self.status = status
        self.productId = productId
        self.expiresAt = expiresAt
        self.graceUntil = graceUntil
        self.autoRenew = autoRenew
        self.lapsedAt = lapsedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func date(_ key: CodingKeys) -> Date? {
            (try? container.decodeIfPresent(Double.self, forKey: key)).flatMap { $0 }.map { Date(timeIntervalSince1970: $0) }
        }
        self.init(status: try container.decode(String.self, forKey: .status),
                  productId: try? container.decodeIfPresent(String.self, forKey: .productId),
                  expiresAt: date(.expiresAt),
                  graceUntil: date(.graceUntil),
                  autoRenew: try? container.decodeIfPresent(Bool.self, forKey: .autoRenew),
                  lapsedAt: date(.lapsedAt))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(productId, forKey: .productId)
        try container.encodeIfPresent(expiresAt?.timeIntervalSince1970, forKey: .expiresAt)
        try container.encodeIfPresent(graceUntil?.timeIntervalSince1970, forKey: .graceUntil)
        try container.encodeIfPresent(autoRenew, forKey: .autoRenew)
        try container.encodeIfPresent(lapsedAt?.timeIntervalSince1970, forKey: .lapsedAt)
    }
}

extension PushRelayEntitlement {
    /// The subscription no longer gives access and the relay recorded when
    /// it stopped (`lapsedAt`): the one-time "Remove webhooks / Keep for 30
    /// days" prompt of Settings › Push.
    var hasLapsed: Bool { lapsedAt != nil && !Self.accessStatuses.contains(status) }

    /// The states in which the subscription gives access.
    static let accessStatuses: Set<String> = ["active", "grace"]
}

/// `POST /v1/entitlements`: the owner the device belongs to now, whether
/// it may receive pushes and its subscription (`nil` without one).
struct PushRelayEntitlementReport: Decodable, Equatable, Sendable {
    /// The most transactions one report carries (the relay's limit).
    static let maxTransactions = 10

    let ownerId: String
    let canPush: Bool
    var entitlement: PushRelayEntitlement?
    /// The relay moved the device to another owner (set by the client, not
    /// on the wire).
    var ownerChanged = false

    private enum CodingKeys: String, CodingKey {
        case ownerId, canPush, entitlement
    }

    init(ownerId: String, canPush: Bool, entitlement: PushRelayEntitlement? = nil, ownerChanged: Bool = false) {
        self.ownerId = ownerId
        self.canPush = canPush
        self.entitlement = entitlement
        self.ownerChanged = ownerChanged
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(ownerId: try container.decode(String.self, forKey: .ownerId),
                  canPush: try container.decode(Bool.self, forKey: .canPush),
                  // A malformed entitlement never fails the whole answer.
                  entitlement: (try? container.decodeIfPresent(PushRelayEntitlement.self, forKey: .entitlement)) ?? nil)
    }
}

extension PushRelayDeviceStatus {
    private enum CodingKeys: String, CodingKey {
        case ownerId, deviceId, environment, canPush, hasPushToStartToken, hasAlertToken, hasReviewPushToStartToken
        case attested, needsAttestation, entitlement
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(ownerId: try container.decode(String.self, forKey: .ownerId),
                  deviceId: try container.decode(String.self, forKey: .deviceId),
                  environment: try container.decode(PushRelayEnvironment.self, forKey: .environment),
                  canPush: try container.decode(Bool.self, forKey: .canPush),
                  hasPushToStartToken: try container.decode(Bool.self, forKey: .hasPushToStartToken),
                  hasAlertToken: try container.decodeIfPresent(Bool.self, forKey: .hasAlertToken) ?? false,
                  hasReviewPushToStartToken: try container.decodeIfPresent(Bool.self, forKey: .hasReviewPushToStartToken) ?? false,
                  attested: (try? container.decodeIfPresent(Bool.self, forKey: .attested)) ?? false,
                  needsAttestation: (try? container.decodeIfPresent(Bool.self, forKey: .needsAttestation)) ?? false,
                  // A malformed entitlement never fails the whole status.
                  entitlement: (try? container.decodeIfPresent(PushRelayEntitlement.self, forKey: .entitlement)) ?? nil)
    }
}

/// The tokens the app remembers sending to the relay (Keychain, so they're
/// sent only when they change). The relay can lose one (two concurrent
/// `PUT /v1/devices/me` overwrote each other): the app then forgets it and
/// sends it again (`PushRelayClienting.reconcileSentTokens()`).
struct PushRelaySentTokens: OptionSet, Sendable {
    let rawValue: Int

    /// The CI Live Activity's push-to-start token.
    static let pushToStart = PushRelaySentTokens(rawValue: 1 << 0)
    /// The APNs device token for alert pushes.
    static let alert = PushRelaySentTokens(rawValue: 1 << 1)
    /// The app review Live Activity's push-to-start token.
    static let reviewPushToStart = PushRelaySentTokens(rawValue: 1 << 2)

    /// Which of the cached tokens (`nil`: never sent) are set.
    init(lastPushToStartToken: String?, lastAlertToken: String?, lastReviewPushToStartToken: String?) {
        self = []
        if lastPushToStartToken != nil { insert(.pushToStart) }
        if lastAlertToken != nil { insert(.alert) }
        if lastReviewPushToStartToken != nil { insert(.reviewPushToStart) }
    }

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// For logs: never the tokens themselves.
    var logDescription: String {
        var names: [String] = []
        if contains(.pushToStart) { names.append("CI push-to-start") }
        if contains(.alert) { names.append("alert") }
        if contains(.reviewPushToStart) { names.append("review push-to-start") }
        return names.joined(separator: ", ")
    }
}

extension PushRelayDeviceStatus {
    /// The tokens in `sent` (cached as accepted) the relay reports it no
    /// longer holds.
    func missing(_ sent: PushRelaySentTokens) -> PushRelaySentTokens {
        var missing: PushRelaySentTokens = []
        if sent.contains(.pushToStart), !hasPushToStartToken { missing.insert(.pushToStart) }
        if sent.contains(.alert), !hasAlertToken { missing.insert(.alert) }
        if sent.contains(.reviewPushToStart), !hasReviewPushToStartToken { missing.insert(.reviewPushToStart) }
        return missing
    }
}

// MARK: - Hooks

/// Which runs of a repository start a Live Activity.
enum CIPushScope: String, Codable, Sendable, CaseIterable, Hashable {
    /// Runs whose actor is one of the user's logins on that host (default).
    case mine
    /// Every run of the repository.
    case all
}

/// `POST /v1/hooks`.
struct PushRelayHookRequest: Encodable, Equatable, Sendable {
    /// `CodeHostKind.rawValue`: "github", "gitlab" or "azureDevOps".
    let host: String
    /// The app's local account id.
    let accountId: String
    /// `CodeRepository.id` ("github:owner/name", "gitlab:group/app").
    let repositoryId: String
    /// `CodeRepository.fullPath` ("owner/name").
    let repositoryName: String
    let scope: CIPushScope
    /// The user's logins on the host, lowercased (scope `mine`).
    let actorLogins: [String]
    /// The user's ids on the host. GitLab: the numeric user id (`GET /user`
    /// → `id`), sent as a string of digits; merge request and note
    /// deliveries name the author only by id: without it the relay never
    /// raises `pr_review`, `pr_merged` nor `pr_comment`. Azure DevOps: the
    /// identity GUID (`_apis/connectionData` → `authenticatedUser.id`),
    /// what pull request payloads name `createdBy` / `reviewers` by. Left
    /// out (`nil`) for GitHub.
    var actorIds: [String]? = nil
    /// GitLab: the numeric project id; Azure DevOps: the Git repository
    /// GUID (`CodeRepository.externalId`). What the relay matches
    /// deliveries on (it survives renames and moves). Left out (`nil`) for
    /// GitHub.
    var externalRepositoryId: String? = nil
    /// Azure DevOps: the project GUID (deliveries from another project are
    /// ignored). Left out (`nil`) for the other hosts.
    var externalProjectId: String? = nil
    /// Azure DevOps: the repository's default branch, without
    /// `refs/heads/` (pipeline payloads don't carry it: without it the
    /// relay never raises `ci_failed_default`). Left out for the other
    /// hosts.
    var defaultBranch: String? = nil
}

/// The answer of `POST /v1/hooks`: what the webhook on the host must carry.
/// The same id and secret come back on a repeat for the same repository.
struct PushRelayHook: Decodable, Equatable, Sendable {
    let hookId: String
    /// The webhook URL (`…/ci/github/{hookId}`).
    let url: String
    /// The HMAC secret the host signs every delivery with.
    let secret: String
    /// `true` when the relay created it now (201), `false` for a repeat (200).
    var isNew = false

    enum CodingKeys: String, CodingKey {
        case hookId, url, secret
    }
}

/// One entry of `GET /v1/hooks`.
struct PushRelayHookSummary: Decodable, Equatable, Sendable {
    let hookId: String
    let host: String
    let repositoryId: String
    let repositoryName: String
    let scope: CIPushScope
    let url: String
    /// The app account the hook was created for, when the relay lists it
    /// (`nil` from a relay that doesn't).
    var accountId: String? = nil
}

// MARK: - Azure DevOps project hooks

/// `POST /v1/azure-project-hooks`: the hook an Azure DevOps project's
/// pipeline service hook subscriptions deliver to, once per project (they
/// can only filter by project). The relay fans each delivery out to the
/// owner's repository hooks of that project. Idempotent per owner and
/// project: a repeat gives the same id, URL and secret.
struct PushRelayAzureProjectHook: Decodable, Equatable, Sendable {
    let hookId: String
    let url: String
    /// The Basic auth password the subscriptions carry.
    let secret: String
    /// `true` when the relay created it now (201), `false` for a repeat (200).
    var isNew = false

    enum CodingKeys: String, CodingKey {
        case hookId, url, secret
    }
}

/// One entry of `GET /v1/azure-project-hooks`.
struct PushRelayAzureProjectHookSummary: Decodable, Equatable, Sendable {
    let hookId: String
    let url: String
    /// The project GUID.
    let externalProjectId: String
}

// MARK: - App Store Connect hooks

/// `POST /v1/asc-hooks` (plan `push-subscription.md`, "Phase 4 contract"):
/// one hook per App Store Connect app, created by the device. The relay
/// knows nothing else about the app (D3): no app id, no name.
struct PushRelayAppStoreHook: Decodable, Equatable, Sendable {
    let hookId: String
    /// The webhook URL (`<origin>/asc/<hookId>`).
    let url: String
    /// The HMAC secret App Store Connect signs every delivery with.
    let secret: String
}

/// One entry of `GET /v1/asc-hooks`.
struct PushRelayAppStoreHookSummary: Decodable, Equatable, Sendable {
    let hookId: String
    let url: String
}

// MARK: - Revenue hooks

/// `POST /v1/revenue-hooks` (and each entry of `GET /v1/revenue-hooks`): a
/// relay endpoint for one app's App Store Server Notifications V2. Like the
/// App Store Connect hooks, the relay knows no app id or name: the device
/// maps the hook id back (`AppStoreRevenueHookDirectory`). At most 20 per
/// owner (409).
struct PushRelayRevenueHook: Decodable, Equatable, Sendable {
    let hookId: String
    /// The URL set as the app's server notification URL. Never logged nor
    /// shown.
    let url: String
}

// MARK: - Google Play revenue hooks

/// One app of a Google Play revenue hook on the wire (`apps` of
/// `/v1/revenue-hooks`). `appId` defaults to the package name on the relay
/// (the deep link's app id).
struct PushRelayGooglePlayHookApp: Codable, Equatable, Sendable {
    let packageName: String
    var appId: String?

    init(packageName: String, appId: String? = nil) {
        self.packageName = packageName
        self.appId = appId
    }
}

/// `POST /v1/revenue-hooks` for Google Play: an upsert per `accountId` (a
/// second call keeps the hook id and its URL secret, and replaces the apps
/// and categories). No `oidcServiceAccount`: StackConnect authenticates the
/// push with the URL secret only (OIDC needs Service Account User, which
/// Pub/Sub Admin does not grant).
struct PushRelayGooglePlayHookRequest: Encodable, Equatable, Sendable {
    let store = "googlePlay"
    let accountId: String
    let apps: [PushRelayGooglePlayHookApp]
    /// Raw `GooglePlayRevenueCategory` values, merged on the relay's
    /// defaults.
    let categories: [String: Bool]?

    private enum CodingKeys: String, CodingKey { case store, accountId, apps, categories }
}

/// `PATCH /v1/revenue-hooks/{id}`: only the fields sent change; categories
/// merge.
struct PushRelayGooglePlayHookChanges: Encodable, Equatable, Sendable {
    var apps: [PushRelayGooglePlayHookApp]?
    var categories: [String: Bool]?
}

/// A Google Play revenue hook: the answer of the registration, of `PATCH`
/// and of the status read (`GET /v1/revenue-hooks/{id}`).
struct PushRelayGooglePlayHook: Decodable, Equatable, Sendable {
    let hookId: String
    /// The Pub/Sub push endpoint, **with its `?token=` secret**: used once,
    /// for the subscription, then dropped. Never stored, logged nor shown.
    /// Absent from a status read that leaves it out.
    let url: String?
    let accountId: String?
    let apps: [PushRelayGooglePlayHookApp]
    let categories: [String: Bool]
    /// The relay recorded a Play Console test notification for one of
    /// `apps`.
    let testReceived: Bool
    /// Seconds since 1970, relay clock.
    let lastTestAt: Double?
    let lastNotificationAt: Double?
    /// `true` when the registration created the hook (201), `false` when it
    /// found the account's (200). Not on the wire.
    var isNew = false

    init(hookId: String, url: String?, accountId: String? = nil, apps: [PushRelayGooglePlayHookApp] = [],
         categories: [String: Bool] = [:], testReceived: Bool = false, lastTestAt: Double? = nil,
         lastNotificationAt: Double? = nil, isNew: Bool = false) {
        self.hookId = hookId
        self.url = url
        self.accountId = accountId
        self.apps = apps
        self.categories = categories
        self.testReceived = testReceived
        self.lastTestAt = lastTestAt
        self.lastNotificationAt = lastNotificationAt
        self.isNew = isNew
    }

    private enum CodingKeys: String, CodingKey {
        case hookId, url, accountId, apps, categories, testReceived, lastTestAt, lastNotificationAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hookId = try container.decode(String.self, forKey: .hookId)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        accountId = try container.decodeIfPresent(String.self, forKey: .accountId)
        apps = try container.decodeIfPresent([PushRelayGooglePlayHookApp].self, forKey: .apps) ?? []
        categories = try container.decodeIfPresent([String: Bool].self, forKey: .categories) ?? [:]
        testReceived = try container.decodeIfPresent(Bool.self, forKey: .testReceived) ?? false
        lastTestAt = Self.seconds(container, .lastTestAt)
        lastNotificationAt = Self.seconds(container, .lastNotificationAt)
    }

    /// A number, or a numeric string.
    private static func seconds(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let value = try? container.decodeIfPresent(Double.self, forKey: key) { return value }
        if let text = try? container.decodeIfPresent(String.self, forKey: key) { return Double(text) }
        return nil
    }
}

// MARK: - Errors

enum PushRelayError: Error, Equatable, Sendable {
    /// The build carries no relay host (`PushRelayConfiguration`): push is
    /// unavailable, nothing was sent.
    case notConfigured
    /// No identity in the Keychain: the device never registered (or the
    /// Keychain can't be read now).
    case notRegistered
    /// 401: the relay no longer knows this device.
    case unauthorized
    /// 404.
    case notFound
    /// 501: the host isn't supported by the relay yet.
    case notSupported
    /// 429.
    case rateLimited
    /// 400 / 409 / 422: the relay refused the request.
    case rejected(statusCode: Int)
    /// 5xx and any other status.
    case server(statusCode: Int)
    case offline
    case network
    case invalidResponse
    /// App Attest couldn't prove this device to the relay (Apple's server
    /// unavailable, a key the relay refused even after a new one). Worth a
    /// retry later.
    case attestationFailed

    /// Worth a retry later as is.
    var isRetryable: Bool {
        switch self {
        case .rateLimited, .server, .offline, .network, .attestationFailed: return true
        case .notConfigured, .notRegistered, .unauthorized, .notFound, .notSupported, .rejected, .invalidResponse: return false
        }
    }

    /// Fixed, non-identifying value for logs.
    var category: String {
        switch self {
        case .notConfigured:   return "not_configured"
        case .notRegistered:   return "not_registered"
        case .unauthorized:    return "unauthorized"
        case .notFound:        return "not_found"
        case .notSupported:    return "not_supported"
        case .rateLimited:     return "rate_limited"
        case .rejected(let s): return "rejected_\(s)"
        case .server(let s):   return "server_\(s)"
        case .offline:         return "offline"
        case .network:         return "network"
        case .invalidResponse: return "invalid_response"
        case .attestationFailed: return "attestation_failed"
        }
    }

    static func from(_ error: Error) -> PushRelayError {
        if let error = error as? PushRelayError { return error }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return .offline
            default:
                return .network
            }
        }
        return .network
    }

    static func error(forStatus status: Int) -> PushRelayError? {
        switch status {
        case 200..<300:  return nil
        case 401:        return .unauthorized
        case 404:        return .notFound
        case 429:        return .rateLimited
        case 501:        return .notSupported
        case 400..<500:  return .rejected(statusCode: status)
        default:         return .server(statusCode: status)
        }
    }
}

extension PushRelayError {
    /// Shown wherever push would start while the build has no relay host.
    static var notConfiguredMessage: String {
        String(localized: "Push isn't configured in this build of StackConnect.",
               comment: "Settings › Push: the build has no push relay address, so push can't be turned on.")
    }

    /// Shown wherever a push service call fails because this device couldn't
    /// prove to Apple that it runs a genuine copy of the app (App Attest):
    /// the push service was never reached, so "didn't answer" would be wrong.
    /// Retryable: the screens keep their Try Again action.
    static var attestationFailedMessage: String {
        String(localized: "StackConnect couldn't verify this iPhone with Apple. Try again in a moment. If it keeps failing, restart your iPhone.",
               comment: "Settings › Push: Apple couldn't confirm this device runs a genuine copy of StackConnect, so push couldn't be set up. A Try Again button follows.")
    }
}

// MARK: - Hex

extension Data {
    /// Lowercase hex, two digits per byte: how APNs tokens travel to the
    /// relay.
    var pushTokenHex: String {
        map { String(format: "%02x", $0) }.joined()
    }
}

extension String {
    /// The first characters of a token or secret, for logs: never a whole
    /// one.
    var logPrefix: String {
        "\(prefix(8))…"
    }
}

// MARK: - Run jobs

/// `POST /v1/run-jobs`: the full job list of a GitHub run as the app read it
/// from the GitHub API, so the relay's CI Live Activity knows the jobs whose
/// webhook events it missed (a webhook created after the run started).
/// GitHub only. The relay answers 404 (`unknown run`, `no hook for this
/// repository`) when it doesn't follow the run: harmless.
struct PushRelayRunJobs: Encodable, Equatable, Sendable {

    /// The relay's job states (its `JobState`).
    enum State: String, Encodable, Equatable, Sendable {
        case queued, waiting, manual, running, succeeded, failed, cancelled, skipped, neutral
    }

    struct Job: Encodable, Equatable, Sendable {
        /// The GitHub job id (1–64 characters).
        let id: String
        /// Non-blank, at most `maxNameLength` characters.
        let name: String
        let state: State
        /// Unix seconds; `nil` before the job started (sent as `null`).
        let startedAt: Int?

        enum CodingKeys: String, CodingKey { case id, name, state, startedAt }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(id, forKey: .id)
            try container.encode(name, forKey: .name)
            try container.encode(state, forKey: .state)
            try container.encode(startedAt, forKey: .startedAt)
        }
    }

    /// The relay's limits.
    static let maxJobs = 100
    static let maxNameLength = 256
    static let maxIdLength = 64
    static let attemptRange = 1...10_000

    /// `CIRunActivityAttributes.runKey`.
    let runKey: String
    let attempt: Int
    let jobs: [Job]
}

/// The relay's answer to `POST /v1/run-jobs`.
struct PushRelayRunJobsResult: Decodable, Equatable, Sendable {
    var ok: Bool?
    /// Jobs the relay added to its run.
    var merged: Int?
    /// Jobs whose state it changed.
    var updated: Int?
}
