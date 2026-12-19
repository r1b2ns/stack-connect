import Foundation

// MARK: - Transport

/// Sends one HTTP request to the relay. Production uses
/// `URLSessionPushRelayTransport` (a `URLSessionConfiguration.default`
/// session, so the network audit records the calls, the `Authorization`
/// header and the token / secret fields masked); tests answer from stubs.
protocol PushRelayTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionPushRelayTransport: PushRelayTransport {

    /// Lazy, so it's built after the network audit installed itself on the
    /// default configuration.
    static let session = URLSession(configuration: .default)

    var session: URLSession = URLSessionPushRelayTransport.session

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PushRelayError.invalidResponse }
        return (data, http)
    }
}

// MARK: - Re-registration

extension Notification.Name {
    /// Posted (main thread) after `PushRelayClient` registered the device
    /// again because the relay no longer knew it (401 on an authenticated
    /// call). The relay hooks of the old owner are gone with it: the
    /// subscriptions on the device must create theirs again
    /// (`CIPushSubscriptionService.recreateHooksAfterReRegistration()`).
    static let pushRelayDeviceReRegistered = Notification.Name("pushRelay.deviceReRegistered")
    /// Posted (main thread) after every `POST /v1/devices` that gave the
    /// device a new identity: the first registration and every
    /// re-registration. The subscription is reported to the relay right
    /// after (`PushEntitlementSync`, plan `push-billing.md` A2), with no
    /// user action, so the new owner gets it back.
    static let pushRelayDeviceRegistered = Notification.Name("pushRelay.deviceRegistered")
}

// MARK: - Client

/// The relay's device API (plan `push-subscription.md`, Phase 2 T1). The
/// device registers (`ensureRegistered`) as soon as notifications are allowed
/// (`PushAlertTokenController`), or the first time a repository is turned
/// on; every other call is authenticated with the Keychain's device secret. Where App Attest is supported, the device
/// registers with an attestation and every write call carries an assertion
/// (`PushRelayClient`).
@MainActor
protocol PushRelayClienting: AnyObject {
    /// The build has a relay address (`PushRelayConfiguration`); without one
    /// every call throws `.notConfigured` and Settings › Push says so.
    var isConfigured: Bool { get }
    /// The device has an identity (it registered before).
    var isRegistered: Bool { get }
    /// The owner id, for the DEBUG allowlist hint; `nil` before registering.
    var ownerId: String? { get }
    /// Hex of the push-to-start token the relay last accepted.
    var lastPushToStartToken: String? { get }
    /// Hex of the APNs device token (alert pushes) the relay last accepted.
    var lastAlertToken: String? { get }
    /// Hex of the app review Live Activity's push-to-start token the relay
    /// last accepted.
    var lastReviewPushToStartToken: String? { get }
    /// The stored identity, else `POST /v1/devices` with the tokens known
    /// now (stored then).
    @discardableResult
    func ensureRegistered(pushToStartToken: String?, alertToken: String?) async throws -> PushRelayIdentity
    /// `GET /v1/devices/me`.
    func deviceStatus() async throws -> PushRelayDeviceStatus
    /// Once per launch, before forwarding: reads `GET /v1/devices/me` and
    /// forgets every cached token (`lastPushToStartToken`, `lastAlertToken`,
    /// `lastReviewPushToStartToken`) the relay no longer holds, so the next
    /// one is sent again instead of being skipped as unchanged. Concurrent
    /// callers share the one read. Never throws: a failed read keeps the
    /// cache as it is (and is tried again by the next call).
    func reconcileSentTokens() async
    /// `PUT /v1/devices/me` with the push-to-start token (hex).
    func updatePushToStartToken(_ token: String) async throws
    /// `PUT /v1/devices/me` with no push-to-start token: the relay can no
    /// longer start an activity on this device (flag turned OFF).
    func clearPushToStartToken() async throws
    /// `PUT /v1/devices/me` with `alertToken`: the hex APNs device token, or
    /// `nil` (sent as `null`) so the relay stops sending alert pushes here.
    func updateAlertToken(_ token: String?) async throws
    /// `PUT /v1/devices/me` with `reviewPushToStartToken` (hex): the relay
    /// can start the app review Live Activity (`AppReviewActivityAttributes`).
    func updateReviewPushToStartToken(_ token: String) async throws
    /// `PUT /v1/devices/me` with `reviewPushToStartToken: null`.
    func clearReviewPushToStartToken() async throws
    /// `DELETE /v1/devices/me`, then the identity is forgotten.
    func deleteDevice() async throws
    /// `POST /v1/activity-tokens`: the update token (hex) of the activity of
    /// `runKey` (`CIRunActivityAttributes.runKey`).
    func registerActivityToken(runKey: String, token: String) async throws
    /// `POST /v1/activity-tokens` `{kind: "review", activityKey, token}`: the
    /// update token (hex) of an app review activity
    /// (`AppReviewActivityAttributes.activityKey`).
    func registerReviewActivityToken(activityKey: String, token: String) async throws
    /// `POST /v1/run-jobs`: the full job list of a GitHub run followed by a
    /// CI Live Activity on this device (`CIRunJobsReporter`). 404 (the relay
    /// doesn't follow the run) throws `.notFound`.
    @discardableResult
    func reportRunJobs(_ report: PushRelayRunJobs) async throws -> PushRelayRunJobsResult
    /// `POST /v1/hooks`.
    func createHook(_ request: PushRelayHookRequest) async throws -> PushRelayHook
    /// `GET /v1/hooks`.
    func hooks() async throws -> [PushRelayHookSummary]
    /// `DELETE /v1/hooks/{id}`.
    func deleteHook(id: String) async throws
    /// `DELETE /v1/hooks`: every hook of the owner (CI, App Store Connect,
    /// revenue and Google Play), its alert preferences and run history, in
    /// one call. The device registration and the owner stay (factory reset,
    /// Settings › "Delete All Accounts").
    func deleteAllHooks() async throws
    /// `POST /v1/azure-project-hooks` `{externalProjectId}`: the Azure DevOps
    /// project's pipeline hook, created or found (idempotent per owner and
    /// project: same URL and secret on a repeat).
    func createAzureProjectHook(externalProjectId: String) async throws -> PushRelayAzureProjectHook
    /// `GET /v1/azure-project-hooks`.
    func azureProjectHooks() async throws -> [PushRelayAzureProjectHookSummary]
    /// `DELETE /v1/azure-project-hooks/{id}`.
    func deleteAzureProjectHook(id: String) async throws
    /// `POST /v1/asc-hooks`: a new App Store Connect hook (URL and secret
    /// for the app's webhook).
    func createAppStoreHook() async throws -> PushRelayAppStoreHook
    /// `GET /v1/asc-hooks`.
    func appStoreHooks() async throws -> [PushRelayAppStoreHookSummary]
    /// `DELETE /v1/asc-hooks/{id}`.
    func deleteAppStoreHook(id: String) async throws
    /// `POST /v1/revenue-hooks`: a new revenue hook (the URL for an app's
    /// App Store Server Notifications). 409 past 20 per owner.
    func createRevenueHook() async throws -> PushRelayRevenueHook
    /// `GET /v1/revenue-hooks`.
    func revenueHooks() async throws -> [PushRelayRevenueHook]
    /// `DELETE /v1/revenue-hooks/{id}` (both stores).
    func deleteRevenueHook(id: String) async throws
    /// `POST /v1/revenue-hooks` with `store: "googlePlay"`: the account's
    /// hook, created or found (an upsert per account). 409 past 20 revenue
    /// hooks per owner.
    func registerGooglePlayRevenueHook(_ request: PushRelayGooglePlayHookRequest) async throws -> PushRelayGooglePlayHook
    /// `PATCH /v1/revenue-hooks/{id}`: apps or categories.
    func updateGooglePlayRevenueHook(id: String, _ changes: PushRelayGooglePlayHookChanges) async throws -> PushRelayGooglePlayHook
    /// `GET /v1/revenue-hooks/{id}`: whether the Play Console test
    /// notification arrived.
    func googlePlayRevenueHook(id: String) async throws -> PushRelayGooglePlayHook
    /// `GET /v1/alert-prefs`: every category, defaults applied.
    func alertPreferences() async throws -> PushAlertPreferences
    /// `PUT /v1/alert-prefs` with the categories that change; the full map
    /// back.
    func updateAlertPreferences(_ changes: [PushAlertCategory: Bool]) async throws -> PushAlertPreferences
    /// `POST /v1/entitlements` with the JWS of this Apple ID's verified
    /// StackConnect Push transactions (at most
    /// `PushRelayEntitlementReport.maxTransactions`; an empty list is
    /// valid). The relay may move the device to the owner already holding
    /// that subscription: the stored identity then takes the new owner id
    /// (same device and secret) and `.pushRelayDeviceReRegistered` is posted,
    /// so the turned-on repositories and apps get their hooks under it.
    @discardableResult
    func reportEntitlements(_ transactions: [String]) async throws -> PushRelayEntitlementReport
}

extension PushRelayClienting {
    /// Registration without an alert token (the repository flow: the token
    /// comes once notifications are allowed).
    @discardableResult
    func ensureRegistered(pushToStartToken: String?) async throws -> PushRelayIdentity {
        try await ensureRegistered(pushToStartToken: pushToStartToken, alertToken: nil)
    }
}

@MainActor
final class PushRelayClient: PushRelayClienting {

    /// `nil`: the build has no relay (every call throws `.notConfigured`).
    private let baseURL: URL?
    private let transport: PushRelayTransport
    private let identityStore: PushRelayIdentityStoring
    private let environment: PushRelayEnvironment
    private let notificationCenter: NotificationCenter
    /// `reconcileSentTokens()`: the read in flight or done this launch
    /// (`true`: done; `false`: failed, so the next call reads again).
    private var reconciliation: Task<Bool, Never>?
    /// The re-registration after a 401, shared by every call that got one
    /// meanwhile (one `POST /v1/devices` for all of them).
    private var reRegistration: Task<PushRelayIdentity, Error>?
    /// App Attest: `isSupported == false` (Simulator) never attests and
    /// never signs.
    private let appAttest: AppAttestServicing
    /// The id of the key the relay accepted for this device.
    private let attestKeyStore: AppAttestKeyStoring
    /// The relay clock's counterpart for `X-Attest-Timestamp`.
    private let now: @Sendable () -> Date
    /// Waits before an App Attest retry (`DCError.serverUnavailable`).
    private let sleep: @Sendable (Duration) async -> Void
    /// One signed write call at a time, so the assertion counters reach the
    /// relay in the order they were signed.
    private let signedWrites = PushRelaySerialGate()

    /// The waits before retrying an App Attest call Apple's server didn't
    /// answer; then the call fails with `.attestationFailed` (retryable).
    static let attestRetryDelays: [Duration] = [.milliseconds(500), .milliseconds(1500)]

    init(
        baseURL: URL? = PushRelayConfiguration.baseURL,
        transport: PushRelayTransport = URLSessionPushRelayTransport(),
        identityStore: PushRelayIdentityStoring? = nil,
        environment: PushRelayEnvironment = .current,
        notificationCenter: NotificationCenter = .default,
        appAttest: AppAttestServicing = AppAttestService(),
        attestKeyStore: AppAttestKeyStoring? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.identityStore = identityStore ?? PushRelayIdentityStore()
        self.environment = environment
        self.notificationCenter = notificationCenter
        self.appAttest = appAttest
        self.attestKeyStore = attestKeyStore ?? AppAttestKeyStore()
        self.now = now
        self.sleep = sleep
    }

    var isConfigured: Bool { baseURL != nil }

    var isRegistered: Bool { identityStore.identity != nil }

    var ownerId: String? { identityStore.identity?.ownerId }

    var lastPushToStartToken: String? { identityStore.lastPushToStartToken }

    var lastAlertToken: String? { identityStore.lastAlertToken }

    var lastReviewPushToStartToken: String? { identityStore.lastReviewPushToStartToken }

    // MARK: - Devices

    @discardableResult
    func ensureRegistered(pushToStartToken: String?, alertToken: String?) async throws -> PushRelayIdentity {
        // A re-registration after a 401 is in flight: its identity, not a
        // second device.
        if let reRegistration { return try await reRegistration.value }
        if let identity = identityStore.identity { return identity }
        return try await register(pushToStartToken: pushToStartToken, alertToken: alertToken)
    }

    /// `POST /v1/devices` with the tokens known now, stored with the new
    /// identity. Where App Attest is supported, with the attestation of a new
    /// key (`attest_challenge`: once more with a new challenge and key).
    private func register(pushToStartToken: String?, alertToken: String?) async throws -> PushRelayIdentity {
        struct Body: Encodable {
            let environment: PushRelayEnvironment
            let pushToStartToken: String?
            let alertToken: String?
            let attestation: PushRelayAttestation?
        }
        struct Answer: Decodable {
            let ownerId: String
            let deviceId: String
            let deviceSecret: String
        }
        var attestation = try await registrationAttestation()
        let data: Data
        do {
            do {
                data = try await send("POST", "/v1/devices", body: Body(environment: environment, pushToStartToken: pushToStartToken,
                                                                       alertToken: alertToken, attestation: attestation),
                                      authenticated: false)
            } catch PushRelayAttestRejection.challenge where attestation != nil {
                Log.print.notice("[PushRelay] Attestation challenge refused at registration: attesting again")
                attestation = try await registrationAttestation()
                data = try await send("POST", "/v1/devices", body: Body(environment: environment, pushToStartToken: pushToStartToken,
                                                                       alertToken: alertToken, attestation: attestation),
                                      authenticated: false)
            }
        } catch {
            throw Self.relayError(error)
        }
        let answer = try decode(Answer.self, from: data)
        let identity = PushRelayIdentity(ownerId: answer.ownerId, deviceId: answer.deviceId,
                                         deviceSecret: answer.deviceSecret, environment: environment)
        identityStore.save(identity)
        // The new device holds this key, or none: never sign with an older one.
        attestKeyStore.saveKeyId(attestation?.keyId)
        if let pushToStartToken {
            identityStore.saveLastPushToStartToken(pushToStartToken)
        }
        if let alertToken {
            identityStore.saveLastAlertToken(alertToken)
        }
        Log.print.info("[PushRelay] Device registered (\(self.environment.rawValue, privacy: .public), attested: \(attestation != nil, privacy: .public))")
        notificationCenter.post(name: .pushRelayDeviceRegistered, object: self)
        return identity
    }

    /// `GET /v1/devices/me`. `needsAttestation` (a device registered before
    /// App Attest, or whose key the relay dropped): the device attests first
    /// (`POST /v1/devices/me/attest`); a failure is only logged, the next
    /// status read or write call tries again.
    func deviceStatus() async throws -> PushRelayDeviceStatus {
        let status = try decode(PushRelayDeviceStatus.self, from: try await send("GET", "/v1/devices/me"))
        if status.needsAttestation {
            await attestAfterStatus()
        }
        return status
    }

    func reconcileSentTokens() async {
        let task: Task<Bool, Never>
        if let reconciliation {
            task = reconciliation
        } else {
            task = Task { [weak self] in
                guard let self else { return false }
                return await self.readStatusAndForgetLostTokens()
            }
            reconciliation = task
        }
        // A failed read: the next call reads again.
        if await !task.value, reconciliation == task {
            reconciliation = nil
        }
    }

    /// `true` once the relay's status was read (whatever it said).
    private func readStatusAndForgetLostTokens() async -> Bool {
        let sent = PushRelaySentTokens(lastPushToStartToken: identityStore.lastPushToStartToken,
                                       lastAlertToken: identityStore.lastAlertToken,
                                       lastReviewPushToStartToken: identityStore.lastReviewPushToStartToken)
        let status: PushRelayDeviceStatus
        do {
            status = try await deviceStatus()
        } catch {
            Log.print.error("[PushRelay] Sent tokens not checked: \(PushRelayError.from(error).category, privacy: .public)")
            return false
        }
        let missing = status.missing(sent)
        guard !missing.isEmpty else { return true }
        if missing.contains(.pushToStart) { identityStore.saveLastPushToStartToken(nil) }
        if missing.contains(.alert) { identityStore.saveLastAlertToken(nil) }
        if missing.contains(.reviewPushToStart) { identityStore.saveLastReviewPushToStartToken(nil) }
        Log.print.info("[PushRelay] Relay lost tokens, sending them again: \(missing.logDescription, privacy: .public)")
        return true
    }

    func updatePushToStartToken(_ token: String) async throws {
        struct Body: Encodable {
            let environment: PushRelayEnvironment
            let pushToStartToken: String
        }
        _ = try await send("PUT", "/v1/devices/me", body: Body(environment: environment, pushToStartToken: token))
        identityStore.saveLastPushToStartToken(token)
        Log.print.info("[PushRelay] Push-to-start token sent: \(token.logPrefix, privacy: .public)")
    }

    func clearPushToStartToken() async throws {
        /// `null` clears it on the relay (`undefined` would keep it).
        struct Body: Encodable {
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeNil(forKey: .pushToStartToken)
            }
            enum CodingKeys: String, CodingKey { case pushToStartToken }
        }
        _ = try await send("PUT", "/v1/devices/me", body: Body())
        identityStore.saveLastPushToStartToken(nil)
        Log.print.info("[PushRelay] Push-to-start token cleared")
    }

    func updateAlertToken(_ token: String?) async throws {
        /// `null` clears it on the relay (`undefined` would keep it).
        struct Body: Encodable {
            let environment: PushRelayEnvironment
            let alertToken: String?

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(environment, forKey: .environment)
                if let alertToken {
                    try container.encode(alertToken, forKey: .alertToken)
                } else {
                    try container.encodeNil(forKey: .alertToken)
                }
            }
            enum CodingKeys: String, CodingKey { case environment, alertToken }
        }
        _ = try await send("PUT", "/v1/devices/me", body: Body(environment: environment, alertToken: token))
        identityStore.saveLastAlertToken(token)
        if let token {
            Log.print.info("[PushRelay] Alert token sent: \(token.logPrefix, privacy: .public)")
        } else {
            Log.print.info("[PushRelay] Alert token cleared")
        }
    }

    func updateReviewPushToStartToken(_ token: String) async throws {
        struct Body: Encodable {
            let environment: PushRelayEnvironment
            let reviewPushToStartToken: String
        }
        _ = try await send("PUT", "/v1/devices/me", body: Body(environment: environment, reviewPushToStartToken: token))
        identityStore.saveLastReviewPushToStartToken(token)
        Log.print.info("[PushRelay] Review push-to-start token sent: \(token.logPrefix, privacy: .public)")
    }

    func clearReviewPushToStartToken() async throws {
        /// `null` clears it on the relay (`undefined` would keep it).
        struct Body: Encodable {
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeNil(forKey: .reviewPushToStartToken)
            }
            enum CodingKeys: String, CodingKey { case reviewPushToStartToken }
        }
        _ = try await send("PUT", "/v1/devices/me", body: Body())
        identityStore.saveLastReviewPushToStartToken(nil)
        Log.print.info("[PushRelay] Review push-to-start token cleared")
    }

    func deleteDevice() async throws {
        do {
            // A 401 here means the device is already gone: no re-registration.
            _ = try await send("DELETE", "/v1/devices/me", recoversUnauthorized: false)
        } catch PushRelayError.unauthorized {
            // Already gone on the relay.
        }
        identityStore.clear()
        attestKeyStore.saveKeyId(nil)
        reconciliation = nil
        Log.print.info("[PushRelay] Device deleted")
    }

    // MARK: - Activities

    func registerActivityToken(runKey: String, token: String) async throws {
        struct Body: Encodable {
            let runKey: String
            let token: String
        }
        _ = try await send("POST", "/v1/activity-tokens", body: Body(runKey: runKey, token: token))
        Log.print.info("[PushRelay] Activity token sent: \(token.logPrefix, privacy: .public)")
    }

    func registerReviewActivityToken(activityKey: String, token: String) async throws {
        struct Body: Encodable {
            let kind = "review"
            let activityKey: String
            let token: String
        }
        _ = try await send("POST", "/v1/activity-tokens", body: Body(activityKey: activityKey, token: token))
        Log.print.info("[PushRelay] Review activity token sent: \(token.logPrefix, privacy: .public)")
    }

    // MARK: - Run jobs

    @discardableResult
    func reportRunJobs(_ report: PushRelayRunJobs) async throws -> PushRelayRunJobsResult {
        let data = try await send("POST", "/v1/run-jobs", body: report)
        let result = (try? JSONDecoder().decode(PushRelayRunJobsResult.self, from: data)) ?? PushRelayRunJobsResult()
        Log.print.info("[PushRelay] Run jobs sent: \(report.jobs.count, privacy: .public) jobs, merged \(result.merged ?? 0, privacy: .public), updated \(result.updated ?? 0, privacy: .public)")
        return result
    }

    // MARK: - App Store Connect hooks

    func createAppStoreHook() async throws -> PushRelayAppStoreHook {
        let hook = try decode(PushRelayAppStoreHook.self, from: try await send("POST", "/v1/asc-hooks", body: PushRelayEmptyBody()))
        Log.print.info("[PushRelay] App Store Connect hook created")
        return hook
    }

    func appStoreHooks() async throws -> [PushRelayAppStoreHookSummary] {
        try decode([PushRelayAppStoreHookSummary].self, from: try await send("GET", "/v1/asc-hooks"))
    }

    func deleteAppStoreHook(id: String) async throws {
        _ = try await send("DELETE", "/v1/asc-hooks/\(id)")
        Log.print.info("[PushRelay] App Store Connect hook deleted")
    }

    // MARK: - Revenue hooks

    func createRevenueHook() async throws -> PushRelayRevenueHook {
        let hook = try decode(PushRelayRevenueHook.self, from: try await send("POST", "/v1/revenue-hooks", body: PushRelayEmptyBody()))
        Log.print.info("[PushRelay] Revenue hook created")
        return hook
    }

    func revenueHooks() async throws -> [PushRelayRevenueHook] {
        try decode([PushRelayRevenueHook].self, from: try await send("GET", "/v1/revenue-hooks"))
    }

    func deleteRevenueHook(id: String) async throws {
        _ = try await send("DELETE", "/v1/revenue-hooks/\(id)")
        Log.print.info("[PushRelay] Revenue hook deleted")
    }

    // MARK: - Google Play revenue hooks

    func registerGooglePlayRevenueHook(_ request: PushRelayGooglePlayHookRequest) async throws -> PushRelayGooglePlayHook {
        let (data, response) = try await exchange("POST", "/v1/revenue-hooks", body: request)
        var hook = try decode(PushRelayGooglePlayHook.self, from: data)
        hook.isNew = response.statusCode == 201
        Log.print.info("[PushRelay] Google Play revenue hook \(hook.isNew ? "created" : "found", privacy: .public)")
        return hook
    }

    func updateGooglePlayRevenueHook(id: String, _ changes: PushRelayGooglePlayHookChanges) async throws -> PushRelayGooglePlayHook {
        let hook = try decode(PushRelayGooglePlayHook.self, from: try await send("PATCH", "/v1/revenue-hooks/\(id)", body: changes))
        Log.print.info("[PushRelay] Google Play revenue hook updated")
        return hook
    }

    func googlePlayRevenueHook(id: String) async throws -> PushRelayGooglePlayHook {
        try decode(PushRelayGooglePlayHook.self, from: try await send("GET", "/v1/revenue-hooks/\(id)"))
    }

    // MARK: - Hooks

    func createHook(_ request: PushRelayHookRequest) async throws -> PushRelayHook {
        let (data, response) = try await exchange("POST", "/v1/hooks", body: request)
        var hook = try decode(PushRelayHook.self, from: data)
        hook.isNew = response.statusCode == 201
        Log.print.info("[PushRelay] Hook \(hook.isNew ? "created" : "found", privacy: .public) for \(request.host, privacy: .public)")
        return hook
    }

    func hooks() async throws -> [PushRelayHookSummary] {
        try decode([PushRelayHookSummary].self, from: try await send("GET", "/v1/hooks"))
    }

    func deleteHook(id: String) async throws {
        _ = try await send("DELETE", "/v1/hooks/\(id)")
        Log.print.info("[PushRelay] Hook deleted")
    }

    /// `{ ok: true, deleted: { hooks, ascHooks, revenueHooks } }`.
    private struct DeleteAllHooksWire: Decodable {
        struct Deleted: Decodable {
            let hooks: Int?
            let ascHooks: Int?
            let revenueHooks: Int?
        }
        let deleted: Deleted?
    }

    func deleteAllHooks() async throws {
        let data = try await send("DELETE", "/v1/hooks")
        // Only counts are logged.
        let deleted = (try? JSONDecoder().decode(DeleteAllHooksWire.self, from: data))?.deleted
        Log.print.info("[PushRelay] Every hook deleted (CI: \(deleted?.hooks ?? 0), App Store Connect: \(deleted?.ascHooks ?? 0), revenue: \(deleted?.revenueHooks ?? 0))")
    }

    // MARK: - Azure DevOps project hooks

    func createAzureProjectHook(externalProjectId: String) async throws -> PushRelayAzureProjectHook {
        struct Body: Encodable {
            let externalProjectId: String
        }
        let (data, response) = try await exchange("POST", "/v1/azure-project-hooks", body: Body(externalProjectId: externalProjectId))
        var hook = try decode(PushRelayAzureProjectHook.self, from: data)
        hook.isNew = response.statusCode == 201
        Log.print.info("[PushRelay] Azure DevOps project hook \(hook.isNew ? "created" : "found", privacy: .public)")
        return hook
    }

    func azureProjectHooks() async throws -> [PushRelayAzureProjectHookSummary] {
        try decode([PushRelayAzureProjectHookSummary].self, from: try await send("GET", "/v1/azure-project-hooks"))
    }

    func deleteAzureProjectHook(id: String) async throws {
        _ = try await send("DELETE", "/v1/azure-project-hooks/\(id)")
        Log.print.info("[PushRelay] Azure DevOps project hook deleted")
    }

    // MARK: - Alert preferences

    /// `{ "categories": { "<category>": true|false } }`.
    private struct AlertPreferencesWire: Codable {
        let categories: [String: Bool]
    }

    func alertPreferences() async throws -> PushAlertPreferences {
        PushAlertPreferences(wire: try decode(AlertPreferencesWire.self, from: try await send("GET", "/v1/alert-prefs")).categories)
    }

    func updateAlertPreferences(_ changes: [PushAlertCategory: Bool]) async throws -> PushAlertPreferences {
        let body = AlertPreferencesWire(categories: Dictionary(uniqueKeysWithValues: changes.map { ($0.key.rawValue, $0.value) }))
        let answer = try decode(AlertPreferencesWire.self, from: try await send("PUT", "/v1/alert-prefs", body: body))
        Log.print.info("[PushRelay] Alert preferences updated (\(changes.count) categories)")
        return PushAlertPreferences(wire: answer.categories)
    }

    // MARK: - Entitlements

    @discardableResult
    func reportEntitlements(_ transactions: [String]) async throws -> PushRelayEntitlementReport {
        struct Body: Encodable {
            let transactions: [String]
        }
        let sent = Array(transactions.prefix(PushRelayEntitlementReport.maxTransactions))
        let data = try await send("POST", "/v1/entitlements", body: Body(transactions: sent))
        var report = try decode(PushRelayEntitlementReport.self, from: data)
        // Never the transactions, the owner ids or the secret: counts and
        // states only.
        Log.print.info("[PushRelay] Entitlements reported: \(sent.count, privacy: .public) transaction(s), canPush \(report.canPush, privacy: .public), status \(report.entitlement?.status ?? "none", privacy: .public)")
        if let identity = identityStore.identity, identity.ownerId != report.ownerId {
            identityStore.save(PushRelayIdentity(ownerId: report.ownerId, deviceId: identity.deviceId,
                                                 deviceSecret: identity.deviceSecret, environment: identity.environment))
            report.ownerChanged = true
            Log.print.notice("[PushRelay] Device moved to the owner of its subscription: recreating the hooks")
            notificationCenter.post(name: .pushRelayDeviceReRegistered, object: self)
        }
        return report
    }

    // MARK: - HTTP

    private func send(_ method: String, _ path: String, authenticated: Bool = true,
                      recoversUnauthorized: Bool = true) async throws -> Data {
        try await exchange(method, path, body: Optional<PushRelayEmptyBody>.none, authenticated: authenticated,
                           recoversUnauthorized: recoversUnauthorized).0
    }

    private func send(_ method: String, _ path: String, body: some Encodable, authenticated: Bool = true) async throws -> Data {
        try await exchange(method, path, body: body, authenticated: authenticated).0
    }

    /// `method path`; authenticated with the stored device secret. A 401
    /// (the relay no longer knows the device: admin cleanup, pruning) is
    /// never a dead end: the device registers again (`recoverFromUnauthorized`)
    /// and the call is retried once with the new secret. A second 401 is
    /// thrown. `recoversUnauthorized: false` (`deleteDevice`) throws the
    /// first one.
    ///
    /// Write calls (`PushRelayAssertion.isSigned`) on a device that supports
    /// App Attest go one at a time (`signedWrites`) and carry an assertion
    /// (`attestedPerform`). Unauthenticated calls (registration) are
    /// returned as `perform` answers them, App Attest refusals included, for
    /// `register` to act on.
    private func exchange(_ method: String, _ path: String, body: (some Encodable)?,
                          authenticated: Bool = true, recoversUnauthorized: Bool = true) async throws -> (Data, HTTPURLResponse) {
        guard baseURL != nil else { throw PushRelayError.notConfigured }
        guard authenticated else {
            return try await perform(method, path, body: body, secret: nil, signed: false)
        }
        guard identityStore.identity != nil else { throw PushRelayError.notRegistered }
        let signed = appAttest.isSupported && PushRelayAssertion.isSigned(method: method, path: path)
        do {
            guard signed else {
                return try await authenticatedExchange(method, path, body: body, signed: false, recoversUnauthorized: recoversUnauthorized)
            }
            return try await signedWrites.run {
                try await authenticatedExchange(method, path, body: body, signed: true, recoversUnauthorized: recoversUnauthorized)
            }
        } catch {
            throw Self.relayError(error)
        }
    }

    private func authenticatedExchange(_ method: String, _ path: String, body: (some Encodable)?, signed: Bool,
                                       recoversUnauthorized: Bool) async throws -> (Data, HTTPURLResponse) {
        guard let identity = identityStore.identity else { throw PushRelayError.notRegistered }
        do {
            return try await attestedPerform(method, path, body: body, secret: identity.deviceSecret, signed: signed)
        } catch PushRelayError.unauthorized where recoversUnauthorized {
            let renewed = try await recoverFromUnauthorized(rejectedSecret: identity.deviceSecret)
            Log.print.info("[PushRelay] \(method, privacy: .public) \(Self.logPath(path), privacy: .public) retried after re-registration")
            return try await attestedPerform(method, path, body: body, secret: renewed.deviceSecret, signed: signed)
        }
    }

    /// `perform`, and for a signed call the App Attest recovery: an
    /// `attest_required` is retried once with a fresh assertion; a second
    /// one, an assertion `invalidKey` (the key is gone after a reinstall; iOS
    /// may report it as `DCError.invalidInput`, mapped to `.invalidKey` by
    /// `AppAttestError`) or a missing key make the device attest a new key
    /// (`POST /v1/devices/me/attest`), then the call is retried once more.
    /// The retry after the new key is not recovered again: no loop.
    private func attestedPerform(_ method: String, _ path: String, body: (some Encodable)?, secret: String,
                                 signed: Bool) async throws -> (Data, HTTPURLResponse) {
        guard signed else {
            return try await perform(method, path, body: body, secret: secret, signed: false)
        }
        let hadKey = attestKeyStore.keyId != nil
        do {
            return try await perform(method, path, body: body, secret: secret, signed: true)
        } catch PushRelayAttestRejection.required where hadKey {
            Log.print.notice("[PushRelay] \(method, privacy: .public) \(Self.logPath(path), privacy: .public) assertion refused: signing again")
            do {
                return try await perform(method, path, body: body, secret: secret, signed: true)
            } catch PushRelayAttestRejection.required {
                // Attest a new key below.
            } catch AppAttestError.invalidKey {
                // Attest a new key below.
            }
        } catch PushRelayAttestRejection.required {
            // No key yet: attest one below.
        } catch AppAttestError.invalidKey {
            // Attest a new key below.
        }
        Log.print.notice("[PushRelay] \(method, privacy: .public) \(Self.logPath(path), privacy: .public) needs a new App Attest key")
        try await attestDevice(secret: secret)
        return try await perform(method, path, body: body, secret: secret, signed: true)
    }

    /// Callers only ever see `PushRelayError`: App Attest failures that
    /// survived the recovery become `.attestationFailed` (retryable, so the
    /// user can try again).
    private static func relayError(_ error: Error) -> Error {
        switch error {
        case let rejection as PushRelayAttestRejection:
            Log.print.error("[PushRelay] App Attest refused: \(rejection.category, privacy: .public)")
            return PushRelayError.attestationFailed
        case let attestError as AppAttestError:
            Log.print.error("[PushRelay] App Attest failed: \(attestError.category, privacy: .public)")
            return PushRelayError.attestationFailed
        default:
            return error
        }
    }

    // MARK: - App Attest

    /// The attestation a registration carries: `nil` where App Attest isn't
    /// supported (Simulator) and, for a sandbox device (which may register
    /// without one), when it can't be made.
    private func registrationAttestation() async throws -> PushRelayAttestation? {
        guard appAttest.isSupported else { return nil }
        do {
            return try await makeAttestation()
        } catch {
            guard environment == .sandbox else { throw Self.relayError(error) }
            Log.print.notice("[PushRelay] Registering without an attestation (sandbox): \(Self.attestCategory(error), privacy: .public)")
            return nil
        }
    }

    /// A new key attested over a new relay challenge
    /// (`clientDataHash = SHA256(challenge)`). Throws `AppAttestError` or the
    /// challenge call's `PushRelayError`.
    private func makeAttestation() async throws -> PushRelayAttestation {
        let challenge = try decode(PushRelayAttestChallenge.self,
                                   from: try await send("POST", "/v1/attest/challenge", authenticated: false)).challenge
        let clientDataHash = Data(challenge.utf8).sha256Digest
        var keyId = try await withAttestRetry { try await self.appAttest.generateKey() }
        let object: Data
        do {
            object = try await withAttestRetry { try await self.appAttest.attestKey(keyId, clientDataHash: clientDataHash) }
        } catch AppAttestError.invalidKey {
            keyId = try await withAttestRetry { try await self.appAttest.generateKey() }
            object = try await withAttestRetry { try await self.appAttest.attestKey(keyId, clientDataHash: clientDataHash) }
        }
        return PushRelayAttestation(keyId: keyId, attestation: object.base64EncodedString(), challenge: challenge)
    }

    /// `POST /v1/devices/me/attest` with a new key (`attest_challenge`: once
    /// more with a new challenge and key), stored once the relay took it.
    /// Unsigned. Throws `AppAttestError`, `PushRelayAttestRejection` or
    /// `PushRelayError`.
    private func attestDevice(secret: String) async throws {
        var attestation = try await makeAttestation()
        do {
            _ = try await perform("POST", "/v1/devices/me/attest", body: attestation, secret: secret, signed: false)
        } catch PushRelayAttestRejection.challenge {
            Log.print.notice("[PushRelay] Attestation challenge refused: attesting again")
            attestation = try await makeAttestation()
            _ = try await perform("POST", "/v1/devices/me/attest", body: attestation, secret: secret, signed: false)
        }
        attestKeyStore.saveKeyId(attestation.keyId)
        Log.print.info("[PushRelay] Device attested")
    }

    /// The device attests after `GET /v1/devices/me` said it must, between
    /// signed writes. Skipped when a write attested meanwhile.
    private func attestAfterStatus() async {
        guard appAttest.isSupported else { return }
        let keyBefore = attestKeyStore.keyId
        await signedWrites.run {
            guard attestKeyStore.keyId == keyBefore, let identity = identityStore.identity else { return }
            do {
                try await attestDevice(secret: identity.deviceSecret)
            } catch {
                Log.print.error("[PushRelay] Device not attested: \(Self.attestCategory(error), privacy: .public)")
            }
        }
    }

    /// `operation`, retried after `attestRetryDelays` while Apple's server is
    /// unavailable. Throws `AppAttestError`.
    private func withAttestRetry<T>(_ operation: () async throws -> T) async throws -> T {
        var delays = Self.attestRetryDelays[...]
        while true {
            do {
                return try await operation()
            } catch {
                let attestError = AppAttestError(error)
                guard attestError == .serverUnavailable, let delay = delays.popFirst() else { throw attestError }
                Log.print.notice("[PushRelay] App Attest server unavailable: retrying")
                await sleep(delay)
            }
        }
    }

    /// `X-Attest-Timestamp` and `X-Attest-Assertion` for `request` (its exact
    /// body), when the device has a key; else the request goes as is (the
    /// relay asks for an attestation if it needs one).
    private func sign(_ request: inout URLRequest, method: String) async throws {
        guard let keyId = attestKeyStore.keyId, let url = request.url else { return }
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? url.path
        let timestamp = String(Int(now().timeIntervalSince1970))
        let clientData = PushRelayAssertion.clientData(method: method, path: path, body: request.httpBody, timestamp: timestamp)
        let assertion = try await withAttestRetry {
            try await self.appAttest.generateAssertion(keyId, clientDataHash: clientData.sha256Digest)
        }
        request.setValue(timestamp, forHTTPHeaderField: PushRelayAssertion.timestampHeader)
        request.setValue(assertion.base64EncodedString(), forHTTPHeaderField: PushRelayAssertion.assertionHeader)
    }

    /// For logs: a fixed category, never a key or an assertion.
    private static func attestCategory(_ error: Error) -> String {
        switch error {
        case let rejection as PushRelayAttestRejection: return rejection.category
        case let attestError as AppAttestError: return attestError.category
        default: return PushRelayError.from(error).category
        }
    }

    /// The identity to retry with after `rejectedSecret` got a 401: the one
    /// a re-registration in flight (or already done by another call)
    /// produces, else a new one. Throws `.unauthorized` when the device was
    /// deleted meanwhile (push turned off: never registered again behind
    /// the user's back), and the registration's error when it failed (the
    /// old identity is then kept, so the next call tries again).
    private func recoverFromUnauthorized(rejectedSecret: String) async throws -> PushRelayIdentity {
        if let reRegistration {
            return try await reRegistration.value
        }
        guard let current = identityStore.identity else { throw PushRelayError.unauthorized }
        // Another call already registered again: its secret is the new one.
        guard current.deviceSecret == rejectedSecret else { return current }
        let task = Task { [weak self] () throws -> PushRelayIdentity in
            guard let self else { throw PushRelayError.notRegistered }
            return try await self.registerAgain(replacing: current)
        }
        reRegistration = task
        defer {
            if reRegistration == task { reRegistration = nil }
        }
        return try await task.value
    }

    /// Forgets `old` and the token caches, then `POST /v1/devices` with the
    /// last tokens the relay accepted (the only ones this client knows; the
    /// review push-to-start token is not part of a registration, so it is
    /// forgotten and sent again by its observer). Posts
    /// `.pushRelayDeviceReRegistered` so the hooks are created again.
    private func registerAgain(replacing old: PushRelayIdentity) async throws -> PushRelayIdentity {
        let pushToStartToken = identityStore.lastPushToStartToken
        let alertToken = identityStore.lastAlertToken
        let reviewPushToStartToken = identityStore.lastReviewPushToStartToken
        Log.print.notice("[PushRelay] Device unknown to the relay (401): registering again")
        identityStore.clear()
        reconciliation = nil
        do {
            let identity = try await register(pushToStartToken: pushToStartToken, alertToken: alertToken)
            notificationCenter.post(name: .pushRelayDeviceReRegistered, object: self)
            return identity
        } catch {
            // Nothing lost: the next call gets the 401 and tries again.
            identityStore.save(old)
            identityStore.saveLastPushToStartToken(pushToStartToken)
            identityStore.saveLastAlertToken(alertToken)
            identityStore.saveLastReviewPushToStartToken(reviewPushToStartToken)
            Log.print.error("[PushRelay] Re-registration failed: \(PushRelayError.from(error).category, privacy: .public)")
            throw error
        }
    }

    /// `method path` with `body` as JSON, with `secret` as the bearer when
    /// given and, when `signed`, the App Attest assertion headers. Never logs
    /// the URL's ids, the body, the secret or the assertion: only the method,
    /// the path's first segments and the status. A 401 of the App Attest gate
    /// throws `PushRelayAttestRejection`; any other 401 `.unauthorized`.
    private func perform(_ method: String, _ path: String, body: (some Encodable)?,
                         secret: String?, signed: Bool) async throws -> (Data, HTTPURLResponse) {
        guard let baseURL else { throw PushRelayError.notConfigured }
        guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else { throw PushRelayError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let secret {
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(body)
            } catch {
                throw PushRelayError.invalidResponse
            }
        }
        if signed {
            try await sign(&request, method: method)
        }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushRelay] \(method, privacy: .public) \(Self.logPath(path), privacy: .public) failed: \(relayError.category, privacy: .public)")
            throw relayError
        }
        if response.statusCode == 401, let rejection = PushRelayAttestRejection.from(body: data) {
            Log.print.error("[PushRelay] \(method, privacy: .public) \(Self.logPath(path), privacy: .public) failed: \(rejection.category, privacy: .public)")
            throw rejection
        }
        if let error = PushRelayError.error(forStatus: response.statusCode) {
            Log.print.error("[PushRelay] \(method, privacy: .public) \(Self.logPath(path), privacy: .public) failed: \(error.category, privacy: .public)")
            throw error
        }
        return (data, response)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw PushRelayError.invalidResponse
        }
    }

    /// `/v1/hooks/{id}` → `/v1/hooks`: no identifier in the logs.
    static func logPath(_ path: String) -> String {
        path.split(separator: "/").prefix(2).reduce("") { "\($0)/\($1)" }
    }
}

/// The body of a call without one.
struct PushRelayEmptyBody: Encodable {}
