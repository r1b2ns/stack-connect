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
}

extension PushRelayDeviceStatus {
    private enum CodingKeys: String, CodingKey {
        case ownerId, deviceId, environment, canPush, hasPushToStartToken, hasAlertToken, hasReviewPushToStartToken
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(ownerId: try container.decode(String.self, forKey: .ownerId),
                  deviceId: try container.decode(String.self, forKey: .deviceId),
                  environment: try container.decode(PushRelayEnvironment.self, forKey: .environment),
                  canPush: try container.decode(Bool.self, forKey: .canPush),
                  hasPushToStartToken: try container.decode(Bool.self, forKey: .hasPushToStartToken),
                  hasAlertToken: try container.decodeIfPresent(Bool.self, forKey: .hasAlertToken) ?? false,
                  hasReviewPushToStartToken: try container.decodeIfPresent(Bool.self, forKey: .hasReviewPushToStartToken) ?? false)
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

    /// Worth a retry later as is.
    var isRetryable: Bool {
        switch self {
        case .rateLimited, .server, .offline, .network: return true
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
