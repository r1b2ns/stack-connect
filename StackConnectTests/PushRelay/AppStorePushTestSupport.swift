import Foundation
@testable import StackConnect

// MARK: - Hook store

@MainActor
final class InMemoryAppStoreHookStore: AppStoreHookStoring {
    var items: [AppStoreHookEntry]

    init(_ items: [AppStoreHookEntry] = []) {
        self.items = items
    }

    func entries() async -> [AppStoreHookEntry] { items }

    func save(_ entry: AppStoreHookEntry) async {
        items.removeAll { $0.hookId == entry.hookId || $0.appKey == entry.appKey }
        items.append(entry)
    }

    func remove(hookId: String) async {
        items.removeAll { $0.hookId == hookId }
    }
}

extension AppStoreHookEntry {
    static func fixture(hookId: String = "asc-1", accountId: String = "acc-1", appId: String = "app-1",
                        appName: String = "Trailhead", webhookId: String = "wh-1", isEnabled: Bool = true,
                        eventTypes: [String] = AppStoreWebhookEvents.all,
                        versions: [String: String] = ["ver-1": "2.4.0"]) -> AppStoreHookEntry {
        AppStoreHookEntry(hookId: hookId, accountId: accountId, appId: appId, appName: appName, bundleId: "com.example.\(appId)",
                          iconUrl: "https://example.com/\(appId).png", webhookId: webhookId, isEnabled: isEnabled,
                          eventTypes: eventTypes, versions: versions, enabledAt: Date(timeIntervalSince1970: 1_800_000_000))
    }
}

extension AppModel {
    static func ascFixture(id: String = "app-1", name: String = "Trailhead", accountId: String = "acc-1",
                           isArchived: Bool = false, isFavorite: Bool = false) -> AppModel {
        AppModel(id: id, name: name, bundleId: "com.example.\(id)", accountId: accountId,
                 iconUrl: "https://example.com/\(id).png", isArchived: isArchived, isFavorite: isFavorite,
                 platformVersions: [AppPlatformVersion(platform: "IOS", versionString: "2.4.0", id: "ver-1")])
    }
}

// MARK: - Webhook factory

/// Hands the same in-memory manager to every App Store Connect account (or
/// none, to play a build without the core's webhook endpoints).
@MainActor
final class StubAppStoreWebhookManagerFactory: AppStoreWebhookManagerMaking {
    var manager: InMemoryAppStoreWebhookManager?

    init(manager: InMemoryAppStoreWebhookManager?) {
        self.manager = manager
    }

    func makeManager(for account: AccountModel, keychain: KeyStorable) -> (any AppStoreWebhookManaging)? {
        manager
    }
}

// MARK: - Service

/// `AppStorePushManaging` with scripted answers and recorded calls.
@MainActor
final class MockAppStorePushService: AppStorePushManaging {
    var items: [AppStoreHookEntry] = []
    var enableError: AppStorePushError?
    var disableError: AppStorePushError?
    var testError: AppStorePushError?
    var recreateError: AppStorePushError?
    var delivery: AppStoreWebhookDelivery?
    var deliveryError: AppStorePushError?
    /// Registers the relay device on enable, as the real registrar does.
    var relay: MockPushRelayClient?
    private(set) var enabledAppIds: [String] = []
    private(set) var disabledHookIds: [String] = []
    private(set) var testedHookIds: [String] = []
    private(set) var recreatedHookIds: [String] = []
    private(set) var removedAccounts: [String] = []
    private(set) var appliedPreferences: [PushAlertPreferences] = []
    private(set) var syncEventTypesCalls = 0

    func entries() async -> [AppStoreHookEntry] { items }

    func enable(app: AppModel, account: AccountModel) async throws -> AppStoreHookEntry {
        enabledAppIds.append(app.id)
        if let relay { _ = try await relay.ensureRegistered(pushToStartToken: nil) }
        if let enableError { throw enableError }
        let entry = AppStoreHookEntry.fixture(hookId: "asc-\(app.id)", accountId: account.id, appId: app.id, appName: app.name)
        items.append(entry)
        return entry
    }

    func disable(_ entry: AppStoreHookEntry, account: AccountModel?) async throws {
        disabledHookIds.append(entry.hookId)
        if let disableError { throw disableError }
        items.removeAll { $0.hookId == entry.hookId }
    }

    func recreate(_ entry: AppStoreHookEntry, app: AppModel, account: AccountModel) async throws -> AppStoreHookEntry {
        recreatedHookIds.append(entry.hookId)
        if let recreateError { throw recreateError }
        let renewed = AppStoreHookEntry.fixture(hookId: "\(entry.hookId)-new", accountId: account.id, appId: app.id,
                                                appName: app.name, webhookId: "\(entry.webhookId)-new")
        items.removeAll { $0.appKey == entry.appKey }
        items.append(renewed)
        return renewed
    }

    /// What `removeAll(of:)` reports (default: every owned entry removed).
    var removalReport: PushHookRemovalReport?

    @discardableResult
    func removeAll(of account: AccountModel) async -> PushHookRemovalReport {
        removedAccounts.append(account.id)
        let owned = items.filter { $0.accountId == account.id }.count
        items.removeAll { $0.accountId == account.id }
        return removalReport ?? PushHookRemovalReport(total: owned)
    }

    func sendTest(_ entry: AppStoreHookEntry, account: AccountModel) async throws {
        testedHookIds.append(entry.hookId)
        if let testError { throw testError }
    }

    func lastDelivery(of entry: AppStoreHookEntry, account: AccountModel) async throws -> AppStoreWebhookDelivery? {
        if let deliveryError { throw deliveryError }
        return delivery
    }

    func applyAlertPreferences(_ preferences: PushAlertPreferences) async {
        appliedPreferences.append(preferences)
    }

    func syncEventTypes() async {
        syncEventTypesCalls += 1
    }
}
