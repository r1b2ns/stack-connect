#if DEBUG
import Foundation

/// The relay in the DEBUG fake data mode: in memory, the device allowlisted.
/// No call leaves the device.
@MainActor
final class FakePushRelayClient: PushRelayClienting {

    private var identity: PushRelayIdentity?
    private var hooksById: [String: PushRelayHookSummary] = [:]
    private(set) var lastPushToStartToken: String?
    private(set) var lastAlertToken: String?
    private(set) var lastReviewPushToStartToken: String?
    private var appStoreHooksById: [String: PushRelayAppStoreHookSummary] = [:]
    private var preferences = PushAlertPreferences()

    /// Always: the fake data mode never needs a real address.
    var isConfigured: Bool { true }
    var isRegistered: Bool { identity != nil }
    var ownerId: String? { identity?.ownerId }

    @discardableResult
    func ensureRegistered(pushToStartToken: String?, alertToken: String?) async throws -> PushRelayIdentity {
        if let identity { return identity }
        let identity = PushRelayIdentity(ownerId: UUID().uuidString.lowercased(), deviceId: UUID().uuidString.lowercased(),
                                         deviceSecret: "fake", environment: .current)
        self.identity = identity
        lastPushToStartToken = pushToStartToken
        lastAlertToken = alertToken
        return identity
    }

    func deviceStatus() async throws -> PushRelayDeviceStatus {
        guard let identity else { throw PushRelayError.notRegistered }
        return PushRelayDeviceStatus(ownerId: identity.ownerId, deviceId: identity.deviceId, environment: identity.environment,
                                     canPush: true, hasPushToStartToken: lastPushToStartToken != nil,
                                     hasAlertToken: lastAlertToken != nil,
                                     hasReviewPushToStartToken: lastReviewPushToStartToken != nil)
    }

    /// In memory, the relay never loses a token.
    func reconcileSentTokens() async {}

    /// The device is allowlisted: its owner never changes.
    func reportEntitlements(_ transactions: [String]) async throws -> PushRelayEntitlementReport {
        guard let identity else { throw PushRelayError.notRegistered }
        return PushRelayEntitlementReport(ownerId: identity.ownerId, canPush: true)
    }

    func updatePushToStartToken(_ token: String) async throws {
        lastPushToStartToken = token
    }

    func clearPushToStartToken() async throws {
        lastPushToStartToken = nil
    }

    func updateAlertToken(_ token: String?) async throws {
        lastAlertToken = token
    }

    func updateReviewPushToStartToken(_ token: String) async throws {
        lastReviewPushToStartToken = token
    }

    func clearReviewPushToStartToken() async throws {
        lastReviewPushToStartToken = nil
    }

    func registerReviewActivityToken(activityKey: String, token: String) async throws {}

    func createAppStoreHook() async throws -> PushRelayAppStoreHook {
        guard identity != nil else { throw PushRelayError.notRegistered }
        let id = UUID().uuidString.lowercased()
        let url = "https://relay.invalid/asc/\(id)"
        appStoreHooksById[id] = PushRelayAppStoreHookSummary(hookId: id, url: url)
        return PushRelayAppStoreHook(hookId: id, url: url, secret: "fake")
    }

    func appStoreHooks() async throws -> [PushRelayAppStoreHookSummary] {
        Array(appStoreHooksById.values)
    }

    func deleteAppStoreHook(id: String) async throws {
        guard appStoreHooksById.removeValue(forKey: id) != nil else { throw PushRelayError.notFound }
    }

    private var revenueHooksById: [String: PushRelayRevenueHook] = [:]

    /// Like the relay: 20 per owner at most.
    func createRevenueHook() async throws -> PushRelayRevenueHook {
        guard identity != nil else { throw PushRelayError.notRegistered }
        guard revenueHooksById.count < 20 else { throw PushRelayError.rejected(statusCode: 409) }
        let id = UUID().uuidString.lowercased()
        let hook = PushRelayRevenueHook(hookId: id, url: "https://relay.invalid/revenue/\(id)")
        revenueHooksById[id] = hook
        return hook
    }

    func revenueHooks() async throws -> [PushRelayRevenueHook] {
        Array(revenueHooksById.values)
    }

    func deleteRevenueHook(id: String) async throws {
        let wasPlayHook = playHooksById.removeValue(forKey: id) != nil
        guard revenueHooksById.removeValue(forKey: id) != nil || wasPlayHook else { throw PushRelayError.notFound }
    }

    private var playHooksById: [String: PushRelayGooglePlayHook] = [:]
    /// Status reads per hook: the second one reports the test notification
    /// (the fake data mode has no Play Console).
    private var playStatusReads: [String: Int] = [:]

    func registerGooglePlayRevenueHook(_ request: PushRelayGooglePlayHookRequest) async throws -> PushRelayGooglePlayHook {
        guard identity != nil else { throw PushRelayError.notRegistered }
        let existing = playHooksById.values.first { $0.accountId == request.accountId }
        let id = existing?.hookId ?? UUID().uuidString.lowercased()
        var categories = GooglePlayRevenueCategory.defaults.reduce(into: [String: Bool]()) { $0[$1.key.rawValue] = $1.value }
        categories.merge(request.categories ?? [:]) { _, new in new }
        let hook = PushRelayGooglePlayHook(hookId: id, url: "https://relay.invalid/rtdn/\(id)?token=fake", accountId: request.accountId,
                                           apps: request.apps, categories: categories, testReceived: existing?.testReceived ?? false,
                                           lastTestAt: existing?.lastTestAt, isNew: existing == nil)
        playHooksById[id] = hook
        return hook
    }

    func updateGooglePlayRevenueHook(id: String, _ changes: PushRelayGooglePlayHookChanges) async throws -> PushRelayGooglePlayHook {
        guard let hook = playHooksById[id] else { throw PushRelayError.notFound }
        let updated = PushRelayGooglePlayHook(hookId: id, url: hook.url, accountId: hook.accountId, apps: changes.apps ?? hook.apps,
                                              categories: hook.categories.merging(changes.categories ?? [:]) { _, new in new },
                                              testReceived: hook.testReceived, lastTestAt: hook.lastTestAt)
        playHooksById[id] = updated
        return updated
    }

    func googlePlayRevenueHook(id: String) async throws -> PushRelayGooglePlayHook {
        guard let hook = playHooksById[id] else { throw PushRelayError.notFound }
        let reads = (playStatusReads[id] ?? 0) + 1
        playStatusReads[id] = reads
        guard reads >= 2, !hook.testReceived else { return hook }
        let tested = PushRelayGooglePlayHook(hookId: id, url: hook.url, accountId: hook.accountId, apps: hook.apps,
                                             categories: hook.categories, testReceived: true,
                                             lastTestAt: Date().timeIntervalSince1970)
        playHooksById[id] = tested
        return tested
    }

    private var azureProjectHooksById: [String: PushRelayAzureProjectHookSummary] = [:]

    /// Like the relay: one per project (a repeat finds it again).
    func createAzureProjectHook(externalProjectId: String) async throws -> PushRelayAzureProjectHook {
        guard identity != nil else { throw PushRelayError.notRegistered }
        let existing = azureProjectHooksById.values.first { $0.externalProjectId.lowercased() == externalProjectId.lowercased() }
        let id = existing?.hookId ?? UUID().uuidString.lowercased()
        let url = "https://relay.invalid/ci/azure-project/\(id)"
        azureProjectHooksById[id] = PushRelayAzureProjectHookSummary(hookId: id, url: url, externalProjectId: externalProjectId)
        var hook = PushRelayAzureProjectHook(hookId: id, url: url, secret: "fake")
        hook.isNew = existing == nil
        return hook
    }

    func azureProjectHooks() async throws -> [PushRelayAzureProjectHookSummary] {
        Array(azureProjectHooksById.values)
    }

    func deleteAzureProjectHook(id: String) async throws {
        guard azureProjectHooksById.removeValue(forKey: id) != nil else { throw PushRelayError.notFound }
    }

    func deleteAllHooks() async throws {
        hooksById = [:]
        azureProjectHooksById = [:]
        appStoreHooksById = [:]
        revenueHooksById = [:]
        playHooksById = [:]
        playStatusReads = [:]
    }

    func deleteDevice() async throws {
        revenueHooksById = [:]
        playHooksById = [:]
        playStatusReads = [:]
        appStoreHooksById = [:]
        lastReviewPushToStartToken = nil
        identity = nil
        hooksById = [:]
        azureProjectHooksById = [:]
        lastPushToStartToken = nil
        lastAlertToken = nil
        preferences = PushAlertPreferences()
    }

    func registerActivityToken(runKey: String, token: String) async throws {}

    func reportRunJobs(_ report: PushRelayRunJobs) async throws -> PushRelayRunJobsResult {
        PushRelayRunJobsResult(ok: true, merged: 0, updated: 0)
    }

    func createHook(_ request: PushRelayHookRequest) async throws -> PushRelayHook {
        guard request.host == CodeHostKind.github.rawValue else { throw PushRelayError.notSupported }
        let existing = hooksById.values.first { $0.repositoryId == request.repositoryId }
        let id = existing?.hookId ?? UUID().uuidString.lowercased()
        let url = "https://relay.invalid/ci/github/\(id)"
        hooksById[id] = PushRelayHookSummary(hookId: id, host: request.host, repositoryId: request.repositoryId,
                                             repositoryName: request.repositoryName, scope: request.scope, url: url)
        var hook = PushRelayHook(hookId: id, url: url, secret: "fake")
        hook.isNew = existing == nil
        return hook
    }

    func hooks() async throws -> [PushRelayHookSummary] {
        Array(hooksById.values)
    }

    func deleteHook(id: String) async throws {
        guard hooksById.removeValue(forKey: id) != nil else { throw PushRelayError.notFound }
    }

    func alertPreferences() async throws -> PushAlertPreferences {
        guard identity != nil else { throw PushRelayError.notRegistered }
        return full(preferences)
    }

    func updateAlertPreferences(_ changes: [PushAlertCategory: Bool]) async throws -> PushAlertPreferences {
        guard identity != nil else { throw PushRelayError.notRegistered }
        preferences.categories.merge(changes) { _, new in new }
        return full(preferences)
    }

    /// Every category, on by default, as the relay answers.
    private func full(_ preferences: PushAlertPreferences) -> PushAlertPreferences {
        PushAlertPreferences(categories: Dictionary(uniqueKeysWithValues: PushAlertCategory.allCases.map { ($0, preferences.isOn($0)) }))
    }
}
#endif
