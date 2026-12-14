import XCTest
import StackProtocols
@testable import StackConnect

@MainActor
final class SettingsViewModelTests: XCTestCase {

    private func makeSUT(
        storage: MockPersistentStorable = MockPersistentStorable(),
        keychain: MockKeyStorable = MockKeyStorable(),
        analytics: MockAnalyticsTracker = MockAnalyticsTracker()
    ) -> (SettingsViewModel, AppSettings, UserDefaults, String) {
        let suite = "SettingsViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let appSettings = AppSettings(defaults: defaults)
        let sut = SettingsViewModel(
            storage: storage,
            keychain: keychain,
            appSettings: appSettings,
            analytics: analytics
        )
        return (sut, appSettings, defaults, suite)
    }

    func testPreReviewChecklistDefaultsToEnabled() {
        let (sut, _, defaults, suite) = makeSUT()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(sut.uiState.preReviewChecklistEnabled)
    }

    func testTogglePersistsToAppSettings() {
        let (sut, appSettings, defaults, suite) = makeSUT()
        defer { defaults.removePersistentDomain(forName: suite) }

        sut.setPreReviewChecklistEnabled(false)

        XCTAssertFalse(sut.uiState.preReviewChecklistEnabled)
        XCTAssertFalse(appSettings.isEnabled(.preReviewChecklistEnabled))
    }

    // MARK: - Usage analytics

    func testAnalyticsInitialStateReflectsEnabledTracker() {
        let (sut, _, defaults, suite) = makeSUT(analytics: MockAnalyticsTracker(isEnabled: true))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(sut.uiState.analyticsEnabled)
    }

    func testAnalyticsInitialStateReflectsDisabledTracker() {
        let (sut, _, defaults, suite) = makeSUT(analytics: MockAnalyticsTracker(isEnabled: false))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(sut.uiState.analyticsEnabled)
    }

    func testTurningAnalyticsOffForwardsToTracker() {
        let tracker = MockAnalyticsTracker(isEnabled: true)
        let (sut, _, defaults, suite) = makeSUT(analytics: tracker)
        defer { defaults.removePersistentDomain(forName: suite) }

        sut.setAnalyticsEnabled(false)

        XCTAssertEqual(tracker.setEnabledCalls, [false])
        XCTAssertFalse(sut.uiState.analyticsEnabled)
    }

    func testTurningAnalyticsOnForwardsToTracker() {
        let tracker = MockAnalyticsTracker(isEnabled: false)
        let (sut, _, defaults, suite) = makeSUT(analytics: tracker)
        defer { defaults.removePersistentDomain(forName: suite) }

        sut.setAnalyticsEnabled(true)

        XCTAssertEqual(tracker.setEnabledCalls, [true])
        XCTAssertTrue(sut.uiState.analyticsEnabled)
    }

    func testViewModelDoesNotWriteTheAnalyticsSettingItself() {
        let (sut, _, defaults, suite) = makeSUT(analytics: MockAnalyticsTracker(isEnabled: true))
        defer { defaults.removePersistentDomain(forName: suite) }

        sut.setAnalyticsEnabled(false)

        XCTAssertNil(defaults.object(forKey: AppSetting.analyticsEnabled.rawValue))
    }

    func testTurningAnalyticsOffThroughRealServiceSendsOnlyTheDisabledEvent() {
        let suite = "SettingsViewModelTests.analytics.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let provider = MockAnalyticsProvider()
        let service = AnalyticsService(providers: [provider], settings: settings)
        let sut = SettingsViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            appSettings: settings,
            analytics: service
        )

        sut.setAnalyticsEnabled(false)
        service.track(.screenView(.settings))

        XCTAssertEqual(provider.sentEventNames, ["analytics_disabled"])
        XCTAssertFalse(sut.uiState.analyticsEnabled)
        XCTAssertFalse(settings.isEnabled(.analyticsEnabled))
    }

    // MARK: - Accounts summary

    func testAccountsSummaryCountsEveryStoredAccountByStoreAndThoseNeedingAttention() async throws {
        let storage = MockPersistentStorable()
        let statuses = MockAccountStatusProvider()
        let accounts = [
            AccountModel(name: "Key", providerType: .apple),
            AccountModel(name: "Session", providerType: .apple, authMethod: .appleIdSignIn),
            AccountModel(name: "Fire", providerType: .firebase),
            AccountModel(name: "Play", providerType: .googlePlay)
        ]
        for account in accounts { try await storage.save(account, id: account.id) }
        statuses.statusesById = [accounts[1].id: .of(.signInExpired), accounts[3].id: .of(.pendingAgreements)]
        let sut = SettingsViewModel(storage: storage, keychain: MockKeyStorable(), analytics: MockAnalyticsTracker(),
                                    featureFlags: .googlePlayOff, statusProvider: statuses, notificationCenter: NotificationCenter())

        await sut.loadAccountsSummary()

        let summary = sut.uiState.accountsSummary
        // Regression: `googlePlayAccounts` OFF no longer hides a stored Google Play account.
        XCTAssertEqual(summary.total, 4)
        XCTAssertEqual(summary.needsAttention, 2)
        XCTAssertEqual(summary.providers, [
            .init(provider: .apple, count: 2), .init(provider: .googlePlay, count: 1), .init(provider: .firebase, count: 1)
        ])
    }

    func testAccountsSummaryIsEmptyWithoutAccounts() async {
        let sut = SettingsViewModel(storage: MockPersistentStorable(), keychain: MockKeyStorable(), analytics: MockAnalyticsTracker(),
                                    featureFlags: .googlePlayOn, statusProvider: MockAccountStatusProvider(), notificationCenter: NotificationCenter())

        await sut.loadAccountsSummary()

        XCTAssertEqual(sut.uiState.accountsSummary, .empty)
    }

    func testAccountsSummaryReloadsWhenAccountsChange() async throws {
        let storage = MockPersistentStorable()
        let center = NotificationCenter()
        let sut = SettingsViewModel(storage: storage, keychain: MockKeyStorable(), analytics: MockAnalyticsTracker(),
                                    featureFlags: .googlePlayOn, statusProvider: MockAccountStatusProvider(), notificationCenter: center)
        await sut.loadAccountsSummary()
        try await storage.save(AccountModel(name: "New", providerType: .apple), id: "new")

        AccountsChange.post(center: center)
        try await Task.sleep(for: .milliseconds(150))

        XCTAssertEqual(sut.uiState.accountsSummary.total, 1)
    }

    // MARK: - iCloud Sync (coming soon)

    /// Regression: the iCloud Sync preview row showed in Debug builds. It must
    /// stay hidden in every build until the feature ships.
    func testICloudSyncRowIsHiddenByDefaultInEveryBuild() {
        let (sut, _, defaults, suite) = makeSUT()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(SettingsViewModel.isICloudSyncPreviewBuild, "Hidden even in DEBUG builds")
        XCTAssertFalse(sut.uiState.showsICloudSync)
        XCTAssertFalse(SettingsUiState().showsICloudSync, "The default UI state hides it")
        XCTAssertFalse(sut.uiState.iCloudSyncEnabled, "Nothing syncs through iCloud yet")
    }

    func testICloudSyncRowCanStillBeShownWhenInjected() {
        let sut = SettingsViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            notificationCenter: NotificationCenter(),
            showsICloudSync: true
        )

        XCTAssertTrue(sut.uiState.showsICloudSync)
        XCTAssertFalse(sut.uiState.iCloudSyncEnabled, "Shown as a preview, always OFF")
    }

    func testICloudSyncRowCanBeHidden() {
        let sut = SettingsViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            notificationCenter: NotificationCenter(),
            showsICloudSync: false
        )

        XCTAssertFalse(sut.uiState.showsICloudSync)
        XCTAssertFalse(sut.uiState.iCloudSyncEnabled)
    }

    // MARK: - Analytics events

    func testTogglingPreReviewChecklistTracksTheNewValue() {
        let tracker = MockAnalyticsTracker()
        let (sut, _, defaults, suite) = makeSUT(analytics: tracker)
        defer { defaults.removePersistentDomain(forName: suite) }

        sut.setPreReviewChecklistEnabled(false)

        XCTAssertEqual(tracker.trackedEvents, [
            .action(.togglePreReviewChecklist, on: .settings, parameters: [AnalyticsParameterKey.enabled: .bool(false)])
        ])
    }

    // MARK: - Delete All Accounts

    private func makeDeleteAllSUT(
        storage: MockPersistentStorable,
        keychain: MockKeyStorable,
        analytics: MockAnalyticsTracker,
        featureFlags: FeatureFlags = .googlePlayOn
    ) -> SettingsViewModel {
        SettingsViewModel(storage: storage, keychain: keychain, analytics: analytics, featureFlags: featureFlags,
                          statusProvider: MockAccountStatusProvider(), notificationCenter: NotificationCenter())
    }

    /// Seeds an account with its credentials, one app, one version and one reply template.
    private func seedAccount(_ account: AccountModel, storage: MockPersistentStorable, keychain: MockKeyStorable) async throws {
        try await storage.save(account, id: account.id)
        keychain.set("secret", forKey: "credentials.\(account.id)")
        let app = AppModel(id: "app-\(account.id)", name: "App", bundleId: "com.test.app", accountId: account.id)
        try await storage.save(app, id: "\(account.id).\(app.id)")
        let version = AppStoreVersionModel(id: "version-\(account.id)", appId: app.id)
        try await storage.save(version, id: "version.\(version.id)")
        let template = ReplyTemplateModel(id: "template-\(account.id)", accountId: account.id, title: "T", body: "B")
        try await storage.save(template, id: template.id)
    }

    func testDeleteAllAccountsShowsOnlyWithAccounts() async throws {
        let storage = MockPersistentStorable()
        let sut = makeDeleteAllSUT(storage: storage, keychain: MockKeyStorable(), analytics: MockAnalyticsTracker())

        await sut.loadAccountsSummary()
        XCTAssertFalse(sut.uiState.showsDeleteAllAccounts, "Nothing to delete")

        try await storage.save(AccountModel(name: "Team", providerType: .apple), id: "team")
        await sut.loadAccountsSummary()
        XCTAssertTrue(sut.uiState.showsDeleteAllAccounts)
    }

    func testDeleteAllAccountsAsksForConfirmationFirst() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let analytics = MockAnalyticsTracker()
        try await seedAccount(AccountModel(name: "Team", providerType: .apple), storage: storage, keychain: keychain)
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: analytics)
        XCTAssertFalse(sut.uiState.showDeleteAllConfirmation)

        sut.requestDeleteAllAccounts()

        XCTAssertTrue(sut.uiState.showDeleteAllConfirmation)
        XCTAssertEqual(analytics.taps(of: .deleteAllAccounts), [.buttonTap(.deleteAllAccounts, on: .settings)])
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.count, 1, "Nothing is deleted before the confirmation")
    }

    func testDeleteAllAccountsRemovesEveryAccountWithItsDataTemplatesAndKeys() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let first = AccountModel(name: "First", providerType: .apple)
        let second = AccountModel(name: "Second", providerType: .firebase)
        try await seedAccount(first, storage: storage, keychain: keychain)
        try await seedAccount(second, storage: storage, keychain: keychain)
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: MockAnalyticsTracker())
        await sut.loadAccountsSummary()

        await sut.deleteAllAccounts()

        let accounts = try await storage.fetchAll(AccountModel.self)
        let apps = try await storage.fetchAll(AppModel.self)
        let versions = try await storage.fetchAll(AppStoreVersionModel.self)
        let templates = try await storage.fetchAll(ReplyTemplateModel.self)
        XCTAssertTrue(accounts.isEmpty)
        XCTAssertTrue(apps.isEmpty)
        XCTAssertTrue(versions.isEmpty)
        XCTAssertTrue(templates.isEmpty)
        XCTAssertNil(keychain.string(forKey: "credentials.\(first.id)"))
        XCTAssertNil(keychain.string(forKey: "credentials.\(second.id)"))
        XCTAssertEqual(sut.uiState.accountsSummary, .empty)
        XCTAssertFalse(sut.uiState.showsDeleteAllAccounts, "The section goes with the accounts")
    }

    /// Regression: every stored account is listed, so "Delete All" deletes
    /// the Google Play ones too, whatever `googlePlayAccounts` says.
    func testDeleteAllAccountsDeletesStoredGooglePlayAccountsWithTheFlagOff() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        try await seedAccount(AccountModel(name: "Apple", providerType: .apple), storage: storage, keychain: keychain)
        try await storage.save(AccountModel(id: "play", name: "Play", providerType: .googlePlay), id: "play")
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: MockAnalyticsTracker(), featureFlags: .googlePlayOff)

        await sut.deleteAllAccounts()

        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertTrue(accounts.isEmpty)
    }

    func testDeleteAllAccountsKeepsGoingWhenOneAccountFails() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let failing = AccountModel(name: "Failing", providerType: .apple)
        let healthy = AccountModel(name: "Healthy", providerType: .apple)
        try await seedAccount(failing, storage: storage, keychain: keychain)
        try await seedAccount(healthy, storage: storage, keychain: keychain)
        await storage.failDelete(AccountModel.self, id: failing.id)
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: MockAnalyticsTracker())

        await sut.deleteAllAccounts()

        let accounts = try await storage.fetchAll(AccountModel.self)
        let templates = try await storage.fetchAll(ReplyTemplateModel.self)
        XCTAssertEqual(accounts.map(\.id), [failing.id])
        XCTAssertFalse(templates.contains { $0.accountId == healthy.id })
        XCTAssertNil(keychain.string(forKey: "credentials.\(healthy.id)"))
        // The failing account keeps its credentials so it stays usable.
        XCTAssertEqual(keychain.string(forKey: "credentials.\(failing.id)"), "secret")
        XCTAssertTrue(sut.uiState.showsDeleteAllAccounts, "One account is left")
    }

    func testDeleteAllAccountsTracksConfirmTapAndSuccess() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let analytics = MockAnalyticsTracker()
        try await seedAccount(AccountModel(name: "First", providerType: .apple), storage: storage, keychain: keychain)
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: analytics)

        await sut.deleteAllAccounts()

        XCTAssertEqual(analytics.taps(of: .confirmDeleteAllAccounts), [.buttonTap(.confirmDeleteAllAccounts, on: .settings)])
        XCTAssertEqual(analytics.actions(of: .deleteAllAccounts), [
            .action(.deleteAllAccounts, on: .settings, result: .success, parameters: [
                AnalyticsParameterKey.count: .int(1),
                AnalyticsParameterKey.failedCount: .int(0)
            ])
        ])
    }

    func testDeleteAllAccountsTracksFailureWhenFetchFails() async {
        let storage = MockPersistentStorable()
        let analytics = MockAnalyticsTracker()
        await storage.failFetchAll(AccountModel.self)
        let sut = makeDeleteAllSUT(storage: storage, keychain: MockKeyStorable(), analytics: analytics)

        await sut.deleteAllAccounts()

        XCTAssertEqual(analytics.results(of: .deleteAllAccounts), [.failure])
    }

    func testDeleteAllAccountsTracksFailureWhenAnAccountFails() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let analytics = MockAnalyticsTracker()
        let failing = AccountModel(name: "Failing", providerType: .apple)
        try await seedAccount(failing, storage: storage, keychain: keychain)
        await storage.failDelete(AccountModel.self, id: failing.id)
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: analytics)

        await sut.deleteAllAccounts()

        XCTAssertEqual(analytics.results(of: .deleteAllAccounts), [.failure])
    }
}
