import XCTest
@testable import StackConnect

/// Settings › Push (`PushSettingsViewModel`): Live Activities off, the relay
/// status (not registered, not allowlisted, ready), the repositories of the
/// GitHub accounts (watched first) and the toggles.
@MainActor
final class PushSettingsViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var relay: MockPushRelayClient!
    private var service: MockCIPushSubscriptionService!
    private var analytics: MockAnalyticsTracker!
    private let github = CodeHostFixtures.account(.github, id: "gh.1")
    private var notificationCenter = StubNotificationAuthorizationCenter(status: .authorized)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        relay = MockPushRelayClient()
        service = MockCIPushSubscriptionService()
        service.relay = relay
        analytics = MockAnalyticsTracker()
        try await storage.save(github, id: github.id)
        let older = CodeHostFixtures.repository(.github, path: "octo/older")
        var newest = CodeHostFixtures.repository(.github, path: "octo/newest")
        newest.lastActivityAt = Date(timeIntervalSince1970: 1_900_000_000)
        let watched = CodeHostFixtures.repository(.github, path: "octo/watched")
        try await storage.save(CodeRepositoryListCache(accountId: github.id, repositories: [older, newest, watched], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: github.id))
        try await storage.save(CodeHostAccountSnapshot(accountId: github.id, watchedRepositoryIds: [watched.id]),
                               id: CodeHostAccountSnapshot.storageId(accountId: github.id))
    }

    private func makeViewModel(activitiesEnabled: Bool = true, showsOwnerId: Bool = true) -> PushSettingsViewModel {
        PushSettingsViewModel(storage: storage, keychain: keychain, service: service, relay: relay,
                              providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .github)),
                              analytics: analytics, areActivitiesEnabled: { activitiesEnabled },
                              notificationAuthorization: notificationCenter, showsOwnerId: showsOwnerId)
    }

    // MARK: - Header and status

    func testLiveActivitiesDisabledIsShown() async {
        let sut = makeViewModel(activitiesEnabled: false)

        await sut.load()

        XCTAssertFalse(sut.uiState.areActivitiesEnabled)
    }

    func testNotRegisteredBeforeTheFirstRepository() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.status, .notRegistered)
    }

    func testNotAllowlistedShowsTheOwnerId() async {
        relay.identity = .fixture
        relay.status = PushRelayDeviceStatus(ownerId: "owner-1", deviceId: "device-1", environment: .sandbox,
                                             canPush: false, hasPushToStartToken: true)
        let sut = makeViewModel(showsOwnerId: true)

        await sut.load()

        XCTAssertEqual(sut.uiState.status, .notEnabled(ownerId: "owner-1"))
        XCTAssertTrue(sut.uiState.showsOwnerId)
    }

    func testOwnerIdIsHiddenOutsideDebug() async {
        let sut = makeViewModel(showsOwnerId: false)

        XCTAssertFalse(sut.uiState.showsOwnerId)
    }

    func testAllowlistedDeviceIsReady() async {
        relay.identity = .fixture
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.status, .ready)
    }

    func testRelayFailureIsUnavailable() async {
        relay.identity = .fixture
        relay.statusError = .server(statusCode: 500)
        let sut = makeViewModel()

        await sut.load()

        guard case .unavailable(let message) = sut.uiState.status else {
            return XCTFail("Expected unavailable, got \(sut.uiState.status)")
        }
        XCTAssertFalse(message.isEmpty)
    }

    // MARK: - Repositories

    func testRepositoriesWatchedFirstThenMostRecent() async {
        let sut = makeViewModel()

        await sut.load()

        let section = try? XCTUnwrap(sut.uiState.accounts.first)
        XCTAssertEqual(section?.repositories.map(\.repository.fullPath), ["octo/watched", "octo/newest", "octo/older"])
        XCTAssertEqual(section?.repositories.map(\.isWatched), [true, false, false])
        XCTAssertEqual(section?.repositories.map(\.isOn), [false, false, false])
        XCTAssertEqual(section?.repositories.map(\.scope), [.mine, .mine, .mine], "My runs by default")
    }

    func testSubscriptionsShowOnWithTheirScope() async {
        service.items = [.fixture(accountId: github.id, path: "octo/older", scope: .all)]
        let sut = makeViewModel()

        await sut.load()

        let row = sut.uiState.accounts.first?.repositories.first { $0.repository.fullPath == "octo/older" }
        XCTAssertEqual(row?.isOn, true)
        XCTAssertEqual(row?.scope, .all)
    }

    func testOtherCodeHostsAreComingSoon() async throws {
        try await storage.save(CodeHostFixtures.account(.gitlab, id: "gl.1"), id: "gl.1")
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.comingSoonHosts, [.gitlab])
        XCTAssertEqual(sut.uiState.accounts.map(\.id), [github.id], "Only GitHub accounts list repositories")
    }

    // MARK: - Toggling

    func testTurningOnEnablesWithTheSelectedScopeAndRegistersTheDevice() async {
        let sut = makeViewModel()
        await sut.load()

        await sut.setScope(.all, repositoryId: "github:octo/newest", accountId: github.id)
        XCTAssertTrue(service.enableCalls.isEmpty, "Off: the scope is only remembered")
        await sut.setEnabled(true, repositoryId: "github:octo/newest", accountId: github.id)

        XCTAssertEqual(service.enableCalls.map(\.repositoryId), ["github:octo/newest"])
        XCTAssertEqual(service.enableCalls.map(\.scope), [.all])
        let row = sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/newest" }
        XCTAssertEqual(row?.isOn, true)
        XCTAssertNil(row?.inFlight)
        XCTAssertEqual(sut.uiState.status, .ready, "The status follows the first registration")
        let event = analytics.actions(of: .enableCIPush).first
        XCTAssertEqual(event?.parameters["result"], .string("success"))
        XCTAssertEqual(event?.parameters["scope"], .string("all"))
        XCTAssertEqual(event?.parameters["kind"], .string("github"))
    }

    func testChangingTheScopeOfAnEnabledRepositoryUpdatesIt() async {
        service.items = [.fixture(accountId: github.id, path: "octo/older", scope: .mine)]
        let sut = makeViewModel()
        await sut.load()

        await sut.setScope(.all, repositoryId: "github:octo/older", accountId: github.id)

        XCTAssertEqual(service.enableCalls.map(\.scope), [.all])
        XCTAssertEqual(sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/older" }?.scope, .all)
    }

    func testTurningOffDisables() async {
        service.items = [.fixture(accountId: github.id, path: "octo/older")]
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(false, repositoryId: "github:octo/older", accountId: github.id)

        XCTAssertEqual(service.disableCalls, ["github:octo/older"])
        XCTAssertEqual(sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/older" }?.isOn, false)
        XCTAssertEqual(analytics.actions(of: .disableCIPush).count, 1)
    }

    func testFailureShowsTheRegistrarMessageAndRetryRunsItAgain() async {
        service.enableError = .missingPermission(.github)
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(true, repositoryId: "github:octo/watched", accountId: github.id)

        var row = sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/watched" }
        XCTAssertEqual(row?.isOn, false)
        XCTAssertEqual(row?.errorMessage, CIWebhookError.missingPermission(.github).message)
        XCTAssertEqual(row?.failedAction, .enable(.mine))
        XCTAssertEqual(analytics.actions(of: .enableCIPush).first?.parameters["error_category"], .string("forbidden"))

        service.enableError = nil
        await sut.retry(repositoryId: "github:octo/watched", accountId: github.id)

        row = sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/watched" }
        XCTAssertEqual(row?.isOn, true)
        XCTAssertNil(row?.errorMessage)
        XCTAssertNil(row?.failedAction)
        XCTAssertEqual(service.enableCalls.count, 2)
    }

    func testFailedScopeChangeKeepsTheScopeInEffect() async {
        service.items = [.fixture(accountId: github.id, path: "octo/older", scope: .mine)]
        service.enableError = .codeHost(.server(statusCode: 500), .github)
        let sut = makeViewModel()
        await sut.load()

        await sut.setScope(.all, repositoryId: "github:octo/older", accountId: github.id)

        let row = sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/older" }
        XCTAssertEqual(row?.scope, .mine)
        XCTAssertEqual(row?.failedAction, .enable(.all))
    }
}

// MARK: - Notifications (Phase 3)

extension PushSettingsViewModelTests {

    func testNotificationsAreHiddenBeforeTheDeviceRegisters() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertFalse(sut.uiState.showsNotifications)
        XCTAssertNil(sut.uiState.alertPreferences)
    }

    func testRegisteredDeviceLoadsTheAlertCategories() async {
        relay.identity = .fixture
        relay.preferences = PushAlertPreferences(categories: [.reviewRequested: true, .release: false])
        let sut = makeViewModel()

        await sut.load()

        XCTAssertTrue(sut.uiState.showsNotifications)
        XCTAssertTrue(sut.uiState.isAlertCategoryOn(.reviewRequested))
        XCTAssertFalse(sut.uiState.isAlertCategoryOn(.release))
        XCTAssertTrue(sut.uiState.isAlertCategoryOn(.securityAlert), "Missing means on (the relay's default)")
    }

    func testTheFirstRepositoryLoadsTheAlertCategories() async {
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(true, repositoryId: "github:octo/newest", accountId: github.id)

        XCTAssertNotNil(sut.uiState.alertPreferences)
    }

    func testTogglingACategorySendsOnlyThatChangeAndTracksIt() async throws {
        relay.identity = .fixture
        let sut = makeViewModel()
        await sut.load()

        await sut.setAlertCategory(.prComment, isOn: false)

        XCTAssertEqual(relay.preferenceChanges, [[.prComment: false]])
        XCTAssertFalse(sut.uiState.isAlertCategoryOn(.prComment))
        XCTAssertTrue(sut.uiState.updatingCategories.isEmpty)
        let event = try XCTUnwrap(analytics.actions(of: .toggleAlertCategory).first)
        XCTAssertEqual(event.parameters["kind"], .string("pr_comment"))
        XCTAssertEqual(event.parameters["enabled"], .bool(false))
        XCTAssertEqual(event.parameters["result"], .string("success"))
    }

    func testAFailedToggleIsPutBackWithAMessage() async throws {
        relay.identity = .fixture
        relay.updatePreferencesError = .offline
        let sut = makeViewModel()
        await sut.load()

        await sut.setAlertCategory(.release, isOn: false)

        XCTAssertTrue(sut.uiState.isAlertCategoryOn(.release))
        XCTAssertNotNil(sut.uiState.alertPreferencesError)
        let event = try XCTUnwrap(analytics.actions(of: .toggleAlertCategory).first)
        XCTAssertEqual(event.parameters["result"], .string("failure"))
        XCTAssertEqual(event.parameters["error_category"], .string("network"))
    }

    func testTogglingToTheCurrentValueSendsNothing() async {
        relay.identity = .fixture
        let sut = makeViewModel()
        await sut.load()

        await sut.setAlertCategory(.release, isOn: true)

        XCTAssertTrue(relay.preferenceChanges.isEmpty)
    }

    func testUnreadableCategoriesShowAMessage() async {
        relay.identity = .fixture
        relay.preferencesError = .server(statusCode: 500)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertTrue(sut.uiState.showsNotifications)
        XCTAssertNil(sut.uiState.alertPreferences)
        XCTAssertNotNil(sut.uiState.alertPreferencesError)
    }

    func testDeniedNotificationsAreShownAndReadAgain() async {
        notificationCenter.status = .denied
        let sut = makeViewModel()

        await sut.load()
        XCTAssertTrue(sut.uiState.areNotificationsDenied)

        notificationCenter.status = .authorized
        await sut.refreshNotificationAuthorization()
        XCTAssertFalse(sut.uiState.areNotificationsDenied)
    }

    func testCategoriesAreGroupedAndEachAppearsOnce() {
        let grouped = PushAlertCategoryGroup.allCases.flatMap(\.categories)
        XCTAssertEqual(Set(grouped), Set(PushAlertCategory.allCases))
        XCTAssertEqual(grouped.count, 10)
        XCTAssertEqual(PushAlertCategory.allCases.map(\.rawValue), [
            "review_requested", "pr_review", "pr_merged", "pr_comment", "pr_check_failed",
            "ci_failed_default", "deployment", "deployment_approval", "release", "security_alert"
        ])
    }
}

/// `CIPushSubscriptionService`: the list kept on the device and the token
/// observer follow every change.
@MainActor
final class CIPushSubscriptionServiceTests: XCTestCase {

    private final class StubRegistrar: CIWebhookRegistering {
        var registerError: CIWebhookError?
        var unregisterError: CIWebhookError?
        private(set) var unregistered: [String] = []

        func register(repository: CodeRepository, account: AccountModel, scope: CIPushScope) async throws -> CIPushSubscription {
            if let registerError { throw registerError }
            return .fixture(accountId: account.id, path: repository.fullPath, scope: scope)
        }

        func unregister(_ subscription: CIPushSubscription, account: AccountModel?) async throws {
            unregistered.append(subscription.repositoryId)
            if let unregisterError { throw unregisterError }
        }

        private(set) var updatedEvents: [String] = []
        var updateEventsError: CIWebhookError?

        func updateEvents(of subscription: CIPushSubscription, account: AccountModel) async throws -> Bool {
            updatedEvents.append(subscription.repositoryId)
            if let updateEventsError { throw updateEventsError }
            return true
        }
    }

    func testEnableSavesAndRefreshesTheObserver() async throws {
        let store = InMemoryCIPushSubscriptionStore()
        let observer = MockTokenObserver()
        let sut = CIPushSubscriptionService(registrar: StubRegistrar(), store: store, observer: observer, alerts: MockAlertTokenRefresher())

        _ = try await sut.enable(repository: CodeHostFixtures.repository(), account: CodeHostFixtures.account(), scope: .all)

        XCTAssertEqual(store.items.map(\.repositoryId), ["github:octo/hello"])
        XCTAssertEqual(observer.refreshCalls, 1)
    }

    func testFailedEnableSavesNothing() async {
        let registrar = StubRegistrar()
        registrar.registerError = .missingPermission(.github)
        let store = InMemoryCIPushSubscriptionStore()
        let sut = CIPushSubscriptionService(registrar: registrar, store: store, observer: MockTokenObserver(), alerts: MockAlertTokenRefresher())

        _ = try? await sut.enable(repository: CodeHostFixtures.repository(), account: CodeHostFixtures.account(), scope: .mine)

        XCTAssertTrue(store.items.isEmpty)
    }

    func testDisableRemovesAndRefreshesTheObserver() async throws {
        let store = InMemoryCIPushSubscriptionStore([.fixture()])
        let observer = MockTokenObserver()
        let sut = CIPushSubscriptionService(registrar: StubRegistrar(), store: store, observer: observer, alerts: MockAlertTokenRefresher())

        try await sut.disable(.fixture(), account: CodeHostFixtures.account())

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(observer.refreshCalls, 1)
    }

    func testRemoveAllOfAnAccountIsBestEffortAndKeepsOtherAccounts() async {
        let registrar = StubRegistrar()
        registrar.unregisterError = .codeHost(.offline, .github)
        let store = InMemoryCIPushSubscriptionStore([
            .fixture(accountId: "code.1", path: "octo/a"),
            .fixture(accountId: "code.1", path: "octo/b"),
            .fixture(accountId: "other", path: "octo/c")
        ])
        let sut = CIPushSubscriptionService(registrar: registrar, store: store, observer: MockTokenObserver(), alerts: MockAlertTokenRefresher())

        await sut.removeAll(of: CodeHostFixtures.account(.github, id: "code.1"))

        XCTAssertEqual(registrar.unregistered, ["github:octo/a", "github:octo/b"])
        XCTAssertEqual(store.items.map(\.repositoryId), ["github:octo/c"])
    }

    func testEnableAndDisableRefreshTheAlertToken() async throws {
        let store = InMemoryCIPushSubscriptionStore()
        let alerts = MockAlertTokenRefresher()
        let sut = CIPushSubscriptionService(registrar: StubRegistrar(), store: store, observer: MockTokenObserver(), alerts: alerts)

        _ = try await sut.enable(repository: CodeHostFixtures.repository(), account: CodeHostFixtures.account(), scope: .mine)
        try await sut.disable(.fixture(), account: CodeHostFixtures.account())

        XCTAssertEqual(alerts.refreshCalls, 2)
    }

    func testSyncWebhookEventsUpdatesEveryRepositoryOfAStoredAccountBestEffort() async throws {
        let storage = MockPersistentStorable()
        let account = CodeHostFixtures.account(.github, id: "code.1")
        try await storage.save(account, id: account.id)
        let registrar = StubRegistrar()
        registrar.updateEventsError = .codeHost(.offline, .github)
        let store = InMemoryCIPushSubscriptionStore([
            .fixture(accountId: "code.1", path: "octo/a"),
            .fixture(accountId: "gone", path: "octo/b"),
            .fixture(accountId: "code.1", path: "octo/c")
        ])
        let sut = CIPushSubscriptionService(registrar: registrar, store: store, observer: MockTokenObserver(),
                                            alerts: MockAlertTokenRefresher(), storage: storage)

        await sut.syncWebhookEvents()

        XCTAssertEqual(registrar.updatedEvents, ["github:octo/a", "github:octo/c"], "A failure doesn't stop the others; an unknown account is skipped")
        XCTAssertEqual(store.items.count, 3, "Nothing removed")
    }

    func testStoreRoundTripsThroughStorage() async {
        let store = CIPushSubscriptionStore(storage: MockPersistentStorable())

        await store.save(.fixture(path: "octo/a"))
        await store.save(.fixture(path: "octo/b", scope: .all))
        await store.save(.fixture(path: "octo/a", scope: .all))
        await store.remove(repositoryId: "github:octo/b", accountId: "code.1")

        let items = await store.subscriptions()
        XCTAssertEqual(items.map(\.repositoryId), ["github:octo/a"])
        XCTAssertEqual(items.first?.scope, .all)
    }
}
