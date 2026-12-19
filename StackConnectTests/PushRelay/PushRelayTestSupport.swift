import Foundation
import UserNotifications
@testable import StackConnect

// The stub transport of the code host tests answers the relay too.
extension StubCodeHostTransport: PushRelayTransport {}

// MARK: - Identity store

@MainActor
final class InMemoryPushRelayIdentityStore: PushRelayIdentityStoring {
    var identity: PushRelayIdentity?
    var lastPushToStartToken: String?
    var lastAlertToken: String?
    var lastReviewPushToStartToken: String?

    init(identity: PushRelayIdentity? = nil, lastPushToStartToken: String? = nil) {
        self.identity = identity
        self.lastPushToStartToken = lastPushToStartToken
    }

    func save(_ identity: PushRelayIdentity) {
        self.identity = identity
    }

    func saveLastPushToStartToken(_ token: String?) {
        lastPushToStartToken = token
    }

    func saveLastAlertToken(_ token: String?) {
        lastAlertToken = token
    }

    func saveLastReviewPushToStartToken(_ token: String?) {
        lastReviewPushToStartToken = token
    }

    func clear() {
        identity = nil
        lastPushToStartToken = nil
        lastAlertToken = nil
        lastReviewPushToStartToken = nil
    }
}

extension PushRelayIdentity {
    static let fixture = PushRelayIdentity(ownerId: "owner-1", deviceId: "device-1", deviceSecret: "secret-abc", environment: .sandbox)
}

// MARK: - Relay mock

/// `PushRelayClienting` with scripted answers and recorded calls.
@MainActor
final class MockPushRelayClient: PushRelayClienting {

    var identity: PushRelayIdentity?
    var lastPushToStartToken: String?
    var lastAlertToken: String?
    var lastReviewPushToStartToken: String?
    var alertTokenError: PushRelayError?
    var preferences = PushAlertPreferences(categories: Dictionary(uniqueKeysWithValues: PushAlertCategory.allCases.map { ($0, true) }))
    var preferencesError: PushRelayError?
    var updatePreferencesError: PushRelayError?
    var status = PushRelayDeviceStatus(ownerId: "owner-1", deviceId: "device-1", environment: .sandbox,
                                       canPush: true, hasPushToStartToken: false)
    var statusError: PushRelayError?
    var registerError: PushRelayError?
    var createHookError: PushRelayError?
    var deleteHookError: PushRelayError?
    var updateTokenError: PushRelayError?
    var activityTokenError: PushRelayError?
    var hookToReturn = PushRelayHook(hookId: "hook-1", url: "https://relay.test/ci/github/hook-1", secret: "whsec")
    var hookIsNew = true

    private(set) var registerCalls = 0
    /// Runs after a registration (the real client posts
    /// `.pushRelayDeviceRegistered` there).
    var onRegister: (() -> Void)?
    /// Runs inside a registration, before it ends (suspends it).
    var beforeRegister: (() async -> Void)?
    private(set) var pushToStartTokensSent: [String] = []
    private(set) var clearCalls = 0
    private(set) var activityTokensSent: [(runKey: String, token: String)] = []
    private(set) var createdHooks: [PushRelayHookRequest] = []
    private(set) var deletedHookIds: [String] = []
    /// Every `alertToken` sent (`nil` = cleared).
    private(set) var alertTokensSent: [String?] = []
    private(set) var registeredAlertTokens: [String?] = []
    private(set) var preferenceChanges: [[PushAlertCategory: Bool]] = []

    init(identity: PushRelayIdentity? = nil) {
        self.identity = identity
    }

    var isConfigured = true
    var isRegistered: Bool { identity != nil }
    var ownerId: String? { identity?.ownerId }

    func ensureRegistered(pushToStartToken: String?, alertToken: String?) async throws -> PushRelayIdentity {
        if let identity { return identity }
        registerCalls += 1
        registeredAlertTokens.append(alertToken)
        // A slow `POST /v1/devices` (concurrent callers would register twice).
        await beforeRegister?()
        if let registerError { throw registerError }
        identity = .fixture
        onRegister?()
        return .fixture
    }

    func deviceStatus() async throws -> PushRelayDeviceStatus {
        if let statusError { throw statusError }
        guard identity != nil else { throw PushRelayError.notRegistered }
        return status
    }

    /// The tokens the relay still holds, for `reconcileSentTokens()`;
    /// `nil`: every token the app sent (nothing to forget).
    var relayHeldTokens: PushRelaySentTokens?
    /// `reconcileSentTokens()` calls (each one a status read).
    private(set) var reconcileCalls = 0

    /// Like the real client: reads the status (`statusError` fails it and
    /// keeps the cache) and forgets the cached tokens the relay lacks.
    func reconcileSentTokens() async {
        reconcileCalls += 1
        guard let relayHeldTokens else { return }
        guard let base = try? await deviceStatus() else { return }
        let status = PushRelayDeviceStatus(ownerId: base.ownerId, deviceId: base.deviceId, environment: base.environment,
                                           canPush: base.canPush,
                                           hasPushToStartToken: relayHeldTokens.contains(.pushToStart),
                                           hasAlertToken: relayHeldTokens.contains(.alert),
                                           hasReviewPushToStartToken: relayHeldTokens.contains(.reviewPushToStart))
        let missing = status.missing(PushRelaySentTokens(lastPushToStartToken: lastPushToStartToken, lastAlertToken: lastAlertToken,
                                                         lastReviewPushToStartToken: lastReviewPushToStartToken))
        if missing.contains(.pushToStart) { lastPushToStartToken = nil }
        if missing.contains(.alert) { lastAlertToken = nil }
        if missing.contains(.reviewPushToStart) { lastReviewPushToStartToken = nil }
    }

    // MARK: Entitlements

    /// The answer of `reportEntitlements`; `nil`: the device's owner, with
    /// `status.canPush`.
    var entitlementReport: PushRelayEntitlementReport?
    var reportEntitlementsError: PushRelayError?
    /// Every list of transactions reported.
    private(set) var reportedTransactions: [[String]] = []

    func reportEntitlements(_ transactions: [String]) async throws -> PushRelayEntitlementReport {
        reportedTransactions.append(transactions)
        if let reportEntitlementsError { throw reportEntitlementsError }
        guard let identity else { throw PushRelayError.notRegistered }
        return entitlementReport ?? PushRelayEntitlementReport(ownerId: identity.ownerId, canPush: status.canPush)
    }

    func updatePushToStartToken(_ token: String) async throws {
        if let updateTokenError { throw updateTokenError }
        pushToStartTokensSent.append(token)
        lastPushToStartToken = token
    }

    func clearPushToStartToken() async throws {
        clearCalls += 1
        lastPushToStartToken = nil
    }

    func updateAlertToken(_ token: String?) async throws {
        if let alertTokenError { throw alertTokenError }
        alertTokensSent.append(token)
        lastAlertToken = token
    }

    func deleteDevice() async throws {
        identity = nil
    }

    var deleteAllHooksError: PushRelayError?
    private(set) var deleteAllHooksCalls = 0
    /// Runs when `deleteAllHooks` is called (ordering checks).
    var onDeleteAllHooks: (() -> Void)?

    func deleteAllHooks() async throws {
        deleteAllHooksCalls += 1
        onDeleteAllHooks?()
        if let deleteAllHooksError { throw deleteAllHooksError }
    }

    // MARK: App Store Connect (Phase 4)

    var reviewTokenError: PushRelayError?
    var createAppStoreHookError: PushRelayError?
    var deleteAppStoreHookError: PushRelayError?
    /// The relay's App Store Connect hooks (`GET /v1/asc-hooks`).
    var appStoreHookList: [PushRelayAppStoreHookSummary] = []
    private var nextAppStoreHook = 1
    private(set) var reviewPushToStartTokensSent: [String] = []
    private(set) var reviewClearCalls = 0
    private(set) var reviewActivityTokensSent: [(activityKey: String, token: String)] = []
    private(set) var createdAppStoreHookIds: [String] = []
    private(set) var deletedAppStoreHookIds: [String] = []

    func updateReviewPushToStartToken(_ token: String) async throws {
        if let reviewTokenError { throw reviewTokenError }
        reviewPushToStartTokensSent.append(token)
        lastReviewPushToStartToken = token
    }

    func clearReviewPushToStartToken() async throws {
        reviewClearCalls += 1
        lastReviewPushToStartToken = nil
    }

    func registerReviewActivityToken(activityKey: String, token: String) async throws {
        if let reviewTokenError { throw reviewTokenError }
        reviewActivityTokensSent.append((activityKey, token))
    }

    func createAppStoreHook() async throws -> PushRelayAppStoreHook {
        if let createAppStoreHookError { throw createAppStoreHookError }
        let id = "asc-\(nextAppStoreHook)"
        nextAppStoreHook += 1
        let hook = PushRelayAppStoreHook(hookId: id, url: "https://relay.test/asc/\(id)", secret: "secret-\(id)")
        createdAppStoreHookIds.append(id)
        appStoreHookList.append(PushRelayAppStoreHookSummary(hookId: id, url: hook.url))
        return hook
    }

    func appStoreHooks() async throws -> [PushRelayAppStoreHookSummary] { appStoreHookList }

    func deleteAppStoreHook(id: String) async throws {
        deletedAppStoreHookIds.append(id)
        if let deleteAppStoreHookError { throw deleteAppStoreHookError }
        appStoreHookList.removeAll { $0.hookId == id }
    }

    // MARK: Revenue hooks

    var createRevenueHookError: PushRelayError?
    var deleteRevenueHookError: PushRelayError?
    /// The relay's revenue hooks (`GET /v1/revenue-hooks`).
    var revenueHookList: [PushRelayRevenueHook] = []
    private var nextRevenueHook = 1
    private(set) var createdRevenueHookIds: [String] = []
    private(set) var deletedRevenueHookIds: [String] = []

    func createRevenueHook() async throws -> PushRelayRevenueHook {
        if let createRevenueHookError { throw createRevenueHookError }
        let id = "rev-\(nextRevenueHook)"
        nextRevenueHook += 1
        let hook = PushRelayRevenueHook(hookId: id, url: "https://relay.test/revenue/\(id)")
        createdRevenueHookIds.append(id)
        revenueHookList.append(hook)
        return hook
    }

    func revenueHooks() async throws -> [PushRelayRevenueHook] { revenueHookList }

    func deleteRevenueHook(id: String) async throws {
        deletedRevenueHookIds.append(id)
        callLog?.append("relay.delete")
        if let deleteRevenueHookError { throw deleteRevenueHookError }
        revenueHookList.removeAll { $0.hookId == id }
    }

    // MARK: Google Play revenue hooks

    /// Shared with other doubles to check the order of calls across them.
    var callLog: CallLog?
    var playHookToReturn = PushRelayGooglePlayHook(
        hookId: "play-hook-1234", url: "https://relay.test/rtdn/play-hook-1234?token=s3cr3t0123456789", accountId: nil,
        categories: ["purchase": true, "subscription": true, "renewal": false, "refund": true, "cancellation": true, "billing_problem": true],
        isNew: true
    )
    var registerPlayHookError: PushRelayError?
    var updatePlayHookError: PushRelayError?
    /// The answers of the status reads, in order (the last one repeats).
    var playStatuses: [Result<PushRelayGooglePlayHook, PushRelayError>] = []
    private(set) var playHookRequests: [PushRelayGooglePlayHookRequest] = []
    private(set) var playHookChanges: [(id: String, changes: PushRelayGooglePlayHookChanges)] = []
    private(set) var playStatusReads = 0

    func registerGooglePlayRevenueHook(_ request: PushRelayGooglePlayHookRequest) async throws -> PushRelayGooglePlayHook {
        playHookRequests.append(request)
        callLog?.append("relay.register")
        if let registerPlayHookError { throw registerPlayHookError }
        return playHookToReturn
    }

    func updateGooglePlayRevenueHook(id: String, _ changes: PushRelayGooglePlayHookChanges) async throws -> PushRelayGooglePlayHook {
        playHookChanges.append((id, changes))
        callLog?.append("relay.patch")
        if let updatePlayHookError { throw updatePlayHookError }
        let merged = playHookToReturn.categories.merging(changes.categories ?? [:]) { _, new in new }
        playHookToReturn = PushRelayGooglePlayHook(hookId: id, url: nil, accountId: playHookToReturn.accountId, apps: playHookToReturn.apps,
                                                   categories: merged, testReceived: playHookToReturn.testReceived,
                                                   lastTestAt: playHookToReturn.lastTestAt)
        return playHookToReturn
    }

    func googlePlayRevenueHook(id: String) async throws -> PushRelayGooglePlayHook {
        let index = min(playStatusReads, max(playStatuses.count - 1, 0))
        playStatusReads += 1
        callLog?.append("relay.status")
        guard !playStatuses.isEmpty else { return playHookToReturn }
        return try playStatuses[index].get()
    }

    func alertPreferences() async throws -> PushAlertPreferences {
        if let preferencesError { throw preferencesError }
        return preferences
    }

    func updateAlertPreferences(_ changes: [PushAlertCategory: Bool]) async throws -> PushAlertPreferences {
        preferenceChanges.append(changes)
        if let updatePreferencesError { throw updatePreferencesError }
        preferences.categories.merge(changes) { _, new in new }
        return preferences
    }

    func registerActivityToken(runKey: String, token: String) async throws {
        if let activityTokenError { throw activityTokenError }
        activityTokensSent.append((runKey, token))
    }

    var runJobsError: PushRelayError?
    private(set) var runJobsReports: [PushRelayRunJobs] = []

    func reportRunJobs(_ report: PushRelayRunJobs) async throws -> PushRelayRunJobsResult {
        runJobsReports.append(report)
        if let runJobsError { throw runJobsError }
        return PushRelayRunJobsResult(ok: true, merged: 0, updated: report.jobs.count)
    }

    func createHook(_ request: PushRelayHookRequest) async throws -> PushRelayHook {
        createdHooks.append(request)
        if let createHookError { throw createHookError }
        var hook = hookToReturn
        hook.isNew = hookIsNew
        return hook
    }

    /// The relay's CI hooks (`GET /v1/hooks`).
    var hookList: [PushRelayHookSummary] = []
    var hooksError: PushRelayError?

    func hooks() async throws -> [PushRelayHookSummary] {
        if let hooksError { throw hooksError }
        return hookList
    }

    func deleteHook(id: String) async throws {
        deletedHookIds.append(id)
        if let deleteHookError { throw deleteHookError }
    }

    // MARK: Azure DevOps project hooks

    /// The relay's project hooks (`GET /v1/azure-project-hooks`): one per
    /// project, found again on a repeat, as the relay does.
    var azureProjectHookList: [PushRelayAzureProjectHookSummary] = []
    var createAzureProjectHookError: PushRelayError?
    var azureProjectHooksError: PushRelayError?
    var deleteAzureProjectHookError: PushRelayError?
    private(set) var azureProjectHookRequests: [String] = []
    private(set) var deletedAzureProjectHookIds: [String] = []

    /// The URL of the project hook `id`.
    static func azureProjectHookURL(_ id: String) -> String { "https://relay.test/ci/azure-project/\(id)" }

    func createAzureProjectHook(externalProjectId: String) async throws -> PushRelayAzureProjectHook {
        azureProjectHookRequests.append(externalProjectId)
        callLog?.append("relay.projectHook")
        if let createAzureProjectHookError { throw createAzureProjectHookError }
        if let existing = azureProjectHookList.first(where: { $0.externalProjectId.lowercased() == externalProjectId.lowercased() }) {
            return PushRelayAzureProjectHook(hookId: existing.hookId, url: existing.url, secret: "project-secret")
        }
        let id = "ph-\(azureProjectHookList.count + 1)"
        let summary = PushRelayAzureProjectHookSummary(hookId: id, url: Self.azureProjectHookURL(id), externalProjectId: externalProjectId)
        azureProjectHookList.append(summary)
        var hook = PushRelayAzureProjectHook(hookId: id, url: summary.url, secret: "project-secret")
        hook.isNew = true
        return hook
    }

    func azureProjectHooks() async throws -> [PushRelayAzureProjectHookSummary] {
        if let azureProjectHooksError { throw azureProjectHooksError }
        return azureProjectHookList
    }

    func deleteAzureProjectHook(id: String) async throws {
        deletedAzureProjectHookIds.append(id)
        callLog?.append("relay.deleteProjectHook")
        if let deleteAzureProjectHookError { throw deleteAzureProjectHookError }
        azureProjectHookList.removeAll { $0.hookId == id }
    }
}

// MARK: - Subscriptions

@MainActor
final class InMemoryCIPushSubscriptionStore: CIPushSubscriptionStoring {
    var items: [CIPushSubscription]

    init(_ items: [CIPushSubscription] = []) {
        self.items = items
    }

    func subscriptions() async -> [CIPushSubscription] { items }

    func save(_ subscription: CIPushSubscription) async {
        items.removeAll { $0.repositoryId == subscription.repositoryId && $0.accountId == subscription.accountId }
        items.append(subscription)
    }

    func remove(repositoryId: String, accountId: String) async {
        items.removeAll { $0.repositoryId == repositoryId && $0.accountId == accountId }
    }
}

extension CIPushSubscription {
    static func fixture(accountId: String = "code.1", path: String = "octo/hello", scope: CIPushScope = .mine,
                        hookId: String = "hook-1") -> CIPushSubscription {
        CIPushSubscription(accountId: accountId, host: .github, repositoryId: "github:\(path)", repositoryName: path,
                           scope: scope, hookId: hookId, hookURL: "https://relay.test/ci/github/\(hookId)",
                           enabledAt: Date(timeIntervalSince1970: 1_800_000_000))
    }
}

@MainActor
final class MockTokenObserver: LiveActivityTokenObserving {
    private(set) var refreshCalls = 0
    func refresh() async { refreshCalls += 1 }
}

@MainActor
final class MockAlertTokenRefresher: PushAlertTokenRefreshing {
    private(set) var refreshCalls = 0
    func refresh() async { refreshCalls += 1 }
}

// MARK: - Notifications

/// `NotificationAuthorizationCenter` with a scripted status.
final class StubNotificationAuthorizationCenter: NotificationAuthorizationCenter, @unchecked Sendable {
    var status: UNAuthorizationStatus
    var grants = true
    /// Every system prompt shown through this center.
    private(set) var requestCalls = 0

    init(status: UNAuthorizationStatus) {
        self.status = status
    }

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        requestCalls += 1
        status = grants ? .authorized : .denied
        return grants
    }
}

@MainActor
final class MockRemoteNotificationRegistrar: RemoteNotificationRegistering {
    private(set) var registerCalls = 0
    /// Runs after a registration (the real client posts
    /// `.pushRelayDeviceRegistered` there).
    var onRegister: (() -> Void)?
    func registerForRemoteNotifications() { registerCalls += 1 }
}

/// `CIPushSubscriptionManaging` with scripted answers.
@MainActor
final class MockCIPushSubscriptionService: CIPushSubscriptionManaging {
    var items: [CIPushSubscription] = []
    var enableError: CIWebhookError?
    var disableError: CIWebhookError?
    /// Azure DevOps: the subscriptions `enable` returns carry the "can't
    /// delete subscriptions" state, as the registrar records it.
    var enableMissingDeletePermission = false
    private(set) var enableCalls: [(repositoryId: String, scope: CIPushScope)] = []
    private(set) var disableCalls: [String] = []
    private(set) var removedAccounts: [String] = []
    /// Registers the relay device on enable, as the real registrar does.
    var relay: MockPushRelayClient?

    func subscriptions() async -> [CIPushSubscription] { items }

    func enable(repository: CodeRepository, account: AccountModel, scope: CIPushScope) async throws -> CIPushSubscription {
        enableCalls.append((repository.id, scope))
        if let relay { _ = try await relay.ensureRegistered(pushToStartToken: nil) }
        if let enableError { throw enableError }
        var subscription = CIPushSubscription.fixture(accountId: account.id, path: repository.fullPath, scope: scope)
        if enableMissingDeletePermission { subscription.missingDeletePermission = true }
        items.removeAll { $0.repositoryId == subscription.repositoryId }
        items.append(subscription)
        return subscription
    }

    func disable(_ subscription: CIPushSubscription, account: AccountModel?) async throws {
        disableCalls.append(subscription.repositoryId)
        if let disableError { throw disableError }
        items.removeAll { $0.repositoryId == subscription.repositoryId }
    }

    /// The repositories handed over with each `removeAll`, by account id.
    private(set) var removedRepositories: [String: [CodeRepository]] = [:]

    /// What `removeAll(of:repositories:)` reports (default: every owned
    /// subscription removed).
    var removalReport: PushHookRemovalReport?

    @discardableResult
    func removeAll(of account: AccountModel, repositories: [CodeRepository]) async -> PushHookRemovalReport {
        removedAccounts.append(account.id)
        removedRepositories[account.id] = repositories
        let owned = items.filter { $0.accountId == account.id }.count
        items.removeAll { $0.accountId == account.id }
        return removalReport ?? PushHookRemovalReport(total: owned)
    }

    private(set) var syncWebhookEventsCalls = 0

    func syncWebhookEvents() async {
        syncWebhookEventsCalls += 1
    }

    /// Every map handed over, in order.
    private(set) var appliedPreferences: [PushAlertPreferences] = []

    func applyAlertPreferences(_ preferences: PushAlertPreferences) async {
        appliedPreferences.append(preferences)
    }
}

// MARK: - Alert preferences

@MainActor
final class InMemoryPushAlertPreferencesStore: PushAlertPreferencesStoring {
    var stored: PushAlertPreferences?
    private(set) var saveCalls = 0

    init(_ stored: PushAlertPreferences? = nil) {
        self.stored = stored
    }

    func preferences() async -> PushAlertPreferences { stored ?? PushAlertPreferences() }

    func save(_ preferences: PushAlertPreferences) async {
        saveCalls += 1
        stored = preferences
    }
}

extension PushAlertPreferences {
    /// Every category set to `isOn`, then `overrides`.
    static func all(_ isOn: Bool, except overrides: [PushAlertCategory: Bool] = [:]) -> PushAlertPreferences {
        var categories = Dictionary(uniqueKeysWithValues: PushAlertCategory.allCases.map { ($0, isOn) })
        categories.merge(overrides) { _, new in new }
        return PushAlertPreferences(categories: categories)
    }
}

// MARK: - ActivityKit

@MainActor
final class MockLiveActivityTokenSource: LiveActivityTokenSource {
    var areActivitiesEnabled = true
    var supportsPushToStart = true
    var activityCount = 0
    private(set) var endAllCalls = 0
    private var pushToStartContinuation: AsyncStream<Data>.Continuation?
    private var activityContinuation: AsyncStream<LiveActivityToken>.Continuation?

    func pushToStartTokens() -> AsyncStream<Data>? {
        guard supportsPushToStart else { return nil }
        return AsyncStream { pushToStartContinuation = $0 }
    }

    func activityTokens() -> AsyncStream<LiveActivityToken> {
        AsyncStream { activityContinuation = $0 }
    }

    func endAllImmediately() async -> Int {
        endAllCalls += 1
        defer { activityCount = 0 }
        return activityCount
    }

    func emitPushToStart(_ token: Data) {
        pushToStartContinuation?.yield(token)
    }

    func emitActivity(_ token: LiveActivityToken) {
        activityContinuation?.yield(token)
    }
}

// MARK: - Call order

/// The calls of several doubles, in order.
final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    var calls: [String] { lock.withLock { _calls } }
    func append(_ call: String) { lock.withLock { _calls.append(call) } }
}
