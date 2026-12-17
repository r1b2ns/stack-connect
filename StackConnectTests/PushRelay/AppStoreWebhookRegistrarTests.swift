import XCTest
@testable import StackConnect

/// `AppStoreWebhookRegistrar` (plan `push-subscription.md`, "Phase 4
/// contract"; `realtime-push-alerts.md` D7, D8, D13, D14) against the
/// in-memory webhook endpoints and a mock relay.
@MainActor
final class AppStoreWebhookRegistrarTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var manager: InMemoryAppStoreWebhookManager!
    private var factory: StubAppStoreWebhookManagerFactory!
    private let account = AccountModel(name: "Team", providerType: .apple)
    private let app = AppModel.ascFixture()
    /// `PushRelayIdentity.fixture.ownerId` is "owner-1".
    private let ourName = "StackConnect owner-1"

    override func setUp() {
        super.setUp()
        relay = MockPushRelayClient(identity: .fixture)
        manager = InMemoryAppStoreWebhookManager()
        factory = StubAppStoreWebhookManagerFactory(manager: manager)
    }

    private func makeRegistrar() -> AppStoreWebhookRegistrar {
        AppStoreWebhookRegistrar(relay: relay, managers: factory, keychain: MockKeyStorable(),
                                 now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    private func webhooks() -> [AppStoreWebhook] { manager.webhooksByApp[app.id] ?? [] }

    // MARK: - Create

    func testRegisterCreatesTheRelayHookThenTheWebhook() async throws {
        let entry = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)

        XCTAssertEqual(relay.createdAppStoreHookIds, ["asc-1"])
        let webhook = try XCTUnwrap(webhooks().first)
        XCTAssertEqual(webhook.name, ourName)
        XCTAssertEqual(webhook.url, "https://relay.test/asc/asc-1")
        XCTAssertTrue(webhook.isEnabled)
        XCTAssertEqual(webhook.eventTypes, ["APP_STORE_VERSION_APP_VERSION_STATE_UPDATED"])
        XCTAssertEqual(entry.hookId, "asc-1")
        XCTAssertEqual(entry.webhookId, webhook.id)
        XCTAssertEqual(entry.appName, "Trailhead")
        XCTAssertEqual(entry.bundleId, "com.example.app-1")
        XCTAssertEqual(entry.versions, ["ver-1": "2.4.0"])
        XCTAssertTrue(entry.isEnabled)
    }

    func testRegisterRegistersTheDeviceFirst() async throws {
        relay.identity = nil

        _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)

        XCTAssertEqual(relay.registerCalls, 1)
    }

    // MARK: - Reconcile (D8)

    func testReconcileReusesOurWebhookAndLeavesOthersAlone() async throws {
        manager.webhooksByApp[app.id] = [
            AppStoreWebhook(id: "mine", name: ourName, url: "https://relay.test/asc/old", isEnabled: false, eventTypes: []),
            AppStoreWebhook(id: "other-tool", name: "Bitrise", url: "https://bitrise.example/hook", isEnabled: true, eventTypes: ["X"]),
            AppStoreWebhook(id: "other-device", name: "StackConnect zzzzzzzz", url: "https://relay.test/asc/someone", isEnabled: true, eventTypes: [])
        ]

        let entry = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.all)

        XCTAssertEqual(entry.webhookId, "mine", "Our webhook is reused: no new slot taken")
        let mine = try XCTUnwrap(webhooks().first { $0.id == "mine" })
        XCTAssertEqual(mine.url, "https://relay.test/asc/asc-1")
        XCTAssertTrue(mine.isEnabled)
        XCTAssertEqual(Set(mine.eventTypes), Set(AppStoreWebhookEvents.all))
        XCTAssertEqual(Set(webhooks().map(\.id)), ["mine", "other-tool", "other-device"], "Other tools' and devices' stay")
        XCTAssertFalse(manager.calls.contains { if case .create = $0 { return true } else { return false } })
    }

    func testReconcileRemovesDuplicatesAndTheirStaleRelayHooks() async throws {
        relay.appStoreHookList = [PushRelayAppStoreHookSummary(hookId: "old-1", url: "https://relay.test/asc/old-1"),
                                  PushRelayAppStoreHookSummary(hookId: "old-2", url: "https://relay.test/asc/old-2")]
        manager.webhooksByApp[app.id] = [
            AppStoreWebhook(id: "a", name: ourName, url: "https://relay.test/asc/old-1", isEnabled: true, eventTypes: []),
            // Renamed by hand, still delivering to one of this owner's hooks.
            AppStoreWebhook(id: "b", name: "StackConnect copy", url: "https://relay.test/asc/old-2", isEnabled: true, eventTypes: [])
        ]

        _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)

        XCTAssertEqual(webhooks().map(\.id), ["a"])
        XCTAssertEqual(Set(relay.deletedAppStoreHookIds), ["old-1", "old-2"])
    }

    // MARK: - Failures

    func testTooManyWebhooksRollsTheRelayHookBack() async {
        manager.webhooksByApp[app.id] = (1...10).map {
            AppStoreWebhook(id: "w\($0)", name: "Tool \($0)", url: "https://tool.example/\($0)", isEnabled: true, eventTypes: [])
        }

        do {
            _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected tooManyWebhooks")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .tooManyWebhooks)
            XCTAssertFalse((error as? AppStorePushError)?.isRetryable ?? true)
        }
        XCTAssertEqual(relay.deletedAppStoreHookIds, ["asc-1"], "The relay hook without a webhook goes")
    }

    func testForbiddenIsARoleError() async {
        manager.createError = .forbidden

        do {
            _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected missingRole")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .missingRole)
            XCTAssertTrue(AppStorePushError.missingRole.message.contains("App Manager"))
        }
        XCTAssertEqual(relay.deletedAppStoreHookIds, ["asc-1"])
    }

    func testInvalidAttributeIsRejected() async {
        manager.createError = .invalidAttribute("/data/attributes/url")

        do {
            _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected rejected")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .rejected)
        }
    }

    /// D13: a 5xx whose create went through is a success after the read-back.
    func testServerErrorAppliedAnywayIsASuccessAfterReadBack() async throws {
        manager.createError = .server(statusCode: 500)
        manager.appliesBeforeFailing = true

        let entry = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)

        XCTAssertEqual(webhooks().count, 1)
        XCTAssertEqual(entry.webhookId, webhooks().first?.id)
        XCTAssertTrue(relay.deletedAppStoreHookIds.isEmpty, "The relay hook stays: the webhook exists")
    }

    /// D13: a 5xx that wasn't applied is retryable, never a role error.
    func testServerErrorNotAppliedIsRetryableAndRollsBack() async {
        manager.createError = .server(statusCode: 503)

        do {
            _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected a server error")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .appStoreConnect(.server(statusCode: 503)))
            XCTAssertTrue((error as? AppStorePushError)?.isRetryable ?? false)
        }
        XCTAssertEqual(relay.deletedAppStoreHookIds, ["asc-1"])
        XCTAssertTrue(webhooks().isEmpty)
    }

    func testRelayFailureCreatesNoWebhook() async {
        relay.createAppStoreHookError = .server(statusCode: 500)

        do {
            _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected a relay error")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .relay(.server(statusCode: 500)))
        }
        XCTAssertTrue(webhooks().isEmpty)
    }

    /// D7.
    func testImportedAccountsAreRefused() async {
        var imported = account
        imported.origin = .imported

        do {
            _ = try await makeRegistrar().register(app: app, account: imported, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected importedAccount")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .importedAccount)
        }
        XCTAssertTrue(relay.createdAppStoreHookIds.isEmpty)
    }

    /// Regression: no manager used to read "aren't available in this version
    /// yet", wrong since the core provides the endpoints. For an Apple ID
    /// session account it now says an API key is needed.
    func testWithoutAManagerAnAppleIdSessionAccountNeedsAnAPIKey() async {
        factory.manager = nil
        let sessionAccount = AccountModel(name: "Dana (Apple ID)", providerType: .apple, authMethod: .appleIdSignIn)

        do {
            _ = try await makeRegistrar().register(app: app, account: sessionAccount, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected apiKeyRequired")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .apiKeyRequired)
            XCTAssertEqual((error as? AppStorePushError)?.message,
                           "App Store Connect alerts need an account connected with an API key.")
        }
        XCTAssertTrue(relay.createdAppStoreHookIds.isEmpty)
    }

    /// Regression: an API key account without a manager (key gone from the
    /// Keychain, or connecting failed) is asked to connect again.
    func testWithoutAManagerAnAPIKeyAccountIsMissingItsKey() async {
        factory.manager = nil

        do {
            _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected missingCredentials")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .missingCredentials)
        }
        XCTAssertTrue(relay.createdAppStoreHookIds.isEmpty)
    }

    func testWithoutAManagerSendTestNeedsAnAPIKeyForAnAppleIdSessionAccount() async {
        factory.manager = nil
        let sessionAccount = AccountModel(name: "Dana (Apple ID)", providerType: .apple, authMethod: .appleIdSignIn)
        let entry = AppStoreHookEntry.fixture(hookId: "h", accountId: sessionAccount.id, appId: app.id)

        do {
            try await makeRegistrar().ping(entry, account: sessionAccount)
            XCTFail("Expected apiKeyRequired")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .apiKeyRequired)
        }
    }

    // MARK: - Unregister

    func testUnregisterRemovesTheWebhookThenTheRelayHook() async throws {
        let registrar = makeRegistrar()
        let entry = try await registrar.register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)

        try await registrar.unregister(entry, account: account)

        XCTAssertTrue(webhooks().isEmpty)
        XCTAssertEqual(relay.deletedAppStoreHookIds, ["asc-1"])
        let deleteIndex = try XCTUnwrap(manager.calls.firstIndex(of: .delete(id: entry.webhookId)))
        XCTAssertGreaterThan(deleteIndex, 0)
    }

    func testUnregisterTreatsGoneAsRemoved() async throws {
        relay.deleteAppStoreHookError = .notFound

        try await makeRegistrar().unregister(.fixture(webhookId: "gone"), account: account)

        XCTAssertEqual(relay.deletedAppStoreHookIds, ["asc-1"])
    }

    func testUnregisterReadsBackAfterA5xx() async throws {
        let registrar = makeRegistrar()
        let entry = try await registrar.register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
        manager.deleteError = .server(statusCode: 500)
        manager.appliesBeforeFailing = true

        try await registrar.unregister(entry, account: account)

        XCTAssertTrue(webhooks().isEmpty)
        XCTAssertTrue(relay.deletedAppStoreHookIds.contains("asc-1"))
    }

    func testUnregisterKeepsTheRelayHookWhenA5xxWasNotApplied() async throws {
        let registrar = makeRegistrar()
        let entry = try await registrar.register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
        manager.deleteError = .server(statusCode: 500)

        do {
            try await registrar.unregister(entry, account: account)
            XCTFail("Expected a retryable error")
        } catch {
            XCTAssertTrue((error as? AppStorePushError)?.isRetryable ?? false)
        }
        XCTAssertTrue(relay.deletedAppStoreHookIds.isEmpty)
    }

    func testUnregisterWithoutTheAccountOnlyRemovesTheRelayHook() async throws {
        try await makeRegistrar().unregister(.fixture(), account: nil)

        XCTAssertTrue(manager.calls.isEmpty)
        XCTAssertEqual(relay.deletedAppStoreHookIds, ["asc-1"])
    }

    // MARK: - Event types

    func testUpdateEventTypesPatchesOnlyWhenTheyDiffer() async throws {
        let registrar = makeRegistrar()
        let entry = try await registrar.register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)

        let same = try await registrar.updateEventTypes(of: entry, account: account, eventTypes: AppStoreWebhookEvents.base)
        let updated = try await registrar.updateEventTypes(of: entry, account: account, eventTypes: AppStoreWebhookEvents.all)

        XCTAssertNil(same)
        XCTAssertEqual(Set(updated?.eventTypes ?? []), Set(AppStoreWebhookEvents.all))
        XCTAssertEqual(Set(webhooks().first?.eventTypes ?? []), Set(AppStoreWebhookEvents.all))
    }

    func testUpdateEventTypesReadsBackAfterA5xx() async throws {
        let registrar = makeRegistrar()
        let entry = try await registrar.register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
        manager.updateError = .server(statusCode: 500)
        manager.appliesBeforeFailing = true

        let updated = try await registrar.updateEventTypes(of: entry, account: account, eventTypes: AppStoreWebhookEvents.all)

        XCTAssertEqual(Set(updated?.eventTypes ?? []), Set(AppStoreWebhookEvents.all))
    }

    // MARK: - Ping (D14)

    func testPingOfADisabledWebhookIsRefusedLocally() async {
        do {
            try await makeRegistrar().ping(.fixture(isEnabled: false), account: account)
            XCTFail("Expected webhookDisabled")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .webhookDisabled)
        }
        XCTAssertTrue(manager.calls.isEmpty)
    }

    func testPingOfAnEnabledWebhookRecordsADelivery() async throws {
        let registrar = makeRegistrar()
        let entry = try await registrar.register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)

        try await registrar.ping(entry, account: account)
        let deliveries = try await registrar.deliveries(of: entry, account: account, since: .distantPast)

        XCTAssertEqual(deliveries.map(\.state), [.succeeded])
    }

    // MARK: - Webhook deleted in App Store Connect (regression)

    /// Regression: a webhook deleted in App Store Connect read as "App Store
    /// Connect no longer finds this app." on Send Test.
    func testPingOfAWebhookDeletedInAppStoreConnectIsWebhookRemoved() async throws {
        let registrar = makeRegistrar()
        let entry = try await registrar.register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
        manager.webhooksByApp[app.id] = []

        do {
            try await registrar.ping(entry, account: account)
            XCTFail("Expected webhookRemoved")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .webhookRemoved)
        }
    }

    func testDeliveriesOfAWebhookDeletedInAppStoreConnectAreWebhookRemoved() async throws {
        let registrar = makeRegistrar()
        let entry = try await registrar.register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
        manager.webhooksByApp[app.id] = []

        do {
            _ = try await registrar.deliveries(of: entry, account: account, since: .distantPast)
            XCTFail("Expected webhookRemoved")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .webhookRemoved)
        }
    }

    func testResendOfADeliveryGoneWithItsWebhookIsWebhookRemoved() async {
        do {
            try await makeRegistrar().resend(deliveryId: "gone", account: account)
            XCTFail("Expected webhookRemoved")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .webhookRemoved)
        }
    }

    func testUpdateEventTypesOfAWebhookDeletedInAppStoreConnectIsWebhookRemoved() async {
        do {
            _ = try await makeRegistrar().updateEventTypes(of: .fixture(webhookId: "gone", eventTypes: AppStoreWebhookEvents.base),
                                                           account: account, eventTypes: AppStoreWebhookEvents.all)
            XCTFail("Expected webhookRemoved")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .webhookRemoved)
        }
    }

    /// Listing or creating an app's webhooks is scoped to the app: a 404
    /// there still means the app is gone.
    func testAppScopedNotFoundStaysAppNotFound() async {
        manager.listErrors = [.notFound]
        do {
            _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected appNotFound")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .appNotFound)
        }

        manager.createError = .notFound
        do {
            _ = try await makeRegistrar().register(app: app, account: account, eventTypes: AppStoreWebhookEvents.base)
            XCTFail("Expected appNotFound")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .appNotFound)
        }
    }

    func testWebhookRemovedHasItsOwnMessageAndCategory() {
        let removed = AppStorePushError.webhookRemoved
        XCTAssertFalse(removed.isRetryable)
        XCTAssertEqual(removed.analyticsCategory, .webhookRemoved)
        XCTAssertEqual(removed.analyticsCategory.rawValue, "webhook_removed")
        XCTAssertNotEqual(removed.message, AppStorePushError.appNotFound.message)
        XCTAssertEqual(AppStorePushError.from(AppStoreWebhookError.notFound), .appNotFound)
        XCTAssertEqual(AppStorePushError.fromWebhookCall(AppStoreWebhookError.notFound), .webhookRemoved)
        XCTAssertEqual(AppStorePushError.fromWebhookCall(AppStoreWebhookError.forbidden), .missingRole)
    }
}

/// `AppStoreWebhookEvents`: the event types per App Store Connect category.
final class AppStoreWebhookEventsTests: XCTestCase {

    func testEverythingOffKeepsTheVersionStateForTheLiveActivity() {
        XCTAssertEqual(AppStoreWebhookEvents.eventTypes(for: .all(false)), ["APP_STORE_VERSION_APP_VERSION_STATE_UPDATED"])
    }

    func testEachCategoryAlone() {
        let base = ["APP_STORE_VERSION_APP_VERSION_STATE_UPDATED"]
        let expected: [PushAlertCategory: [String]] = [
            .appVersionStatus: base,
            .buildProcessing: base + ["BUILD_UPLOAD_STATE_UPDATED"],
            .testFlightReview: base + ["BUILD_BETA_DETAIL_EXTERNAL_BUILD_STATE_UPDATED"],
            .testFlightFeedback: base + ["BETA_FEEDBACK_SCREENSHOT_SUBMISSION_CREATED", "BETA_FEEDBACK_CRASH_SUBMISSION_CREATED"]
        ]
        for (category, events) in expected {
            XCTAssertEqual(AppStoreWebhookEvents.eventTypes(for: .all(false, except: [category: true])), events, category.rawValue)
        }
    }

    func testEverythingOnAndNothingStoredCarryAllFive() {
        XCTAssertEqual(AppStoreWebhookEvents.eventTypes(for: .all(true)), AppStoreWebhookEvents.all)
        XCTAssertEqual(AppStoreWebhookEvents.eventTypes(for: PushAlertPreferences()).count, 5)
    }

    /// The background checks come from the relay's own silent pushes: no
    /// webhook event.
    func testBackgroundChecksAddNoEventType() {
        XCTAssertEqual(AppStoreWebhookEvents.eventTypes(for: .all(false, except: [.backgroundSync: true])),
                       AppStoreWebhookEvents.base)
    }

    func testCodeHostCategoriesDoNotChangeTheEventTypes() {
        XCTAssertEqual(AppStoreWebhookEvents.eventTypes(for: .all(false, except: [.release: true, .prReview: true])),
                       AppStoreWebhookEvents.base)
    }
}
