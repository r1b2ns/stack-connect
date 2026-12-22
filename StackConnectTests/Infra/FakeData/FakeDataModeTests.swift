import SwiftData
import XCTest
@testable import StackConnect

final class FakeDataModeTests: XCTestCase {

    func testDisabledWithoutSwitches() {
        let mode = FakeDataMode(arguments: ["StackConnect"], environment: [:])
        XCTAssertFalse(mode.isEnabled)
        XCTAssertFalse(mode.shouldReset)
    }

    func testLaunchArgumentEnables() {
        let mode = FakeDataMode(arguments: ["StackConnect", "-StackFakeData", "YES"], environment: [:])
        XCTAssertTrue(mode.isEnabled)
        XCTAssertFalse(mode.shouldReset)
    }

    func testLaunchArgumentAcceptsTrueAndOne() {
        XCTAssertTrue(FakeDataMode(arguments: ["-StackFakeData", "true"], environment: [:]).isEnabled)
        XCTAssertTrue(FakeDataMode(arguments: ["-StackFakeData", "1"], environment: [:]).isEnabled)
    }

    func testEnvironmentEnables() {
        let mode = FakeDataMode(arguments: [], environment: ["STACK_FAKE_DATA": "1"])
        XCTAssertTrue(mode.isEnabled)
    }

    func testArgumentNoWinsOverEnvironment() {
        let mode = FakeDataMode(arguments: ["-StackFakeData", "NO"], environment: ["STACK_FAKE_DATA": "1"])
        XCTAssertFalse(mode.isEnabled)
    }

    func testLastArgumentOccurrenceWins() {
        let mode = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeData", "NO"], environment: [:])
        XCTAssertFalse(mode.isEnabled)
    }

    func testArgumentWithoutValueIsIgnored() {
        XCTAssertFalse(FakeDataMode(arguments: ["-StackFakeData"], environment: [:]).isEnabled)
    }

    func testResetNeedsTheModeToBeEnabled() {
        let resetOnly = FakeDataMode(arguments: ["-StackFakeDataReset", "YES"], environment: [:])
        XCTAssertFalse(resetOnly.isEnabled)
        XCTAssertFalse(resetOnly.shouldReset)

        let both = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeDataReset", "YES"], environment: [:])
        XCTAssertTrue(both.shouldReset)

        let viaEnvironment = FakeDataMode(arguments: [], environment: ["STACK_FAKE_DATA": "1", "STACK_FAKE_DATA_RESET": "YES"])
        XCTAssertTrue(viaEnvironment.shouldReset)
    }

    func testUnitTestHostIsNotInFakeMode() {
        // The test host is launched without the switches: real seams stay installed.
        XCTAssertFalse(FakeDataMode.current.isEnabled)
        XCTAssertTrue(KeychainStorable.shared is KeychainStorable)
        XCTAssertTrue(BackendEnvironment.coreProviders is RustCoreProviderFactory)
        XCTAssertTrue(BackendEnvironment.firebaseProviders is LiveFirebaseProviderFactory)
    }

    func testHomeScreenWidgetsSwitchNeedsTheMode() {
        XCTAssertTrue(FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeDataWidgets", "YES"], environment: [:]).feedsHomeScreenWidgets)
        XCTAssertTrue(FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: ["STACK_FAKE_DATA_WIDGETS": "1"]).feedsHomeScreenWidgets)
        XCTAssertFalse(FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:]).feedsHomeScreenWidgets)
        XCTAssertFalse(FakeDataMode(arguments: ["-StackFakeDataWidgets", "YES"], environment: [:]).feedsHomeScreenWidgets)
    }

    func testPlayDeveloperIdOverrideIsReadVerbatimOnlyInTheMode() {
        let mode = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakePlayDeveloperId", " abc "], environment: [:])
        XCTAssertEqual(mode.playDeveloperId, " abc ")

        XCTAssertNil(FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:]).playDeveloperId)
        XCTAssertNil(FakeDataMode(arguments: ["-StackFakePlayDeveloperId", "abc"], environment: [:]).playDeveloperId,
                     "Without the mode the override is ignored")
    }

    func testPlayQuotaSwitchNeedsTheMode() {
        XCTAssertTrue(FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakePlayQuota", "YES"], environment: [:]).simulatesPlayQuota)
        XCTAssertFalse(FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:]).simulatesPlayQuota)
        XCTAssertFalse(FakeDataMode(arguments: ["-StackFakePlayQuota", "YES"], environment: [:]).simulatesPlayQuota)
    }

    // MARK: - Apple ID session account (-StackFakeAppleIdSession)

    func testAppleIdSessionSwitchNeedsTheMode() {
        XCTAssertTrue(FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeAppleIdSession", "YES"], environment: [:]).seedsAppleIdSession)
        XCTAssertFalse(FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:]).seedsAppleIdSession)
        XCTAssertFalse(FakeDataMode(arguments: ["-StackFakeAppleIdSession", "YES"], environment: [:]).seedsAppleIdSession)
    }

    @MainActor
    func testAppleIdSessionSeedsThePersonalAccountAsASessionAccount() {
        let clock = FakeClock()
        let personal = FakeDataSeeder.AccountID.personalAppStore

        let session = FakeDataSeeder.accounts(clock: clock, appleIdSession: true)
        XCTAssertEqual(session.first { $0.id == personal }?.authMethod, .appleIdSignIn)
        XCTAssertEqual(session.filter { $0.authMethod == .appleIdSignIn }.count, 1, "Only the personal account")
        XCTAssertEqual(FakeDataSeeder.accounts(clock: clock).first { $0.id == personal }?.authMethod, .keyFile)
        XCTAssertNotEqual(FakeDataSeeder.seedMarker(includesGooglePlay: true, appleIdSession: true),
                          FakeDataSeeder.seedMarker(includesGooglePlay: true), "Toggling the switch re-seeds")

        let keys = MockKeyStorable()
        FakeDataSeeder.writeCredentials(into: keys, appleIdSession: true)
        let credentials: AppleCredentials? = keys.object(forKey: "credentials.\(personal)")
        XCTAssertEqual(credentials?.webSession?.appleId, FakeAppStoreConnectCatalog.personalIssuerId,
                       "The fake core resolves the personal team by this ID")
    }

    // MARK: - Account deletion hold (-StackFakeAccountDeletionHold)

    func testAccountDeletionHoldIsReadInSecondsOnlyInTheMode() {
        let unset = FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:])
        let held = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeAccountDeletionHold", "30"], environment: [:])
        let invalid = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeAccountDeletionHold", "soon"], environment: [:])
        let negative = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeAccountDeletionHold", "-1"], environment: [:])
        let off = FakeDataMode(arguments: ["-StackFakeAccountDeletionHold", "30"], environment: [:])

        XCTAssertNil(unset.accountDeletionHold)
        XCTAssertEqual(held.accountDeletionHold, 30)
        XCTAssertNil(invalid.accountDeletionHold)
        XCTAssertNil(negative.accountDeletionHold)
        XCTAssertNil(off.accountDeletionHold, "Only with the mode itself")
    }

    // MARK: - Extra accounts (-StackFakeExtraAccounts)

    func testExtraAccountsAreReadAsACountOnlyInTheMode() {
        let unset = FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:])
        let twelve = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeExtraAccounts", "12"], environment: [:])
        let invalid = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeExtraAccounts", "lots"], environment: [:])
        let fractional = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeExtraAccounts", "2.5"], environment: [:])
        let negative = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeExtraAccounts", "-3"], environment: [:])
        let off = FakeDataMode(arguments: ["-StackFakeExtraAccounts", "12"], environment: [:])

        XCTAssertEqual(unset.extraAccounts, 0)
        XCTAssertEqual(twelve.extraAccounts, 12)
        XCTAssertEqual(invalid.extraAccounts, 0, "Invalid values are ignored")
        XCTAssertEqual(fractional.extraAccounts, 0, "Only whole counts")
        XCTAssertEqual(negative.extraAccounts, 0, "Negative values are ignored")
        XCTAssertEqual(off.extraAccounts, 0, "Only with the mode itself")
    }

    @MainActor
    func testExtraAccountsAreSeededOnTopOfTheDefaultSetAcrossEveryProvider() {
        let clock = FakeClock()
        let hosts = Set(CodeHostKind.allCases)
        let defaults = FakeDataSeeder.accounts(clock: clock, codeHosts: hosts)
        let crowded = FakeDataSeeder.accounts(clock: clock, codeHosts: hosts, extraAccounts: 12)

        XCTAssertEqual(crowded.count, defaults.count + 12)
        XCTAssertEqual(Array(crowded.prefix(defaults.count)).map(\.id), defaults.map(\.id), "The default set is unchanged")
        let extras = crowded.filter { $0.id.hasPrefix(FakeDataSeeder.extraAccountIdPrefix) }
        XCTAssertEqual(extras.count, 12)
        XCTAssertEqual(Set(crowded.map(\.id)).count, crowded.count, "Distinct IDs")
        XCTAssertEqual(Set(extras.map(\.name)).count, extras.count, "Distinct names")
        XCTAssertEqual(Set(extras.map(\.providerType)), Set(ProviderType.allCases), "Every provider type")
        XCTAssertEqual(FakeDataSeeder.accounts(clock: clock, includesGooglePlay: false, codeHosts: [], extraAccounts: 6)
                        .filter { $0.id.hasPrefix(FakeDataSeeder.extraAccountIdPrefix) }.map(\.providerType).filter { $0 == .googlePlay || $0.codeHost != nil },
                       [], "Only the provider types the session seeds")
        XCTAssertEqual(FakeDataSeeder.seedMarker(includesGooglePlay: true, extraAccounts: 0),
                       FakeDataSeeder.seedMarker(includesGooglePlay: true), "The default marker is unchanged")
        XCTAssertNotEqual(FakeDataSeeder.seedMarker(includesGooglePlay: true, extraAccounts: 12),
                          FakeDataSeeder.seedMarker(includesGooglePlay: true), "Changing the count re-seeds")

        let keys = MockKeyStorable()
        FakeDataSeeder.writeCredentials(into: keys, codeHosts: hosts, extraAccounts: extras)
        for account in extras {
            XCTAssertNotNil(keys.data(forKey: "credentials.\(account.id)"), "\(account.name) (\(account.providerType)) has credentials")
        }
    }

    @MainActor
    func testTheExtraAccountsAreWrittenToTheFakeStore() throws {
        let container = try ModelContainer(for: PersistedItem.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try FakeDataSeeder.seedIfNeeded(container: container, clock: FakeClock(), includesGooglePlay: true,
                                        codeHosts: Set(CodeHostKind.allCases), extraAccounts: 5)

        let items = try ModelContext(container).fetch(FetchDescriptor<PersistedItem>())
        let accounts = items.filter { $0.typeName == String(describing: AccountModel.self) }
        XCTAssertEqual(accounts.filter { $0.identifier.hasPrefix(FakeDataSeeder.extraAccountIdPrefix) }.count, 5)
    }
}

#if DEBUG
/// What a fresh fake session turns on and pins on the Home
/// (`FakeDataBootstrap`).
@MainActor
final class FakeDataBootstrapSeedTests: XCTestCase {

    func testTheSeededDashboardShowsRunningPipelinesFirst() {
        let kinds = FakeDataBootstrap.seededDashboard().map(\.kind)

        XCTAssertEqual(kinds.filter { $0 == .runningPipelines }.count, 1)
        XCTAssertEqual(kinds.first, .runningPipelines, "At the top of the Home")
        XCTAssertEqual(Set(kinds), Set(HomeWidgetKind.allCases), "Every Home widget")
    }

    func testTheSessionDefaultsTurnOnThePlayReleaseWritesOnly() {
        let seeded = FakeDataBootstrap.sessionDefaults(for: FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:]))
        let empty = FakeDataBootstrap.sessionDefaults(
            for: FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeDataEmpty", "YES"], environment: [:])
        )

        XCTAssertEqual(seeded, [.googlePlayReleaseWrites: true])
        XCTAssertEqual(seeded[.googlePlayReleaseWrites], true)
        XCTAssertEqual(empty[.googlePlayReleaseWrites], true)
        XCTAssertNil(seeded[.googlePlayAccounts], "Google Play stays out (App Review 2.3.10)")
    }

    func testEveryCodeHostIsSeededUnlessTheLaunchArgumentNarrowsIt() {
        let all = FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:])
        let some = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeCodeHosts", "gitlab, azureDevOps"], environment: [:])
        let none = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeCodeHosts", "none"], environment: [:])
        let off = FakeDataMode(arguments: ["-StackFakeCodeHosts", "github"], environment: [:])

        XCTAssertEqual(all.codeHosts, Set(CodeHostKind.allCases))
        XCTAssertEqual(some.codeHosts, [.gitlab, .azureDevOps])
        XCTAssertEqual(none.codeHosts, [])
        XCTAssertEqual(off.codeHosts, [], "Only with the mode itself")
    }

    func testAscWebhookRemovedSwitch() {
        let on = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeAscWebhookRemoved", "YES"], environment: [:])
        let absent = FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:])
        let off = FakeDataMode(arguments: ["-StackFakeAscWebhookRemoved", "YES"], environment: [:])

        XCTAssertTrue(on.removesAscWebhook)
        XCTAssertFalse(absent.removesAscWebhook)
        XCTAssertFalse(off.removesAscWebhook, "Only with the mode itself")
    }

    func testFirebaseAnalyticsDeniedSwitch() {
        let on = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeFirebaseAnalyticsDenied", "YES"], environment: [:])
        let absent = FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:])
        let off = FakeDataMode(arguments: ["-StackFakeFirebaseAnalyticsDenied", "YES"], environment: [:])

        XCTAssertTrue(on.deniesFirebaseAnalytics)
        XCTAssertFalse(absent.deniesFirebaseAnalytics)
        XCTAssertFalse(off.deniesFirebaseAnalytics, "Only with the mode itself")
    }

    func testLiveActivitiesSwitch() {
        let on = FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeLiveActivities", "YES"], environment: [:])
        let absent = FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:])
        let off = FakeDataMode(arguments: ["-StackFakeLiveActivities", "YES"], environment: [:])

        XCTAssertTrue(on.startsLiveActivities)
        XCTAssertFalse(absent.startsLiveActivities)
        XCTAssertFalse(off.startsLiveActivities, "Only with the mode itself")
    }

    /// The demo activities carry what the push service writes for the fake data's
    /// Running Pipelines run and Ledger Pocket's review.
    @MainActor
    func testDemoLiveActivitiesMatchTheFakeData() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let run = FakeLiveActivityStarter.ciAttributes()
        let runState = FakeLiveActivityStarter.ciState(now: now)
        let review = FakeLiveActivityStarter.reviewAttributes()
        let entry = FakeLiveActivityStarter.reviewHookEntry(now: now)

        XCTAssertEqual(run.displayTitle, "Release #808")
        XCTAssertEqual(run.footerLine, "GitHub · trailhead-ios")
        XCTAssertEqual(run.triggerLine, "push by avery-j on release/3.2")
        XCTAssertEqual(runState.knownStages.map(\.title), ["Build", "Archive and upload", "TestFlight"])
        XCTAssertEqual(runState.knownStages.first(where: \.isHighlighted)?.title, "Archive and upload")
        XCTAssertEqual(runState.statusLineNames(showsStageStrip: true), [])
        XCTAssertEqual(entry.versions[review.versionId], "2.7.0")
        XCTAssertEqual(entry.appName, "Ledger Pocket")
        XCTAssertEqual(review.hookId, entry.hookId)
        XCTAssertEqual(FakeLiveActivityStarter.reviewState(now: now).phase, .inReview)
    }

    /// The in-memory App Store Connect starts empty at each launch: the
    /// stored apps' webhooks come back, and new ids never collide with them.
    @MainActor
    func testRestoredWebhooksAnswerAndNewIdsDoNotCollide() async throws {
        let manager = InMemoryAppStoreWebhookManager()
        let entry = AppStoreHookEntry(hookId: "h", accountId: "a", appId: "app", appName: "App", bundleId: "com.example.app",
                                      iconUrl: nil, webhookId: "wh-1", isEnabled: true, eventTypes: AppStoreWebhookEvents.base,
                                      versions: [:], enabledAt: Date())

        manager.restoreWebhooks(of: [entry])
        manager.restoreWebhooks(of: [entry])
        let deliveries = try await manager.deliveries(webhookId: "wh-1", since: .distantPast)
        let created = try await manager.createWebhook(appId: "app", draft: AppStoreWebhookDraft(
            name: "StackConnect", url: "https://example.com/hook", secret: "s", eventTypes: [], isEnabled: true
        ))

        XCTAssertTrue(deliveries.isEmpty)
        XCTAssertEqual(manager.webhooksByApp["app"]?.count, 2, "Restored once")
        XCTAssertNotEqual(created.id, "wh-1")
    }
}
#endif
