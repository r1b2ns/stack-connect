import XCTest
@testable import StackConnect

/// Settings › Push › App Store Connect (`AppStorePushSettingsViewModel`).
@MainActor
final class AppStorePushSettingsViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var service: MockAppStorePushService!
    private var relay: MockPushRelayClient!
    private var analytics: MockAnalyticsTracker!
    private var center: StubNotificationAuthorizationCenter!
    private let account = AccountModel(name: "Northwind", providerType: .apple)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        service = MockAppStorePushService()
        relay = MockPushRelayClient()
        service.relay = relay
        analytics = MockAnalyticsTracker()
        center = StubNotificationAuthorizationCenter(status: .authorized)
        try await storage.save(account, id: account.id)
    }

    private func makeViewModel(accountScope: String? = nil) -> AppStorePushSettingsViewModel {
        AppStorePushSettingsViewModel(storage: storage, service: service, relay: relay, analytics: analytics,
                                      areActivitiesEnabled: { true }, notificationAuthorization: center, showsOwnerId: false,
                                      accountScope: accountScope)
    }

    private func saveApp(_ app: AppModel) async throws {
        try await storage.save(app, id: "\(app.accountId).\(app.id)")
    }

    // MARK: - Load

    func testListsTheAccountsAppsFavoritesFirstWithoutArchived() async throws {
        try await saveApp(.ascFixture(id: "b", name: "Beta", accountId: account.id))
        try await saveApp(.ascFixture(id: "a", name: "Alpha", accountId: account.id))
        try await saveApp(.ascFixture(id: "z", name: "Zulu", accountId: account.id, isFavorite: true))
        try await saveApp(.ascFixture(id: "x", name: "Archived", accountId: account.id, isArchived: true))
        let play = AccountModel(name: "Play", providerType: .googlePlay)
        try await storage.save(play, id: play.id)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.account.id), [account.id], "App Store Connect accounts only")
        XCTAssertEqual(sut.uiState.accounts.first?.apps.map(\.app.name), ["Zulu", "Alpha", "Beta"])
        XCTAssertTrue(sut.uiState.accounts.first?.isEligible ?? false)
    }

    /// D7.
    func testImportedAccountsSayWhyAndCannotTurnAppsOn() async throws {
        var imported = AccountModel(name: "Shared", providerType: .apple)
        imported.origin = .imported
        try await storage.save(imported, id: imported.id)
        try await saveApp(.ascFixture(id: "s", accountId: imported.id))
        let sut = makeViewModel()
        await sut.load()

        let section = try XCTUnwrap(sut.uiState.accounts.first { $0.id == imported.id })
        XCTAssertEqual(section.unavailableReason, AppStorePushError.importedAccount.message)

        await sut.setEnabled(true, appId: "s", accountId: imported.id)

        XCTAssertTrue(service.enabledAppIds.isEmpty)
        XCTAssertEqual(sut.uiState.accounts.first { $0.id == imported.id }?.apps.first?.errorMessage,
                       AppStorePushError.importedAccount.message)
    }

    /// Regression: an Apple ID session account was listed as eligible and
    /// only failed on the toggle, with "aren't available in this version yet".
    func testAppleIdSessionAccountsSayAnAPIKeyIsNeededAndCannotTurnAppsOn() async throws {
        let session = AccountModel(name: "Dana (Apple ID)", providerType: .apple, authMethod: .appleIdSignIn)
        try await storage.save(session, id: session.id)
        try await saveApp(.ascFixture(id: "d", accountId: session.id))
        let sut = makeViewModel()
        await sut.load()

        let section = try XCTUnwrap(sut.uiState.accounts.first { $0.id == session.id })
        XCTAssertFalse(section.isEligible)
        XCTAssertEqual(section.unavailableReason, AppStorePushError.apiKeyRequired.message)
        XCTAssertTrue(sut.uiState.accounts.first { $0.id == account.id }?.isEligible ?? false)

        await sut.setEnabled(true, appId: "d", accountId: session.id)

        XCTAssertTrue(service.enabledAppIds.isEmpty)
        XCTAssertEqual(sut.uiState.accounts.first { $0.id == session.id }?.apps.first?.errorMessage,
                       AppStorePushError.apiKeyRequired.message)
    }

    func testAnAppTurnedOnButNoLongerStoredStillShows() async throws {
        service.items = [.fixture(hookId: "h", accountId: account.id, appId: "gone", appName: "Gone App")]
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.first?.apps.map(\.app.name), ["Gone App"])
        XCTAssertTrue(sut.uiState.accounts.first?.apps.first?.isOn ?? false)
    }

    func testLoadReadsTheLastDeliveryOfAppsOn() async throws {
        try await saveApp(.ascFixture(id: "app-1", accountId: account.id))
        service.items = [.fixture(accountId: account.id, appId: "app-1")]
        service.delivery = AppStoreWebhookDelivery(id: "d", state: .failed, createdDate: Date(timeIntervalSince1970: 1), httpStatusCode: 404)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.first?.apps.first?.lastDelivery,
                       .failed(Date(timeIntervalSince1970: 1), httpStatusCode: 404, errorMessage: nil))
    }

    // MARK: - Account scope (Settings › Accounts › an account › Push Notifications)

    /// A second App Store Connect account ("Contoso", app "Cobalt") next to
    /// Northwind's "Alpha".
    private func addSecondAccount() async throws -> AccountModel {
        let second = AccountModel(name: "Contoso", providerType: .apple)
        try await storage.save(second, id: second.id)
        try await saveApp(.ascFixture(id: "a", name: "Alpha", accountId: account.id))
        try await saveApp(.ascFixture(id: "c", name: "Cobalt", accountId: second.id))
        return second
    }

    func testWithoutAScopeEveryAppStoreConnectAccountIsListed() async throws {
        let second = try await addSecondAccount()
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [second.id, account.id], "By name: Contoso, Northwind")
        XCTAssertNil(sut.uiState.scopedAccountName)
    }

    func testAScopeListsOnlyThatAccountAndItsApps() async throws {
        let second = try await addSecondAccount()
        let sut = makeViewModel(accountScope: account.id)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [account.id], "No other account's section")
        XCTAssertEqual(sut.uiState.accounts.first?.apps.map(\.app.name), ["Alpha"])
        XCTAssertFalse(sut.uiState.accounts.contains { $0.id == second.id })
        XCTAssertEqual(sut.uiState.visibleAppCount, 1)
        XCTAssertEqual(sut.uiState.scopedAccountName, "Northwind", "Titled with the account")
    }

    func testAScopedAccountWithoutAppsShowsItsEmptySection() async throws {
        _ = try await addSecondAccount()
        let empty = AccountModel(name: "Empty", providerType: .apple)
        try await storage.save(empty, id: empty.id)
        let sut = makeViewModel(accountScope: empty.id)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [empty.id])
        XCTAssertEqual(sut.uiState.accounts.first?.apps, [], "The 'No apps yet' notice")
    }

    func testAScopedImportedAccountShowsItsOwnReason() async throws {
        _ = try await addSecondAccount()
        var imported = AccountModel(name: "Shared", providerType: .apple)
        imported.origin = .imported
        try await storage.save(imported, id: imported.id)
        let sut = makeViewModel(accountScope: imported.id)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [imported.id])
        XCTAssertEqual(sut.uiState.accounts.first?.unavailableReason, AppStorePushError.importedAccount.message)
    }

    func testTurningAnAppOnInAScopedScreenWorks() async throws {
        _ = try await addSecondAccount()
        let sut = makeViewModel(accountScope: account.id)
        await sut.load()

        await sut.setEnabled(true, appId: "a", accountId: account.id)

        XCTAssertEqual(sut.uiState.accounts.first?.apps.first?.isOn, true)
        XCTAssertEqual(sut.uiState.status, .ready)
    }

    // MARK: - Toggle

    func testTurningAnAppOnRegistersTheDeviceAndTracks() async throws {
        try await saveApp(.ascFixture(id: "app-1", accountId: account.id))
        let sut = makeViewModel()
        await sut.load()
        XCTAssertEqual(sut.uiState.status, .notRegistered)

        await sut.setEnabled(true, appId: "app-1", accountId: account.id)

        let row = try XCTUnwrap(sut.uiState.accounts.first?.apps.first)
        XCTAssertTrue(row.isOn)
        XCTAssertFalse(row.isBusy)
        XCTAssertEqual(sut.uiState.status, .ready, "The first app registered the device")
        XCTAssertNotNil(sut.uiState.alertPreferences)
        let event = try XCTUnwrap(analytics.actions(of: .enableAppStorePush).first)
        XCTAssertEqual(event.parameters["result"], .string("success"))
        XCTAssertEqual(event.parameters["screen_name"], .string("push_settings_app_store_connect"))
    }

    func testAFailureShowsTheMessageAndRetries() async throws {
        try await saveApp(.ascFixture(id: "app-1", accountId: account.id))
        service.enableError = .tooManyWebhooks
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(true, appId: "app-1", accountId: account.id)

        var row = try XCTUnwrap(sut.uiState.accounts.first?.apps.first)
        XCTAssertFalse(row.isOn)
        XCTAssertEqual(row.errorMessage, AppStorePushError.tooManyWebhooks.message)
        XCTAssertEqual(row.failedAction, .enable)
        let event = try XCTUnwrap(analytics.actions(of: .enableAppStorePush).first)
        XCTAssertEqual(event.parameters["error_category"], .string("validation"))

        service.enableError = nil
        await sut.retry(appId: "app-1", accountId: account.id)

        row = try XCTUnwrap(sut.uiState.accounts.first?.apps.first)
        XCTAssertTrue(row.isOn)
        XCTAssertNil(row.errorMessage)
    }

    /// "Ask an Admin": only a key whose role can't manage webhooks asks the
    /// Account Holder or an Admin for a new key.
    func testAKeyWithoutTheRoleAsksForANewKeyAndOtherErrorsDoNot() async throws {
        try await saveApp(.ascFixture(id: "app-1", accountId: account.id))
        service.enableError = .missingRole
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(true, appId: "app-1", accountId: account.id)

        XCTAssertEqual(sut.uiState.accounts.first?.apps.first?.permissionRequest, .appStoreConnectKey(.webhooks))

        let others: [AppStorePushError] = [.tooManyWebhooks, .missingCredentials, .invalidCredentials, .rejected, .appNotFound,
                                           .appStoreConnect(.network), .appStoreConnect(.rateLimited), .relay(.offline)]
        for error in others {
            service.enableError = error
            await sut.retry(appId: "app-1", accountId: account.id)
            let row = try XCTUnwrap(sut.uiState.accounts.first?.apps.first)
            XCTAssertEqual(row.errorMessage, error.message, "\(error)")
            XCTAssertNil(row.permissionRequest, "\(error)")
        }
    }

    func testTurningAnAppOff() async throws {
        try await saveApp(.ascFixture(id: "app-1", accountId: account.id))
        service.items = [.fixture(hookId: "h", accountId: account.id, appId: "app-1")]
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(false, appId: "app-1", accountId: account.id)

        XCTAssertEqual(service.disabledHookIds, ["h"])
        XCTAssertFalse(sut.uiState.accounts.first?.apps.first?.isOn ?? true)
        XCTAssertEqual(analytics.actions(of: .disableAppStorePush).count, 1)
    }

    // MARK: - Send test (D14)

    func testSendTestOnlyForEnabledWebhooks() async throws {
        try await saveApp(.ascFixture(id: "on", accountId: account.id))
        try await saveApp(.ascFixture(id: "off", accountId: account.id))
        service.items = [.fixture(hookId: "h-on", accountId: account.id, appId: "on"),
                         .fixture(hookId: "h-off", accountId: account.id, appId: "off", isEnabled: false)]
        let sut = makeViewModel()
        await sut.load()

        await sut.sendTest(appId: "off", accountId: account.id)
        await sut.sendTest(appId: "on", accountId: account.id)

        XCTAssertEqual(service.testedHookIds, ["h-on"])
        let on = try XCTUnwrap(sut.uiState.accounts.first?.apps.first { $0.id == "on" })
        XCTAssertTrue(on.didSendTest)
        XCTAssertTrue(sut.uiState.accounts.first?.apps.first { $0.id == "off" }?.isWebhookDisabled ?? false)
        XCTAssertEqual(analytics.actions(of: .sendAppStorePushTest).first?.parameters["result"], .string("success"))
    }

    // MARK: - Webhook deleted in App Store Connect (regression)

    /// An app on whose webhook was deleted in App Store Connect, loaded.
    private func loadWithDeletedWebhook() async throws -> AppStorePushSettingsViewModel {
        try await saveApp(.ascFixture(id: "app-1", accountId: account.id))
        service.items = [.fixture(hookId: "h", accountId: account.id, appId: "app-1", webhookId: "wh-gone")]
        service.deliveryError = .webhookRemoved
        let sut = makeViewModel()
        await sut.load()
        return sut
    }

    private func firstRow(_ sut: AppStorePushSettingsViewModel) throws -> AppStorePushAppRow {
        try XCTUnwrap(sut.uiState.accounts.first?.apps.first)
    }

    /// Regression: the row stayed on with an empty delivery line and no way
    /// back but turning it off and on.
    func testAWebhookDeletedInAppStoreConnectShowsRemovedWithRecreate() async throws {
        let sut = try await loadWithDeletedWebhook()

        let row = try firstRow(sut)
        XCTAssertTrue(row.isOn)
        XCTAssertEqual(row.lastDelivery, .removed)
        XCTAssertTrue(row.isWebhookRemoved)
        XCTAssertTrue(row.canRecreate)
        XCTAssertFalse(row.canSendTest, "Recreate replaces Send Test")
        XCTAssertNil(row.errorMessage)
    }

    func testOtherDeliveryErrorsStayUnavailable() async throws {
        try await saveApp(.ascFixture(id: "app-1", accountId: account.id))
        service.items = [.fixture(accountId: account.id, appId: "app-1")]
        service.deliveryError = .appNotFound
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(try firstRow(sut).lastDelivery, .unavailable)
        XCTAssertFalse(try firstRow(sut).isWebhookRemoved)
    }

    /// Regression: Send Test said "App Store Connect no longer finds this
    /// app." The line switches to removed instead, without repeating it as
    /// an error.
    func testSendTestOnADeletedWebhookSwitchesTheLineToRemoved() async throws {
        try await saveApp(.ascFixture(id: "app-1", accountId: account.id))
        service.items = [.fixture(hookId: "h", accountId: account.id, appId: "app-1")]
        let sut = makeViewModel()
        await sut.load()
        XCTAssertEqual(try firstRow(sut).lastDelivery, AppStorePushDeliveryStatus.none)
        service.testError = .webhookRemoved
        service.deliveryError = .webhookRemoved

        await sut.sendTest(appId: "app-1", accountId: account.id)

        let row = try firstRow(sut)
        XCTAssertEqual(service.testedHookIds, ["h"])
        XCTAssertEqual(row.lastDelivery, .removed)
        XCTAssertNil(row.errorMessage)
        XCTAssertNil(row.failedAction)
        XCTAssertFalse(row.didSendTest)
        XCTAssertFalse(row.isBusy)
        XCTAssertTrue(row.canRecreate)
        let event = try XCTUnwrap(analytics.actions(of: .sendAppStorePushTest).first)
        XCTAssertEqual(event.parameters["result"], .string("failure"))
        XCTAssertEqual(event.parameters["error_category"], .string("webhook_removed"))
    }

    func testRecreateReplacesTheEntryAndClearsTheLine() async throws {
        let sut = try await loadWithDeletedWebhook()
        service.deliveryError = nil

        await sut.recreate(appId: "app-1", accountId: account.id)

        let row = try firstRow(sut)
        XCTAssertEqual(service.recreatedHookIds, ["h"])
        XCTAssertEqual(row.entry?.hookId, "h-new")
        XCTAssertTrue(row.isOn)
        XCTAssertEqual(row.lastDelivery, AppStorePushDeliveryStatus.none)
        XCTAssertFalse(row.isWebhookRemoved)
        XCTAssertTrue(row.canSendTest)
        XCTAssertFalse(row.isBusy)
        XCTAssertNil(row.errorMessage)
        let event = try XCTUnwrap(analytics.actions(of: .recreateAppStorePush).first)
        XCTAssertEqual(event.parameters["result"], .string("success"))
    }

    func testAFailedRecreateShowsTheErrorAndRetryRecreatesAgain() async throws {
        let sut = try await loadWithDeletedWebhook()
        service.recreateError = .appStoreConnect(.network)

        await sut.recreate(appId: "app-1", accountId: account.id)

        var row = try firstRow(sut)
        XCTAssertEqual(row.errorMessage, AppStorePushError.appStoreConnect(.network).message)
        XCTAssertEqual(row.failedAction, .recreate)
        XCTAssertEqual(row.entry?.hookId, "h", "The old entry stays until a new webhook exists")
        XCTAssertEqual(row.lastDelivery, .removed)
        XCTAssertFalse(row.isBusy)
        let failure = try XCTUnwrap(analytics.actions(of: .recreateAppStorePush).first)
        XCTAssertEqual(failure.parameters["result"], .string("failure"))
        XCTAssertEqual(failure.parameters["error_category"], .string("network"))

        service.recreateError = nil
        await sut.retry(appId: "app-1", accountId: account.id)

        row = try firstRow(sut)
        XCTAssertEqual(service.recreatedHookIds, ["h", "h"])
        XCTAssertEqual(row.entry?.hookId, "h-new")
        XCTAssertEqual(row.lastDelivery, AppStorePushDeliveryStatus.none)
        XCTAssertNil(row.errorMessage)
        XCTAssertNil(row.failedAction)
    }

    func testRecreateOnlyForADeletedWebhook() async throws {
        try await saveApp(.ascFixture(id: "app-1", accountId: account.id))
        service.items = [.fixture(hookId: "h", accountId: account.id, appId: "app-1")]
        let sut = makeViewModel()
        await sut.load()

        await sut.recreate(appId: "app-1", accountId: account.id)

        XCTAssertTrue(service.recreatedHookIds.isEmpty)
    }

    /// The toggle stays on while an app is recreated or tested.
    func testTheToggleFollowsTheActionInFlight() {
        var row = AppStorePushAppRow(app: .ascFixture(), entry: .fixture())
        XCTAssertTrue(row.showsOn)
        row.inFlight = .recreate
        XCTAssertTrue(row.showsOn)
        row.inFlight = .test
        XCTAssertTrue(row.showsOn)
        row.inFlight = .disable
        XCTAssertFalse(row.showsOn)
        row = AppStorePushAppRow(app: .ascFixture())
        row.inFlight = .enable
        XCTAssertTrue(row.showsOn)
    }

    // MARK: - Categories

    func testCategoriesFollowTheRelayAndPatchTheWebhooks() async throws {
        relay.identity = .fixture
        let sut = makeViewModel()
        await sut.load()
        await sut.eventTypesTask?.value

        await sut.setAlertCategory(.buildProcessing, isOn: false)
        await sut.eventTypesTask?.value

        XCTAssertFalse(sut.uiState.isAlertCategoryOn(.buildProcessing))
        XCTAssertEqual(relay.preferenceChanges, [[.buildProcessing: false]])
        XCTAssertEqual(service.appliedPreferences.count, 2, "On load, then after the change")
        XCTAssertFalse(service.appliedPreferences.last?.isOn(.buildProcessing) ?? true)
        let event = try XCTUnwrap(analytics.actions(of: .toggleAlertCategory).first)
        XCTAssertEqual(event.parameters["kind"], .string("build_processing"))
        XCTAssertEqual(event.parameters["screen_name"], .string("push_settings_app_store_connect"))
    }

    // MARK: - Search

    func testSearchMatchesNameAndBundleId() async throws {
        try await saveApp(.ascFixture(id: "trail", name: "Trailhead", accountId: account.id))
        try await saveApp(.ascFixture(id: "amp", name: "Amperia", accountId: account.id))
        let sut = makeViewModel()
        await sut.load()

        sut.uiState.searchQuery = "amper"
        XCTAssertEqual(sut.uiState.visibleAccounts.first?.apps.map(\.id), ["amp"])

        sut.uiState.searchQuery = "com.example.trail"
        XCTAssertEqual(sut.uiState.visibleAppCount, 1)

        sut.uiState.searchQuery = "nothing"
        XCTAssertTrue(sut.uiState.showsNoResults)
    }

    // MARK: - Relay not configured

    func testABuildWithoutARelaySaysSo() async {
        relay.isConfigured = false
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.status, .unavailable(message: PushRelayError.notConfiguredMessage))
    }
}

// MARK: - No account (empty state)

/// Settings › Push › App Store Connect without an account: the empty state
/// and its "Connect App Store Connect Account", which opens the wizard on
/// App Store Connect (its methods, email and password included, follow
/// `appleIdSignIn` there).
extension AppStorePushSettingsViewModelTests {

    private func makeViewModel(storage: MockPersistentStorable, accountScope: String? = nil) -> AppStorePushSettingsViewModel {
        AppStorePushSettingsViewModel(storage: storage, service: service, relay: relay, analytics: analytics,
                                      areActivitiesEnabled: { true }, notificationAuthorization: center, showsOwnerId: false,
                                      accountScope: accountScope, featureFlags: .testing([:]))
    }

    func testNoAccountShowsTheEmptyStateWithoutSearchOnceLoaded() async {
        let sut = makeViewModel(storage: MockPersistentStorable())
        XCTAssertFalse(sut.uiState.showsEmptyState, "Never before the accounts are read")

        await sut.load()

        XCTAssertTrue(sut.uiState.showsEmptyState)
        XCTAssertFalse(sut.uiState.showsSearch)
        XCTAssertTrue(sut.uiState.canConnectAccount, "App Store Connect accounts can always be added")
        XCTAssertEqual(sut.uiState.provider, .apple)
    }

    func testAnAccountShowsTheContentAndTheSearch() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
        XCTAssertTrue(sut.uiState.showsSearch)
    }

    func testAScopedScreenWithoutItsAccountShowsNoEmptyState() async {
        let sut = makeViewModel(storage: MockPersistentStorable(), accountScope: "gone")

        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    func testConnectOpensTheWizardOnAppStoreConnectAndIsTracked() async {
        let sut = makeViewModel(storage: MockPersistentStorable())
        await sut.load()

        XCTAssertEqual(sut.connectAccount(), .kind(.provider(.apple)))

        let tap = analytics.taps(of: .pushSettingsConnectAccount).first
        XCTAssertEqual(tap?.parameters[AnalyticsParameterKey.screenName], .string(AnalyticsScreen.pushSettingsAppStoreConnect.rawValue))
        XCTAssertEqual(tap?.parameters[AnalyticsParameterKey.kind], .string(ProviderType.apple.rawValue))
    }

    /// Back from the wizard with a new account: the next load shows it.
    func testLoadingAgainAfterConnectingShowsTheContent() async throws {
        let emptyStorage = MockPersistentStorable()
        let sut = makeViewModel(storage: emptyStorage)
        await sut.load()
        XCTAssertTrue(sut.uiState.showsEmptyState)

        try await emptyStorage.save(account, id: account.id)
        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
        XCTAssertEqual(sut.uiState.accounts.map(\.id), [account.id])
    }
}
