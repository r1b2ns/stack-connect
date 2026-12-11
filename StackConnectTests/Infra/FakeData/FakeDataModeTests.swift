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
        XCTAssertFalse(kinds.contains { $0.isProjectOnly })
        XCTAssertEqual(Set(kinds), Set(HomeWidgetKind.allCases.filter { !$0.isProjectOnly }), "Every Home widget")
    }

    func testTheCodeHostFlagsAreOnInFakeModeButNotOnAnEmptyStore() {
        let codeHostFlags: [FeatureFlag] = [.githubAccounts, .gitlabAccounts, .azureDevOpsAccounts]
        let seeded = FakeDataBootstrap.sessionDefaults(for: FakeDataMode(arguments: ["-StackFakeData", "YES"], environment: [:]))
        let empty = FakeDataBootstrap.sessionDefaults(
            for: FakeDataMode(arguments: ["-StackFakeData", "YES", "-StackFakeDataEmpty", "YES"], environment: [:])
        )

        for flag in codeHostFlags {
            XCTAssertEqual(seeded[flag], true, "\(flag)")
            XCTAssertNil(empty[flag], "\(flag)")
        }
        XCTAssertEqual(seeded[.googlePlayReleaseWrites], true)
        XCTAssertEqual(empty[.googlePlayReleaseWrites], true)
        XCTAssertNil(seeded[.googlePlayAccounts], "Google Play stays out (App Review 2.3.10)")
    }
}
#endif
