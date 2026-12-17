import XCTest
import UIKit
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

    // MARK: - Usage analytics opt-out sheet

    private func makeOptOutSUT(
        tracker: MockAnalyticsTracker = MockAnalyticsTracker(isEnabled: true),
        networkAudit: Bool = true
    ) -> SettingsViewModel {
        SettingsViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: tracker,
            featureFlags: .testing(networkAudit: networkAudit),
            statusProvider: MockAccountStatusProvider(),
            notificationCenter: NotificationCenter()
        )
    }

    private func screenViews(of screen: AnalyticsScreen, in tracker: MockAnalyticsTracker) -> [AnalyticsEvent] {
        tracker.trackedEvents.filter {
            $0.name == AnalyticsEventName.screenView
                && $0.parameters[AnalyticsParameterKey.screenName] == .string(screen.rawValue)
        }
    }

    private func screenName(of event: AnalyticsEvent?) -> AnalyticsValue? {
        event?.parameters[AnalyticsParameterKey.screenName]
    }

    func testSwitchingAnalyticsOffPresentsTheSheetAndKeepsAnalyticsOn() {
        let tracker = MockAnalyticsTracker(isEnabled: true)
        let sut = makeOptOutSUT(tracker: tracker)

        sut.requestAnalyticsChange(false)

        XCTAssertTrue(sut.uiState.showAnalyticsOptOut)
        XCTAssertTrue(sut.uiState.analyticsEnabled, "The switch shows ON until confirmed")
        XCTAssertTrue(tracker.setEnabledCalls.isEmpty, "Nothing is turned off yet")
        XCTAssertEqual(screenViews(of: .analyticsOptOut, in: tracker).count, 1, "The sheet shown is tracked")
    }

    func testSwitchingAnalyticsOffTwiceTracksTheSheetOnce() {
        let tracker = MockAnalyticsTracker(isEnabled: true)
        let sut = makeOptOutSUT(tracker: tracker)

        sut.requestAnalyticsChange(false)
        sut.requestAnalyticsChange(false)

        XCTAssertEqual(screenViews(of: .analyticsOptOut, in: tracker).count, 1)
    }

    func testConfirmingTheOptOutTracksTurnOffBeforeDisablingAnalytics() {
        let tracker = MockAnalyticsTracker(isEnabled: true)
        let sut = makeOptOutSUT(tracker: tracker)
        sut.requestAnalyticsChange(false)

        sut.confirmAnalyticsOptOut()

        // The mock drops events once disabled: recorded means sent first.
        let turnOff = tracker.taps(of: .turnOffAnalytics)
        XCTAssertEqual(turnOff.count, 1, "Turn Off is tracked while analytics are still on")
        XCTAssertEqual(screenName(of: turnOff.first), .string(AnalyticsScreen.analyticsOptOut.rawValue))
        XCTAssertEqual(tracker.setEnabledCalls, [false])
        XCTAssertFalse(sut.uiState.analyticsEnabled)
        XCTAssertFalse(sut.uiState.showAnalyticsOptOut)
    }

    func testConfirmingWithoutTheSheetDoesNothing() {
        let tracker = MockAnalyticsTracker(isEnabled: true)
        let sut = makeOptOutSUT(tracker: tracker)

        sut.confirmAnalyticsOptOut()

        XCTAssertTrue(tracker.setEnabledCalls.isEmpty)
        XCTAssertTrue(sut.uiState.analyticsEnabled)
    }

    func testKeepOnClosesTheSheetAndKeepsAnalyticsOn() {
        let tracker = MockAnalyticsTracker(isEnabled: true)
        let sut = makeOptOutSUT(tracker: tracker)
        sut.requestAnalyticsChange(false)

        sut.keepAnalyticsOn()

        XCTAssertFalse(sut.uiState.showAnalyticsOptOut)
        XCTAssertTrue(sut.uiState.analyticsEnabled)
        XCTAssertTrue(tracker.setEnabledCalls.isEmpty)
        XCTAssertEqual(tracker.taps(of: .keepAnalyticsOn).count, 1)
        XCTAssertEqual(screenName(of: tracker.taps(of: .keepAnalyticsOn).first), .string(AnalyticsScreen.analyticsOptOut.rawValue))
    }

    func testDismissingTheSheetKeepsAnalyticsOn() {
        let tracker = MockAnalyticsTracker(isEnabled: true)
        let sut = makeOptOutSUT(tracker: tracker)
        sut.requestAnalyticsChange(false)

        // Swiped down: SwiftUI resets the binding, then `onDismiss`.
        sut.uiState.showAnalyticsOptOut = false
        sut.cancelAnalyticsOptOut()

        XCTAssertFalse(sut.uiState.showAnalyticsOptOut)
        XCTAssertTrue(sut.uiState.analyticsEnabled)
        XCTAssertTrue(tracker.setEnabledCalls.isEmpty)
        XCTAssertFalse(sut.takePendingNetworkAudit(), "No Audit after a plain dismissal")
    }

    func testSwitchingAnalyticsOnAppliesWithoutTheSheet() {
        let tracker = MockAnalyticsTracker(isEnabled: false)
        let sut = makeOptOutSUT(tracker: tracker)

        sut.requestAnalyticsChange(true)

        XCTAssertFalse(sut.uiState.showAnalyticsOptOut)
        XCTAssertEqual(tracker.setEnabledCalls, [true])
        XCTAssertTrue(sut.uiState.analyticsEnabled)
        XCTAssertTrue(screenViews(of: .analyticsOptOut, in: tracker).isEmpty)
    }

    func testAuditFromTheSheetKeepsAnalyticsOnAndOpensTheAuditOnce() {
        let tracker = MockAnalyticsTracker(isEnabled: true)
        let sut = makeOptOutSUT(tracker: tracker, networkAudit: true)
        sut.requestAnalyticsChange(false)

        sut.openNetworkAuditFromAnalyticsOptOut()
        sut.cancelAnalyticsOptOut() // `onDismiss`

        XCTAssertFalse(sut.uiState.showAnalyticsOptOut)
        XCTAssertTrue(sut.uiState.analyticsEnabled)
        XCTAssertTrue(tracker.setEnabledCalls.isEmpty)
        let audit = tracker.taps(of: .networkAudit)
        XCTAssertEqual(audit.count, 1)
        XCTAssertEqual(screenName(of: audit.first), .string(AnalyticsScreen.analyticsOptOut.rawValue))
        XCTAssertTrue(sut.takePendingNetworkAudit(), "The Audit opens once the sheet is gone")
        XCTAssertFalse(sut.takePendingNetworkAudit(), "Only once")
    }

    func testAuditFromTheSheetIsIgnoredWithoutTheAudit() {
        let tracker = MockAnalyticsTracker(isEnabled: true)
        let sut = makeOptOutSUT(tracker: tracker, networkAudit: false)
        sut.requestAnalyticsChange(false)

        sut.openNetworkAuditFromAnalyticsOptOut()

        XCTAssertTrue(sut.uiState.showAnalyticsOptOut, "The sheet stays: there is no Audit to open")
        XCTAssertFalse(sut.takePendingNetworkAudit())
        XCTAssertTrue(tracker.taps(of: .networkAudit).isEmpty)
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
        featureFlags: FeatureFlags = .googlePlayOn,
        session: MockAppSession = MockAppSession(),
        resetter: AppDataResetting? = nil,
        authenticator: AuthenticatorStoring = InMemoryAuthenticatorStore(notificationCenter: NotificationCenter()),
        deletion: AccountDeletionSession? = nil
    ) -> SettingsViewModel {
        // The real reset over the mocks: no device effect, no preference
        // domain, no file, no relay.
        let resetter = resetter ?? AppDataResetter(
            storage: storage,
            keychain: keychain,
            authenticator: authenticator,
            preferences: [],
            files: { [] },
            relay: nil,
            system: MockAppResetSystemEffects(),
            notificationCenter: NotificationCenter()
        )
        return SettingsViewModel(storage: storage, keychain: keychain, analytics: analytics, featureFlags: featureFlags,
                                 statusProvider: MockAccountStatusProvider(), notificationCenter: NotificationCenter(),
                                 dataResetter: resetter, appSession: session, authenticator: authenticator,
                                 deletion: deletion ?? AccountDeletionTestSupport.makeSession(analytics: analytics))
    }

    /// The `delete_all_accounts` parameters added by the deletion screen.
    private static let instantResetParameters: [String: AnalyticsValue] = [
        AnalyticsParameterKey.warningCount: .int(0),
        AnalyticsParameterKey.durationBucket: .string(AnalyticsDurationBucket.under5s.rawValue)
    ]

    // MARK: Authenticator codes warning

    private static let baseDeleteAllMessage = "This deletes every account, its saved keys and all app data, such as projects and widgets, from this device. It can't be undone."

    func testDeleteAllConfirmationWarnsAboutTheAuthenticatorCodes() {
        let authenticator = InMemoryAuthenticatorStore(
            accounts: [AuthenticatorFixtures.account("GitHub", order: 0),
                       AuthenticatorFixtures.account("Google", order: 1),
                       AuthenticatorFixtures.account("AWS", order: 2)],
            notificationCenter: NotificationCenter()
        )
        let sut = makeDeleteAllSUT(storage: MockPersistentStorable(), keychain: MockKeyStorable(),
                                   analytics: MockAnalyticsTracker(), authenticator: authenticator)

        sut.requestDeleteAllAccounts()

        let message = sut.uiState.deleteAllConfirmationMessage
        XCTAssertEqual(sut.uiState.deleteAllAuthenticatorCodeCount, 3)
        XCTAssertTrue(message.hasPrefix(Self.baseDeleteAllMessage))
        XCTAssertTrue(message.contains("3 Authenticator codes are deleted too"), message)
        XCTAssertTrue(message.contains("sign in to those services another way"), message)
    }

    func testDeleteAllConfirmationWarnsAboutASingleAuthenticatorCode() {
        let authenticator = InMemoryAuthenticatorStore(accounts: [AuthenticatorFixtures.account("GitHub", order: 0)],
                                                       notificationCenter: NotificationCenter())
        let sut = makeDeleteAllSUT(storage: MockPersistentStorable(), keychain: MockKeyStorable(),
                                   analytics: MockAnalyticsTracker(), authenticator: authenticator)

        sut.requestDeleteAllAccounts()

        XCTAssertTrue(sut.uiState.deleteAllConfirmationMessage.contains("Authenticator code is deleted too"),
                      sut.uiState.deleteAllConfirmationMessage)
    }

    func testDeleteAllConfirmationDoesNotMentionTheAuthenticatorWithoutCodes() {
        let sut = makeDeleteAllSUT(storage: MockPersistentStorable(), keychain: MockKeyStorable(),
                                   analytics: MockAnalyticsTracker())

        sut.requestDeleteAllAccounts()

        XCTAssertEqual(sut.uiState.deleteAllAuthenticatorCodeCount, 0)
        XCTAssertEqual(sut.uiState.deleteAllConfirmationMessage, Self.baseDeleteAllMessage)
        XCTAssertFalse(sut.uiState.deleteAllConfirmationMessage.contains("Authenticator"))
    }

    /// The count is read each time the confirmation is requested, not cached.
    func testDeleteAllConfirmationRecountsTheAuthenticatorCodesOnEachRequest() throws {
        let authenticator = InMemoryAuthenticatorStore(notificationCenter: NotificationCenter())
        let sut = makeDeleteAllSUT(storage: MockPersistentStorable(), keychain: MockKeyStorable(),
                                   analytics: MockAnalyticsTracker(), authenticator: authenticator)
        sut.requestDeleteAllAccounts()
        XCTAssertFalse(sut.uiState.deleteAllConfirmationMessage.contains("Authenticator"))

        try authenticator.save([AuthenticatorFixtures.account("GitHub", order: 0),
                                AuthenticatorFixtures.account("Google", order: 1)])
        sut.requestDeleteAllAccounts()

        XCTAssertTrue(sut.uiState.deleteAllConfirmationMessage.contains("2 Authenticator codes are deleted too"),
                      sut.uiState.deleteAllConfirmationMessage)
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

    /// Regression: "Delete All Accounts" only showed with accounts, so
    /// someone with only Authenticator codes or other app data could not
    /// reset the app. The row is always there (no state gates it): without
    /// accounts, the confirmation still opens and the reset still runs.
    func testDeleteAllAccountsWorksWithNoAccountAndWithAccounts() async throws {
        let storage = MockPersistentStorable()
        let resetter = MockAppDataResetter()
        let session = MockAppSession()
        let sut = makeDeleteAllSUT(storage: storage, keychain: MockKeyStorable(), analytics: MockAnalyticsTracker(),
                                   session: session, resetter: resetter)

        await sut.loadAccountsSummary()
        sut.requestDeleteAllAccounts()
        XCTAssertTrue(sut.uiState.showDeleteAllConfirmation, "No account: the reset is still offered")
        await sut.deleteAllAccounts()
        XCTAssertEqual(resetter.resetCount, 1)

        try await storage.save(AccountModel(name: "Team", providerType: .apple), id: "team")
        await sut.loadAccountsSummary()
        sut.requestDeleteAllAccounts()
        XCTAssertTrue(sut.uiState.showDeleteAllConfirmation, "With accounts")
        await sut.deleteAllAccounts()
        XCTAssertEqual(resetter.resetCount, 2)
        XCTAssertEqual(session.resetCount, 2)
    }

    /// Regression: with no account but Authenticator codes, the reset runs
    /// over the real resetter, wipes the codes and leaves Settings
    /// consistent (no overlay, empty summary, a 0-account success event).
    func testDeleteAllWithNoAccountWipesTheAuthenticatorAndKeepsSettingsConsistent() async throws {
        let storage = MockPersistentStorable()
        let analytics = MockAnalyticsTracker()
        let session = MockAppSession()
        let authenticator = InMemoryAuthenticatorStore(accounts: [AuthenticatorFixtures.account("GitHub", order: 0)],
                                                       notificationCenter: NotificationCenter())
        let sut = makeDeleteAllSUT(storage: storage, keychain: MockKeyStorable(), analytics: analytics,
                                   session: session, authenticator: authenticator)
        await sut.loadAccountsSummary()

        sut.requestDeleteAllAccounts()
        XCTAssertTrue(sut.uiState.deleteAllConfirmationMessage.contains("Authenticator"),
                      "The codes warning shows even with no account: \(sut.uiState.deleteAllConfirmationMessage)")
        await sut.deleteAllAccounts()

        XCTAssertTrue(try authenticator.loadAll().isEmpty)
        XCTAssertFalse(sut.uiState.isDeletingAll)
        XCTAssertFalse(sut.uiState.showDeleteAllConfirmation)
        XCTAssertEqual(sut.uiState.accountsSummary, .empty)
        XCTAssertEqual(session.resetCount, 1)
        XCTAssertEqual(analytics.actions(of: .deleteAllAccounts), [
            .action(.deleteAllAccounts, on: .settings, result: .success, parameters: Self.instantResetParameters.merging([
                AnalyticsParameterKey.count: .int(0),
                AnalyticsParameterKey.failedCount: .int(0)
            ]) { _, new in new })
        ])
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

    /// Regression: an account whose deletion failed used to stay, with its
    /// keys. The factory reset wipes it anyway.
    func testDeleteAllAccountsWipesAnAccountWhoseDeletionFailed() async throws {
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
        XCTAssertTrue(accounts.isEmpty)
        XCTAssertTrue(templates.isEmpty)
        XCTAssertNil(keychain.string(forKey: "credentials.\(healthy.id)"))
        XCTAssertNil(keychain.string(forKey: "credentials.\(failing.id)"))
        XCTAssertEqual(sut.uiState.accountsSummary, .empty, "Nothing is left")
    }

    /// Regression: projects (and their favorites) survived "Delete All".
    func testDeleteAllAccountsDeletesProjectsToo() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let account = AccountModel(name: "Team", providerType: .apple)
        try await seedAccount(account, storage: storage, keychain: keychain)
        let projects = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        let item = StackProjectItem.appStoreApp(accountId: account.id, appId: "app-\(account.id)")
        let project = try await projects.create(name: "Trailhead", items: [item])
        _ = try await projects.setFavorite(item, isFavorite: true, inProject: project.id)
        _ = try await projects.create(name: "Empty", items: [])
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: MockAnalyticsTracker())

        await sut.deleteAllAccounts()

        let left = try await projects.projects()
        XCTAssertTrue(left.isEmpty)
    }

    func testDeleteAllAccountsStartsTheUIOver() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        try await seedAccount(AccountModel(name: "Team", providerType: .apple), storage: storage, keychain: keychain)
        let session = MockAppSession()
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: MockAnalyticsTracker(), session: session)
        sut.requestDeleteAllAccounts()

        await sut.deleteAllAccounts()

        XCTAssertEqual(session.resetCount, 1, "The root is rebuilt: stacks unwind, first tab, empty Home")
        XCTAssertFalse(sut.uiState.isDeletingAll)
        XCTAssertFalse(sut.uiState.showDeleteAllConfirmation)
    }

    func testDeleteAllAccountsStartsTheUIOverEvenWhenTheResetFails() async {
        let resetter = MockAppDataResetter()
        resetter.fails = true
        let session = MockAppSession()
        let analytics = MockAnalyticsTracker()
        let deletion = AccountDeletionTestSupport.makeSession(analytics: analytics)
        let sut = makeDeleteAllSUT(storage: MockPersistentStorable(), keychain: MockKeyStorable(), analytics: analytics,
                                   session: session, resetter: resetter, deletion: deletion)
        let closer = AccountDeletionTestSupport.closeOnFailure(deletion)
        defer { closer.cancel() }

        await sut.deleteAllAccounts()

        XCTAssertEqual(resetter.resetCount, 1)
        XCTAssertEqual(session.resetCount, 1, "The UI shows whatever is left")
        XCTAssertEqual(analytics.results(of: .deleteAllAccounts), [.failure])
        XCTAssertFalse(sut.uiState.isDeletingAll)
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
            .action(.deleteAllAccounts, on: .settings, result: .success, parameters: Self.instantResetParameters.merging([
                AnalyticsParameterKey.count: .int(1),
                AnalyticsParameterKey.failedCount: .int(0)
            ]) { _, new in new })
        ])
    }

    /// Unreadable accounts no longer stop the reset: the store is wiped.
    func testDeleteAllAccountsWipesEvenWhenTheAccountsCannotBeRead() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let analytics = MockAnalyticsTracker()
        try await seedAccount(AccountModel(name: "Team", providerType: .apple), storage: storage, keychain: keychain)
        await storage.failFetchAll(AccountModel.self)
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: analytics)

        await sut.deleteAllAccounts()

        XCTAssertEqual(analytics.results(of: .deleteAllAccounts), [.success])
        let templates = try await storage.fetchAll(ReplyTemplateModel.self)
        XCTAssertTrue(templates.isEmpty)
        XCTAssertTrue(keychain.storedKeys.isEmpty)
    }

    func testDeleteAllAccountsTracksFailureWhenTheStoreCannotBeEmptied() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let analytics = MockAnalyticsTracker()
        try await seedAccount(AccountModel(name: "Team", providerType: .apple), storage: storage, keychain: keychain)
        await storage.failDeleteEverything()
        let deletion = AccountDeletionTestSupport.makeSession(analytics: analytics)
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: analytics, deletion: deletion)
        let closer = AccountDeletionTestSupport.closeOnFailure(deletion)
        defer { closer.cancel() }

        await sut.deleteAllAccounts()

        XCTAssertEqual(analytics.results(of: .deleteAllAccounts), [.failure])
    }

    func testDeleteAllAccountsReportsAFailedAccountCleanupAsACount() async throws {
        let resetter = MockAppDataResetter()
        resetter.result = AppDataReset(accountCount: 2, failedAccountCount: 1)
        let analytics = MockAnalyticsTracker()
        let sut = makeDeleteAllSUT(storage: MockPersistentStorable(), keychain: MockKeyStorable(), analytics: analytics,
                                   resetter: resetter)

        await sut.deleteAllAccounts()

        XCTAssertEqual(analytics.actions(of: .deleteAllAccounts), [
            .action(.deleteAllAccounts, on: .settings, result: .success, parameters: Self.instantResetParameters.merging([
                AnalyticsParameterKey.count: .int(2),
                AnalyticsParameterKey.failedCount: .int(1)
            ]) { _, new in new })
        ])
    }

    /// Regression: a reset ignored because a deletion runs is not tracked
    /// as an incomplete reset, and the UI doesn't start over.
    func testAnIgnoredResetIsNotTrackedAsAFailure() async {
        let resetter = MockAppDataResetter()
        let analytics = MockAnalyticsTracker()
        let session = MockAppSession()
        let busy = BusyAccountDeletionPresenter()
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let authenticator = InMemoryAuthenticatorStore(notificationCenter: NotificationCenter())
        let sut = SettingsViewModel(storage: storage, keychain: keychain, analytics: analytics, featureFlags: .googlePlayOn,
                                    statusProvider: MockAccountStatusProvider(), notificationCenter: NotificationCenter(),
                                    dataResetter: resetter, appSession: session, authenticator: authenticator, deletion: busy)

        await sut.deleteAllAccounts()

        XCTAssertEqual(busy.resetCalls, 1)
        XCTAssertEqual(resetter.resetCount, 0)
        XCTAssertEqual(session.resetCount, 0)
        XCTAssertTrue(analytics.actions(of: .deleteAllAccounts).isEmpty)
        XCTAssertFalse(sut.uiState.isDeletingAll)
    }

    // MARK: Confirmation and cover

    /// Cancel on the Delete All confirmation: no reset, no cover.
    func testCancelingDeleteAllDeletesNothingAndShowsNoCover() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        try await seedAccount(AccountModel(name: "Team", providerType: .apple), storage: storage, keychain: keychain)
        let resetter = MockAppDataResetter()
        let analytics = MockAnalyticsTracker()
        let deletion = AccountDeletionTestSupport.makeSession(analytics: analytics)
        let session = MockAppSession()
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: analytics, session: session,
                                   resetter: resetter, deletion: deletion)

        sut.requestDeleteAllAccounts()
        sut.uiState.showDeleteAllConfirmation = false

        XCTAssertEqual(resetter.resetCount, 0)
        XCTAssertEqual(session.resetCount, 0)
        XCTAssertFalse(deletion.uiState.isPresented)
        XCTAssertEqual(deletion.uiState.phase, .idle)
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.count, 1)
        XCTAssertTrue(analytics.taps(of: .confirmDeleteAllAccounts).isEmpty)
    }

    /// Confirmed: the cover shows while the reset runs and stays on the
    /// result ("Start Over"); the UI starts over underneath.
    func testConfirmingDeleteAllShowsTheCoverAndResets() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        try await seedAccount(AccountModel(name: "Team", providerType: .apple), storage: storage, keychain: keychain)
        let analytics = MockAnalyticsTracker()
        let deletion = AccountDeletionTestSupport.makeSession(analytics: analytics)
        let session = MockAppSession()
        let sut = makeDeleteAllSUT(storage: storage, keychain: keychain, analytics: analytics, session: session, deletion: deletion)
        sut.requestDeleteAllAccounts()

        await sut.deleteAllAccounts()

        XCTAssertTrue(deletion.uiState.isPresented)
        XCTAssertEqual(deletion.uiState.scope, .all)
        XCTAssertEqual(deletion.uiState.phase, .finished(.success))
        XCTAssertEqual(deletion.uiState.primaryButtonTitle, AccountDeletionCopy.startOver)
        XCTAssertEqual(session.resetCount, 1)
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertTrue(accounts.isEmpty)
    }

    /// While the reset runs the cover is up (and Settings' own overlay).
    func testTheCoverIsUpWhileTheResetRuns() async {
        let resetter = MockAppDataResetter()
        let deletion = AccountDeletionTestSupport.makeSession()
        var duringReset: (presented: Bool, running: Bool)?
        resetter.onReset = { duringReset = (deletion.uiState.isPresented, deletion.uiState.isRunning) }
        let sut = makeDeleteAllSUT(storage: MockPersistentStorable(), keychain: MockKeyStorable(), analytics: MockAnalyticsTracker(),
                                   resetter: resetter, deletion: deletion)

        await sut.deleteAllAccounts()

        XCTAssertEqual(duringReset?.presented, true)
        XCTAssertEqual(duringReset?.running, true)
    }

    // MARK: - Open iOS Settings

    func testOpenSystemSettingsTracksTheTapAndAsksTheCoordinator() {
        let tracker = MockAnalyticsTracker()
        let (sut, _, defaults, suite) = makeSUT(analytics: tracker)
        defer { defaults.removePersistentDomain(forName: suite) }
        let navigator = SpySystemSettingsOpener()

        sut.openSystemSettings(via: navigator)

        XCTAssertEqual(navigator.openCount, 1)
        XCTAssertEqual(tracker.trackedEvents, [.buttonTap(.openSystemSettings, on: .settings)])
        XCTAssertEqual(AnalyticsButton.openSystemSettings.rawValue, "open_system_settings")
    }

    func testHomeCoordinatorOpensTheAppSettingsURL() {
        var opened: [URL] = []
        let coordinator = HomeCoordinator(systemSettings: SystemSettingsOpener { opened.append($0) })

        coordinator.openSystemSettings()

        XCTAssertEqual(opened, [URL(string: UIApplication.openSettingsURLString)])
        XCTAssertTrue(coordinator.path.isEmpty, "Leaving the app pushes no route")
    }

    func testSettingsRowOpensTheAppSettingsURLThroughTheCoordinator() {
        let tracker = MockAnalyticsTracker()
        let (sut, _, defaults, suite) = makeSUT(analytics: tracker)
        defer { defaults.removePersistentDomain(forName: suite) }
        var opened: [URL] = []
        let coordinator = HomeCoordinator(systemSettings: SystemSettingsOpener { opened.append($0) })

        sut.openSystemSettings(via: coordinator)

        XCTAssertEqual(opened, [SystemSettingsOpener.settingsURL])
        XCTAssertEqual(tracker.trackedEvents, [.buttonTap(.openSystemSettings, on: .settings)])
    }

    func testPushAndAuthenticatorCoordinatorsShareTheOpener() {
        var opened: [URL] = []
        let opener = SystemSettingsOpener { opened.append($0) }

        PushSettingsCoordinator(systemSettings: opener).openSystemSettings()
        AuthenticatorAddCoordinator(onFinish: {}, systemSettings: opener).openSystemSettings()

        XCTAssertEqual(opened.count, 2)
        XCTAssertEqual(Set(opened), [URL(string: UIApplication.openSettingsURLString)!])
    }
}

/// Records `openSystemSettings()` calls instead of leaving the app.
@MainActor
private final class SpySystemSettingsOpener: SystemSettingsOpening {
    private(set) var openCount = 0

    func openSystemSettings() {
        openCount += 1
    }
}
