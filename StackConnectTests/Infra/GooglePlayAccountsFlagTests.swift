import XCTest
@testable import StackConnect

/// `FeatureFlag.googlePlayAccounts`: remote precedence (stored / launch
/// argument > Remote Config > default OFF) and the provider policy: the flag
/// gates only NEW Google Play accounts; stored ones always show.
final class GooglePlayAccountsFlagTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private let remoteKey = "google_play_accounts_enabled"

    override func setUp() {
        super.setUp()
        suiteName = "GooglePlayAccountsFlagTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        FeatureFlags.sessionDefaults = [:]
        super.tearDown()
    }

    private func flags(remote: [String: Bool]) -> FeatureFlags {
        FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: remote))
    }

    // MARK: - Definition

    func testFlagDefinition() {
        XCTAssertEqual(FeatureFlag.googlePlayAccounts.rawValue, "featureFlag.googlePlayAccounts")
        XCTAssertFalse(FeatureFlag.googlePlayAccounts.defaultValue)
        XCTAssertEqual(FeatureFlag.googlePlayAccounts.remoteConfigKey, remoteKey)
        XCTAssertEqual(FeatureFlag.googlePlayReleaseWrites.remoteConfigKey, "google_play_release_writes_enabled")
        XCTAssertEqual(FeatureFlag.useRustCoreDebugLogging.remoteConfigKey, "rust_core_debug_logging_enabled")
    }

    // MARK: - Precedence

    func testDefaultsOffWithoutStoredOrRemoteValue() {
        XCTAssertFalse(flags(remote: [:]).isEnabled(.googlePlayAccounts))
    }

    func testRemoteValueTurnsTheFlagOn() {
        XCTAssertTrue(flags(remote: [remoteKey: true]).isEnabled(.googlePlayAccounts))
    }

    func testRemoteFalseKeepsTheFlagOff() {
        XCTAssertFalse(flags(remote: [remoteKey: false]).isEnabled(.googlePlayAccounts))
    }

    func testStoredValueWinsOverRemoteTrue() {
        defaults.set(false, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        XCTAssertFalse(flags(remote: [remoteKey: true]).isEnabled(.googlePlayAccounts))
    }

    func testStoredValueWinsOverRemoteFalse() {
        // A launch argument `-featureFlag.googlePlayAccounts YES` lands here.
        defaults.set(true, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        XCTAssertTrue(flags(remote: [remoteKey: false]).isEnabled(.googlePlayAccounts))
    }

    func testRemoteValueOfAnotherKeyIsIgnored() {
        XCTAssertFalse(flags(remote: ["something_else": true]).isEnabled(.googlePlayAccounts))
    }

    func testRemoteValueOfAnotherFlagNeverAffectsTheOthers() {
        // Only a flag's own `remoteConfigKey` counts: neither another flag's
        // key nor the `UserDefaults` key (rawValue) reaches it.
        let flags = flags(remote: [remoteKey: true, FeatureFlag.googlePlayReleaseWrites.rawValue: true])
        XCTAssertFalse(flags.isEnabled(.googlePlayReleaseWrites))
        XCTAssertFalse(flags.isEnabled(.useRustCoreDebugLogging))
    }

    func testFakeDataSessionDefaultsDoNotTurnTheFlagOn() {
        // The fake data mode only turns `googlePlayReleaseWrites` on.
        FeatureFlags.sessionDefaults = [.googlePlayReleaseWrites: true]
        let flags = flags(remote: [:])
        XCTAssertTrue(flags.isEnabled(.googlePlayReleaseWrites))
        XCTAssertFalse(flags.isEnabled(.googlePlayAccounts))
    }

    func testAppRemoteValuesAreUsedWhenNoneIsInjected() {
        let previous = FeatureFlags.remoteValues
        defer { FeatureFlags.remoteValues = previous }

        FeatureFlags.remoteValues = RemoteFeatureValueSnapshot(values: [remoteKey: true])
        XCTAssertTrue(FeatureFlags(defaults: defaults).isEnabled(.googlePlayAccounts))

        FeatureFlags.remoteValues = nil
        XCTAssertFalse(FeatureFlags(defaults: defaults).isEnabled(.googlePlayAccounts),
                       "Firebase not configured: the default (OFF) applies")
    }

    func testSnapshotReturnsOnlyItsValues() {
        let snapshot = RemoteFeatureValueSnapshot(values: [remoteKey: true])
        XCTAssertEqual(snapshot.boolValue(forKey: remoteKey), true)
        XCTAssertNil(snapshot.boolValue(forKey: "absent"))
    }

    // MARK: - Provider policy

    private let apple = AccountModel(id: "1", name: "a", providerType: .apple)
    private let play = AccountModel(id: "2", name: "p", providerType: .googlePlay)
    private let firebase = AccountModel(id: "3", name: "f", providerType: .firebase)

    func testFlagOffClosesGooglePlayToNewAccountsOnly() {
        let flags = FeatureFlags.googlePlayOff
        XCTAssertEqual(flags.providersForNewAccounts, [.apple, .firebase, .github, .gitlab, .azureDevOps])
        XCTAssertFalse(flags.canAddAccounts(of: .googlePlay))
        XCTAssertTrue(flags.canAddAccounts(of: .apple))
        XCTAssertTrue(flags.canAddAccounts(of: .firebase))
    }

    func testFlagOnOffersEveryProvider() {
        XCTAssertEqual(FeatureFlags.googlePlayOn.providersForNewAccounts,
                       [.apple, .firebase, .googlePlay, .github, .gitlab, .azureDevOps])
    }

    /// Regression: with the flag OFF a stored Google Play account keeps its
    /// store shown (it used to be hidden).
    func testFlagOffShowsGooglePlayWhileAnAccountIsStored() {
        XCTAssertTrue(FeatureFlags.googlePlayOff.showsProvider(.googlePlay, accounts: [apple, play]))
    }

    func testFlagOffWithoutGooglePlayAccountsShowsNoGooglePlay() {
        let flags = FeatureFlags.googlePlayOff
        XCTAssertFalse(flags.showsProvider(.googlePlay, accounts: [apple, firebase]))
        XCTAssertFalse(flags.showsProvider(.googlePlay, accounts: []))
        XCTAssertTrue(flags.showsProvider(.apple, accounts: []), "App Store Connect is always offered")
        XCTAssertTrue(flags.showsProvider(.firebase, accounts: []))
    }

    func testFlagOnShowsGooglePlayWithoutAccounts() {
        XCTAssertTrue(FeatureFlags.googlePlayOn.showsProvider(.googlePlay, accounts: []))
    }

    // MARK: - Surfaces

    func testRootSidebarSectionsFollowTheFlagAndTheStoredAccounts() {
        let codeHosts: [ProviderType] = [.github, .gitlab, .azureDevOps]
        XCTAssertEqual(RootSidebarViewModel.sections(from: [], featureFlags: .googlePlayOff).map(\.provider), [.apple, .firebase] + codeHosts)
        XCTAssertEqual(RootSidebarViewModel.sections(from: [], featureFlags: .googlePlayOn).map(\.provider),
                       [.apple, .googlePlay, .firebase] + codeHosts)

        let withPlay = RootSidebarViewModel.sections(from: [play], featureFlags: .googlePlayOff)
        XCTAssertEqual(withPlay.map(\.provider), [.apple, .googlePlay, .firebase] + codeHosts)
        XCTAssertEqual(withPlay.map(\.canAddAccounts), [true, false, true, true, true, true])
    }

    func testWizardTypeStepOffersGooglePlayOnlyWhileTheFlagIsOn() {
        let off = AccountWizardConfig.make(entry: .chooseKind, featureFlags: .googlePlayOff, isGoogleSignInConfigured: false)
        let on = AccountWizardConfig.make(entry: .chooseKind, featureFlags: .googlePlayOn, isGoogleSignInConfigured: false)

        XCTAssertNil(off.kindConfig(for: .provider(.googlePlay)))
        XCTAssertEqual(off.providerKinds.map(\.kind), [.provider(.apple), .provider(.firebase), .provider(.github), .provider(.gitlab), .provider(.azureDevOps)])
        XCTAssertNotNil(on.kindConfig(for: .provider(.googlePlay)))
        XCTAssertNotNil(off.importKind, "Import stays: it only rejects new Google Play files")
    }

    /// Regression: the Authenticator links codes to every stored account,
    /// Google Play included (it used to skip them while the flag was OFF).
    @MainActor
    func testAuthenticatorLinksStoredGooglePlayAccounts() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(play, id: play.id)
        try await storage.save(apple, id: apple.id)

        let accounts = await StorageAuthenticatorLinkableAccounts(storage: storage).linkableAccounts()

        XCTAssertEqual(Set(accounts.map(\.id)), [apple.id, play.id])
    }

    func testReviewsFilterFollowsTheFlagAndTheStoredAccounts() {
        XCTAssertFalse(AllReviewsFilter.available(featureFlags: .googlePlayOff, accounts: [apple]).contains(.googlePlay))
        XCTAssertTrue(AllReviewsFilter.available(featureFlags: .googlePlayOff, accounts: [apple, play]).contains(.googlePlay))
        XCTAssertEqual(AllReviewsFilter.available(featureFlags: .googlePlayOn, accounts: []), AllReviewsFilter.allCases)
    }
}
