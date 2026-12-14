import APIProviderFirebase
import Foundation

// Cloud Pub/Sub (REST v1) in the Google Play account's own Google Cloud
// project, with the account's service account key: the topic Play Console
// publishes Real-time developer notifications to, its Publisher grant for
// Google Play, and the push subscription to the relay's revenue hook (plan
// `push-subscription.md`, "Phase 5 contract: Google Play revenue alerts").
//
// Nothing here logs a URL, a body or a token: only the call's name and a
// fixed error category. The push endpoint (relay URL with its `?token=`
// secret) is in the subscription bodies; the Network Audit masks it
// (`NetworkAuditRelayMasker.maskRelayURLs`).

// MARK: - Transport

/// Sends one request to Google. Production uses a
/// `URLSessionConfiguration.default` session (the Network Audit records it,
/// the `Authorization` header and the relay URL masked); tests answer from
/// stubs and read the bodies.
protocol GoogleCloudTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionGoogleCloudTransport: GoogleCloudTransport {

    /// Lazy, so it's built after the Network Audit installed itself on the
    /// default configuration.
    static let session = URLSession(configuration: .default)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GooglePubSubError.invalidResponse }
        return (data, http)
    }
}

// MARK: - Errors

enum GooglePubSubError: Error, Equatable, Sendable {
    /// The account was added with "Sign in with Google": there is no key
    /// to call Pub/Sub with.
    case serviceAccountRequired
    /// The key file has no `project_id`.
    case missingProjectId
    /// The key is gone from the Keychain, or isn't a usable key.
    case missingCredentials
    /// Google refused the key (token exchange failed, or 401).
    case unauthenticated
    /// 403 `PERMISSION_DENIED`: the service account lacks Pub/Sub Admin on
    /// the project.
    case permissionDenied(projectId: String)
    /// 403 `SERVICE_DISABLED`: the Cloud Pub/Sub API is off in the project.
    case apiDisabled(projectId: String)
    /// 400 `FAILED_PRECONDITION` (setIamPolicy): an organization policy
    /// (Domain restricted sharing) blocks the Google Play grant.
    case organizationPolicy
    case notFound
    /// Any other 4xx.
    case rejected(statusCode: Int)
    /// 5xx, 429.
    case server(statusCode: Int)
    case offline
    case network
    case invalidResponse

    /// Worth a retry later as is.
    var isRetryable: Bool {
        switch self {
        case .server, .offline, .network: return true
        default: return false
        }
    }

    /// Fixed, non-identifying value for logs.
    var category: String {
        switch self {
        case .serviceAccountRequired: return "service_account_required"
        case .missingProjectId:       return "missing_project_id"
        case .missingCredentials:     return "missing_credentials"
        case .unauthenticated:        return "unauthenticated"
        case .permissionDenied:       return "permission_denied"
        case .apiDisabled:            return "api_disabled"
        case .organizationPolicy:     return "organization_policy"
        case .notFound:               return "not_found"
        case .rejected(let status):   return "rejected_\(status)"
        case .server(let status):     return "server_\(status)"
        case .offline:                return "offline"
        case .network:                return "network"
        case .invalidResponse:        return "invalid_response"
        }
    }

    var analyticsCategory: AnalyticsErrorCategory {
        switch self {
        case .serviceAccountRequired, .missingProjectId, .missingCredentials: return .validation
        case .unauthenticated:                                                return .invalidCredentials
        case .permissionDenied, .apiDisabled, .organizationPolicy:            return .forbidden
        case .offline, .network:                                              return .network
        case .server, .invalidResponse:                                       return .server
        case .notFound, .rejected:                                            return .unknown
        }
    }

    var message: String {
        switch self {
        case .serviceAccountRequired:
            return String(localized: "Revenue alerts need a Google Play account connected with a service account key. Accounts added with Sign in with Google can't set them up.",
                          comment: "Settings › Push › Google Play: why an account added with Sign in with Google can't turn on revenue alerts. 'Sign in with Google' is Google's button name.")
        case .missingProjectId:
            return String(localized: "This account's key names no Google Cloud project (project_id). Connect the account again with a new JSON key.",
                          comment: "Settings › Push › Google Play: the stored service account key has no project_id. 'project_id' is the JSON field name: keep it.")
        case .missingCredentials:
            return String(localized: "This account's key is missing. Connect the account again, then try again.",
                          comment: "Settings › Push › App Store Connect: the account's API key is gone from the Keychain.")
        case .unauthenticated:
            return String(localized: "Google refused this account's key. Connect the account again with a new JSON key.",
                          comment: "Settings › Push › Google Play: Google rejected the service account key while setting up revenue alerts.")
        case .permissionDenied(let projectId):
            return String(localized: "The service account can't manage Pub/Sub in project \(projectId). In Google Cloud › IAM, give it the Pub/Sub Admin role on that project, then try again.",
                          comment: "Settings › Push › Google Play: revenue alerts setup got 403. The placeholder is the Google Cloud project id. 'Pub/Sub Admin' is Google's role name: keep it.")
        case .apiDisabled(let projectId):
            return String(localized: "The Cloud Pub/Sub API is off in project \(projectId). Enable it in Google Cloud › APIs & Services, wait a few minutes, then try again.",
                          comment: "Settings › Push › Google Play: the Pub/Sub API is disabled in the project. The placeholder is the Google Cloud project id. 'Cloud Pub/Sub API' and 'APIs & Services' are Google's names: keep them.")
        case .organizationPolicy:
            return String(localized: "Your organization's policy (Domain restricted sharing) blocks Google Play from publishing to the topic. Ask your Google Cloud admin to allow it for this project.",
                          comment: "Settings › Push › Google Play: an organization policy refused the Pub/Sub Publisher grant for Google Play. 'Domain restricted sharing' is Google's policy name.")
        case .notFound, .rejected, .invalidResponse:
            return String(localized: "Google Cloud refused the change. Try again later.",
                          comment: "Settings › Push › Google Play: Pub/Sub refused a request for another reason.")
        case .server:
            return String(localized: "Google Cloud didn't answer. Try again in a moment.",
                          comment: "Settings › Push › Google Play: Pub/Sub answered 5xx or 429.")
        case .offline, .network:
            return String(localized: "You're offline. Connect to the internet and try again.",
                          comment: "Code host error: no internet connection.")
        }
    }

    static func from(_ error: Error) -> GooglePubSubError {
        if let error = error as? GooglePubSubError { return error }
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

    /// The error of a non-2xx answer, from Google's
    /// `{"error": {"code", "message", "status", "details": [{"reason"}]}}`.
    static func from(statusCode: Int, body: Data, projectId: String) -> GooglePubSubError {
        let wire = (try? JSONDecoder().decode(GoogleErrorWire.self, from: body))?.error
        let status = wire?.status ?? ""
        let reasons = Set((wire?.details ?? []).compactMap(\.reason))
        let message = (wire?.message ?? "").lowercased()
        switch statusCode {
        case 401:
            return .unauthenticated
        case 403:
            if reasons.contains("SERVICE_DISABLED") || reasons.contains("API_DISABLED")
                || message.contains("has not been used in project") || message.contains("it is disabled") {
                return .apiDisabled(projectId: projectId)
            }
            return .permissionDenied(projectId: projectId)
        case 400 where status == "FAILED_PRECONDITION" || message.contains("organization policy")
            || message.contains("constraints/iam.allowedpolicymemberdomains"):
            return .organizationPolicy
        case 404:
            return .notFound
        case 429, 500...599:
            return .server(statusCode: statusCode)
        default:
            return .rejected(statusCode: statusCode)
        }
    }

    private struct GoogleErrorWire: Decodable {
        struct Body: Decodable {
            struct Detail: Decodable { let reason: String? }
            let code: Int?
            let message: String?
            let status: String?
            let details: [Detail]?
        }
        let error: Body
    }
}

// MARK: - Client

/// What turning Google Play revenue alerts on and off needs from Pub/Sub.
protocol GooglePubSubClienting: Sendable {
    /// `PUT projects/{p}/topics/{t}` `{}`. `false` when it already existed
    /// (409): reused.
    @discardableResult
    func createTopic(projectId: String, topicId: String) async throws -> Bool
    /// Adds `member` to the topic's `roles/pubsub.publisher` binding when
    /// missing (`GET …/topics/{t}:getIamPolicy` with no body, then
    /// `POST …/topics/{t}:setIamPolicy` `{"policy": …}` with the read etag;
    /// an etag conflict reads and tries once more). The rest of the policy
    /// is kept as read.
    func grantPublisher(projectId: String, topicId: String, member: String) async throws
    /// `PUT projects/{p}/subscriptions/{s}` pushing to `pushEndpoint`; when
    /// it exists (409), `POST …:modifyPushConfig` points it at `pushEndpoint`.
    func upsertPushSubscription(projectId: String, subscriptionId: String, topicId: String, pushEndpoint: String) async throws
    /// `DELETE projects/{p}/subscriptions/{s}`; already gone counts as
    /// deleted.
    func deleteSubscription(projectId: String, subscriptionId: String) async throws
}

/// The Pub/Sub REST client of one service account.
struct GooglePubSubClient: GooglePubSubClienting {

    static let baseURL = URL(string: "https://pubsub.googleapis.com/v1/")!
    /// The narrowest scope Pub/Sub accepts.
    static let scope = "https://www.googleapis.com/auth/pubsub"
    static let publisherRole = "roles/pubsub.publisher"
    /// Google Play's own account, which publishes RTDN to the topic.
    static let playPublisher = "serviceAccount:google-play-developer-notifications@system.gserviceaccount.com"

    let transport: GoogleCloudTransport
    /// A bearer token with `scope`.
    let accessToken: @Sendable () async throws -> String

    init(transport: GoogleCloudTransport = URLSessionGoogleCloudTransport(),
         accessToken: @escaping @Sendable () async throws -> String) {
        self.transport = transport
        self.accessToken = accessToken
    }

    // MARK: Bodies (exact, the tests read them)

    /// The push subscription: 30 s to acknowledge, 7 days of retention,
    /// 10 s → 600 s backoff, and an empty `expirationPolicy` (never expires:
    /// the default would delete it after 31 days without a sale). No
    /// dead-letter topic, filter nor unwrapping (the relay reads the
    /// wrapped envelope).
    static func subscriptionBody(projectId: String, topicId: String, pushEndpoint: String) -> [String: Any] {
        [
            "topic": "projects/\(projectId)/topics/\(topicId)",
            "pushConfig": ["pushEndpoint": pushEndpoint],
            "ackDeadlineSeconds": 30,
            "messageRetentionDuration": "604800s",
            "retryPolicy": ["minimumBackoff": "10s", "maximumBackoff": "600s"],
            "expirationPolicy": [String: Any]()
        ]
    }

    /// `policy` with `member` in the `role` binding (no condition), or
    /// `nil` when it's already there. Every other field (etag, version,
    /// other bindings, audit configs) is kept as read.
    static func policy(_ policy: [String: Any], adding member: String, to role: String) -> [String: Any]? {
        var updated = policy
        var bindings = (policy["bindings"] as? [[String: Any]]) ?? []
        if let index = bindings.firstIndex(where: { ($0["role"] as? String) == role && $0["condition"] == nil }) {
            var members = (bindings[index]["members"] as? [String]) ?? []
            guard !members.contains(member) else { return nil }
            members.append(member)
            bindings[index]["members"] = members
        } else {
            bindings.append(["role": role, "members": [member]])
        }
        updated["bindings"] = bindings
        return updated
    }

    // MARK: Calls

    func createTopic(projectId: String, topicId: String) async throws -> Bool {
        do {
            _ = try await call("PUT", "projects/\(projectId)/topics/\(topicId)", body: [String: Any](), projectId: projectId, name: "topic")
            Log.print.info("[PubSub] Topic created")
            return true
        } catch GooglePubSubError.rejected(statusCode: 409) {
            Log.print.info("[PubSub] Topic already there: reused")
            return false
        }
    }

    func grantPublisher(projectId: String, topicId: String, member: String) async throws {
        let path = "projects/\(projectId)/topics/\(topicId)"
        for attempt in 1...2 {
            // `topics.getIamPolicy` is a GET with no body (a POST is 404).
            let data = try await call("GET", "\(path):getIamPolicy", body: nil, projectId: projectId, name: "getIamPolicy")
            guard let current = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw GooglePubSubError.invalidResponse
            }
            guard let updated = Self.policy(current, adding: member, to: Self.publisherRole) else {
                Log.print.info("[PubSub] Publisher grant already there")
                return
            }
            do {
                _ = try await call("POST", "\(path):setIamPolicy", body: ["policy": updated], projectId: projectId, name: "setIamPolicy")
                Log.print.info("[PubSub] Publisher granted")
                return
            } catch GooglePubSubError.rejected(statusCode: 409) where attempt == 1 {
                // Etag conflict (ABORTED): someone changed the policy
                // meanwhile. Read it again and try once more.
                Log.print.notice("[PubSub] Policy changed meanwhile: reading it again")
            }
        }
        throw GooglePubSubError.rejected(statusCode: 409)
    }

    func upsertPushSubscription(projectId: String, subscriptionId: String, topicId: String, pushEndpoint: String) async throws {
        let path = "projects/\(projectId)/subscriptions/\(subscriptionId)"
        do {
            _ = try await call("PUT", path, body: Self.subscriptionBody(projectId: projectId, topicId: topicId, pushEndpoint: pushEndpoint),
                               projectId: projectId, name: "subscription")
            Log.print.info("[PubSub] Push subscription created")
        } catch GooglePubSubError.rejected(statusCode: 409) {
            _ = try await call("POST", "\(path):modifyPushConfig", body: ["pushConfig": ["pushEndpoint": pushEndpoint]],
                               projectId: projectId, name: "modifyPushConfig")
            Log.print.info("[PubSub] Push subscription already there: endpoint updated")
        }
    }

    func deleteSubscription(projectId: String, subscriptionId: String) async throws {
        do {
            _ = try await call("DELETE", "projects/\(projectId)/subscriptions/\(subscriptionId)", body: nil, projectId: projectId,
                               name: "deleteSubscription")
            Log.print.info("[PubSub] Push subscription deleted")
        } catch GooglePubSubError.notFound {
            Log.print.info("[PubSub] Push subscription already gone")
        }
    }

    // MARK: HTTP

    /// `name` is the call's fixed label for the logs. A `nil` body (GET,
    /// DELETE) sends no body and no `Content-Type`.
    private func call(_ method: String, _ path: String, body: [String: Any]?, projectId: String, name: String) async throws -> Data {
        guard let url = URL(string: path, relativeTo: Self.baseURL)?.absoluteURL else { throw GooglePubSubError.invalidResponse }
        let token: String
        do {
            token = try await accessToken()
        } catch let error as URLError {
            throw GooglePubSubError.from(error)
        } catch let error as GooglePubSubError {
            throw error
        } catch {
            Log.print.error("[PubSub] \(name, privacy: .public): no access token")
            throw GooglePubSubError.unauthenticated
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            let mapped = GooglePubSubError.from(error)
            Log.print.error("[PubSub] \(name, privacy: .public) failed: \(mapped.category, privacy: .public)")
            throw mapped
        }
        guard (200..<300).contains(response.statusCode) else {
            let mapped = GooglePubSubError.from(statusCode: response.statusCode, body: data, projectId: projectId)
            // 409 is handled by the callers (reuse); not an error to log.
            if response.statusCode != 409 {
                Log.print.error("[PubSub] \(name, privacy: .public) failed: \(mapped.category, privacy: .public)")
            }
            throw mapped
        }
        return data
    }
}

// MARK: - Session

/// A Pub/Sub client bound to a Google Play account's key, and the key's
/// project.
struct GooglePubSubSession: Sendable {
    let projectId: String
    let client: any GooglePubSubClienting
}

@MainActor
protocol GooglePubSubSessionMaking {
    /// The account's session; throws `GooglePubSubError.serviceAccountRequired`
    /// (Google sign-in), `.missingProjectId` or `.missingCredentials`.
    func makeSession(for account: AccountModel, keychain: KeyStorable) throws -> GooglePubSubSession
}

/// Reads the account's service account key from the Keychain
/// (`credentials.<accountId>`) and mints `GooglePubSubClient.scope` tokens
/// with it (`GoogleServiceAccountTokenSource`: the app's JWT bearer
/// exchange; the Rust core's Google Play token carries the Android
/// Publisher scope only).
struct LiveGooglePubSubSessionFactory: GooglePubSubSessionMaking {

    func makeSession(for account: AccountModel, keychain: KeyStorable) throws -> GooglePubSubSession {
        guard let credentials: GooglePlayCredentials = keychain.object(forKey: "credentials.\(account.id)") else {
            throw GooglePubSubError.missingCredentials
        }
        let json = credentials.serviceAccountJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !json.isEmpty else {
            throw credentials.googleLoginId != nil ? GooglePubSubError.serviceAccountRequired : GooglePubSubError.missingCredentials
        }
        guard let serviceAccount = try? GooglePlayServiceAccount(json: json) else { throw GooglePubSubError.missingCredentials }
        guard let projectId = serviceAccount.projectId else { throw GooglePubSubError.missingProjectId }
        let source: GoogleServiceAccountTokenSource
        do {
            source = try GoogleServiceAccountTokenSource(serviceAccountJSON: Data(json.utf8), scopes: [GooglePubSubClient.scope])
        } catch {
            throw GooglePubSubError.missingCredentials
        }
        return GooglePubSubSession(projectId: projectId,
                                   client: GooglePubSubClient(accessToken: { try await source.accessToken() }))
    }
}
