import XCTest
import StackProtocols
@testable import StackConnect

/// `FeatureFlag.googlePlaySignIn`: a Google-Play-only gate on top of
/// `googleSignIn`. Google Play offers "Sign in with Google" only while BOTH
/// flags are ON and the build has an OAuth client ID; Firebase follows
/// `googleSignIn` alone; the service account key is always offered.
///
/// The flag ONLY hides connecting NEW Google Play accounts with Google:
/// accounts already added with `.googleSignIn` keep their reconnect.
@MainActor
final class GooglePlaySignInFlagTests: XCTestCase {

    private var suites: [String] = []

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        FeatureFlags.sessionDefaults = [:]
        try await super.tearDown()
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "GooglePlaySignInFlagTests.\(UUID().uuidString)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// Google Play visible, `googleSignIn` as given, `googlePlaySignIn` as
    /// given (`nil`: not stored, the compiled default applies).
    private func flags(googleSignIn: Bool = true, googlePlaySignIn: Bool?) -> FeatureFlags {
        let defaults = makeDefaults()
        defaults.set(true, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        defaults.set(false, forKey: FeatureFlag.appleIdSignIn.rawValue)
        defaults.set(googleSignIn, forKey: FeatureFlag.googleSignIn.rawValue)
        if let googlePlaySignIn {
            defaults.set(googlePlaySignIn, forKey: FeatureFlag.googlePlaySignIn.rawValue)
        }
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }

    private func config(_ flags: FeatureFlags, entry: AccountWizardEntry = .chooseKind, configured: Bool = true) -> AccountWizardConfig {
        AccountWizardConfig.make(entry: entry, featureFlags: flags, isGoogleSignInConfigured: configured)
    }

    // MARK: - Definition

    private let remoteKey = "google_play_sign_in_enabled"

    private func flags(remote: [String: Bool], stored: Bool? = nil) -> FeatureFlags {
        let defaults = makeDefaults()
        if let stored {
            defaults.set(stored, forKey: FeatureFlag.googlePlaySignIn.rawValue)
        }
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: remote))
    }

    func testFlagDefinition() {
        XCTAssertEqual(FeatureFlag.googlePlaySignIn.rawValue, "featureFlag.googlePlaySignIn")
        XCTAssertEqual(FeatureFlag.googlePlaySignIn.remoteConfigKey, remoteKey)
        #if DEBUG
        XCTAssertTrue(FeatureFlag.googlePlaySignIn.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.googlePlaySignIn.defaultValue)
        #endif
    }

    // MARK: - Precedence (stored > Remote Config > session default > compiled default)

    func testAbsentValueKeepsTheCompiledDefault() {
        XCTAssertEqual(flags(googlePlaySignIn: nil).isEnabled(.googlePlaySignIn), FeatureFlag.googlePlaySignIn.defaultValue)
        XCTAssertEqual(flags(remote: [:]).isEnabled(.googlePlaySignIn), FeatureFlag.googlePlaySignIn.defaultValue)
    }

    func testStoredValueOverridesTheDefault() {
        // A launch argument `-featureFlag.googlePlaySignIn YES` / `NO` lands here.
        XCTAssertTrue(flags(googlePlaySignIn: true).isEnabled(.googlePlaySignIn))
        XCTAssertFalse(flags(googlePlaySignIn: false).isEnabled(.googlePlaySignIn))
    }

    func testRemoteTrueTurnsTheFlagOn() {
        XCTAssertTrue(flags(remote: [remoteKey: true]).isEnabled(.googlePlaySignIn))
    }

    func testRemoteFalseTurnsTheFlagOff() {
        // In Debug the compiled default is ON: remote `false` still hides it.
        XCTAssertFalse(flags(remote: [remoteKey: false]).isEnabled(.googlePlaySignIn))
    }

    func testStoredValueWinsOverRemote() {
        XCTAssertFalse(flags(remote: [remoteKey: true], stored: false).isEnabled(.googlePlaySignIn))
        XCTAssertTrue(flags(remote: [remoteKey: false], stored: true).isEnabled(.googlePlaySignIn))
    }

    func testRemoteValueWinsOverSessionDefault() {
        FeatureFlags.sessionDefaults = [.googlePlaySignIn: true]
        XCTAssertFalse(flags(remote: [remoteKey: false]).isEnabled(.googlePlaySignIn))
        XCTAssertTrue(flags(remote: [:]).isEnabled(.googlePlaySignIn))
    }

    func testRemoteValueOfAnotherKeyIsIgnored() {
        let other = !FeatureFlag.googlePlaySignIn.defaultValue
        XCTAssertEqual(flags(remote: ["something_else": other, "featureFlag.googlePlaySignIn": other]).isEnabled(.googlePlaySignIn),
                       FeatureFlag.googlePlaySignIn.defaultValue)
    }

    func testRemoteKeyDoesNotAffectOtherFlags() {
        let flags = flags(remote: [remoteKey: !FeatureFlag.googlePlaySignIn.defaultValue])
        XCTAssertEqual(flags.isEnabled(.googleSignIn), FeatureFlag.googleSignIn.defaultValue)
        XCTAssertEqual(flags.isEnabled(.appleIdSignIn), FeatureFlag.appleIdSignIn.defaultValue)
        XCTAssertFalse(flags.isEnabled(.googlePlayAccounts))
    }

    func testLaunchRemoteValuesAreUsedWhenNoneIsInjected() {
        let previous = FeatureFlags.launchRemoteValues
        defer { FeatureFlags.launchRemoteValues = previous }
        let defaults = makeDefaults()

        FeatureFlags.launchRemoteValues = RemoteFeatureValueSnapshot(values: [remoteKey: true])
        XCTAssertTrue(FeatureFlags(defaults: defaults).isEnabled(.googlePlaySignIn))

        FeatureFlags.launchRemoteValues = RemoteFeatureValueSnapshot(values: [remoteKey: false])
        XCTAssertFalse(FeatureFlags(defaults: defaults).isEnabled(.googlePlaySignIn))

        FeatureFlags.launchRemoteValues = nil
        XCTAssertEqual(FeatureFlags(defaults: defaults).isEnabled(.googlePlaySignIn),
                       FeatureFlag.googlePlaySignIn.defaultValue,
                       "Firebase not configured: the compiled default applies")
    }

    func testRemoteValueDrivesTheGooglePlayMethods() {
        func methods(remote: [String: Bool]) -> [AccountWizardMethod]? {
            let defaults = makeDefaults()
            defaults.set(true, forKey: FeatureFlag.googlePlayAccounts.rawValue)
            defaults.set(true, forKey: FeatureFlag.googleSignIn.rawValue)
            let flags = FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: remote))
            return config(flags).kindConfig(for: .provider(.googlePlay))?.methods
        }
        XCTAssertEqual(methods(remote: [remoteKey: true]), [.serviceAccount, .googleSignIn])
        XCTAssertEqual(methods(remote: [remoteKey: false]), [.serviceAccount])
    }

    func testSetEnabledPersists() {
        let defaults = makeDefaults()
        let flags = FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
        flags.setEnabled(false, for: .googlePlaySignIn)
        XCTAssertFalse(flags.isEnabled(.googlePlaySignIn))
        flags.setEnabled(true, for: .googlePlaySignIn)
        XCTAssertTrue(flags.isEnabled(.googlePlaySignIn))
    }

    // MARK: - Policy

    func testPolicyForGooglePlayNeedsBothFlagsAndAClientID() {
        XCTAssertTrue(flags(googleSignIn: true, googlePlaySignIn: true).isGoogleSignInOffered(for: .googlePlay, isConfigured: true))
        XCTAssertFalse(flags(googleSignIn: true, googlePlaySignIn: false).isGoogleSignInOffered(for: .googlePlay, isConfigured: true))
        XCTAssertFalse(flags(googleSignIn: false, googlePlaySignIn: true).isGoogleSignInOffered(for: .googlePlay, isConfigured: true))
        XCTAssertFalse(flags(googleSignIn: true, googlePlaySignIn: true).isGoogleSignInOffered(for: .googlePlay, isConfigured: false))
    }

    func testPolicyForFirebaseIgnoresTheGooglePlayFlag() {
        XCTAssertTrue(flags(googleSignIn: true, googlePlaySignIn: false).isGoogleSignInOffered(for: .firebase, isConfigured: true))
        XCTAssertTrue(flags(googleSignIn: true, googlePlaySignIn: true).isGoogleSignInOffered(for: .firebase, isConfigured: true))
        XCTAssertFalse(flags(googleSignIn: false, googlePlaySignIn: true).isGoogleSignInOffered(for: .firebase, isConfigured: true))
        XCTAssertFalse(flags(googleSignIn: true, googlePlaySignIn: true).isGoogleSignInOffered(for: .firebase, isConfigured: false))
    }

    func testPolicyNeverOffersGoogleForAppStoreConnect() {
        XCTAssertFalse(flags(googleSignIn: true, googlePlaySignIn: true).isGoogleSignInOffered(for: .apple, isConfigured: true))
    }

    // MARK: - Account wizard

    func testGooglePlayOffersOnlyTheServiceAccountWhileOff() {
        let off = config(flags(googlePlaySignIn: false))
        let kind = off.kindConfig(for: .provider(.googlePlay))

        XCTAssertEqual(kind?.methods, [.serviceAccount])
        XCTAssertEqual(kind?.showsMethodStep, false, "One method: no Method step")
        XCTAssertEqual(AccountWizardFlow.steps(entry: off.entry, kind: kind, method: .serviceAccount),
                       [.type, .credentials, .review])
    }

    func testGooglePlayKindEntryStartsOnTheServiceAccountWhileOff() {
        let off = config(flags(googlePlaySignIn: false), entry: .kind(.provider(.googlePlay)))

        XCTAssertEqual(off.initialMethod, .serviceAccount)
        XCTAssertEqual(AccountWizardFlow.steps(entry: off.entry, kind: off.initialKind, method: off.initialMethod),
                       [.credentials, .review])
    }

    func testGooglePlayEntryNamingGoogleFallsBackToTheServiceAccountWhileOff() {
        let off = config(flags(googlePlaySignIn: false), entry: .method(.provider(.googlePlay), .googleSignIn))

        XCTAssertEqual(off.initialMethod, .serviceAccount)
        XCTAssertFalse(off.startsOnCredentials, "Google isn't offered: the entry starts like `.kind`")
    }

    func testGooglePlayOffersBothMethodsWhileOn() {
        let on = config(flags(googlePlaySignIn: true))
        let kind = on.kindConfig(for: .provider(.googlePlay))

        XCTAssertEqual(kind?.methods, [.serviceAccount, .googleSignIn])
        XCTAssertEqual(kind?.showsMethodStep, true)
        XCTAssertEqual(AccountWizardFlow.steps(entry: on.entry, kind: kind, method: .googleSignIn),
                       [.type, .method, .credentials, .items, .review])
    }

    func testGooglePlayStaysServiceAccountOnlyWhenGoogleSignInIsOff() {
        let kind = config(flags(googleSignIn: false, googlePlaySignIn: true)).kindConfig(for: .provider(.googlePlay))
        XCTAssertEqual(kind?.methods, [.serviceAccount])
    }

    func testFirebaseIsUnaffectedByTheGooglePlayFlag() {
        let off = config(flags(googleSignIn: true, googlePlaySignIn: false))
        XCTAssertEqual(off.kindConfig(for: .provider(.firebase))?.methods, [.serviceAccount, .googleSignIn])

        let googleOff = config(flags(googleSignIn: false, googlePlaySignIn: false))
        XCTAssertEqual(googleOff.kindConfig(for: .provider(.firebase))?.methods, [.serviceAccount])
    }

    // MARK: - Connection methods (chooser, guide)

    func testConnectionMethodsOfGooglePlay() {
        XCTAssertEqual(AccountConnectionMethod.available(for: .googlePlay, featureFlags: flags(googlePlaySignIn: false), isGoogleSignInConfigured: true),
                       [.serviceAccount])
        XCTAssertEqual(AccountConnectionMethod.available(for: .googlePlay, featureFlags: flags(googlePlaySignIn: true), isGoogleSignInConfigured: true),
                       [.googleSignIn, .serviceAccount])
        XCTAssertEqual(AccountConnectionMethod.available(for: .googlePlay, featureFlags: flags(googlePlaySignIn: true), isGoogleSignInConfigured: false),
                       [.serviceAccount])
    }

    func testConnectionMethodsOfFirebaseIgnoreTheGooglePlayFlag() {
        XCTAssertEqual(AccountConnectionMethod.available(for: .firebase, featureFlags: flags(googlePlaySignIn: false), isGoogleSignInConfigured: true),
                       [.googleSignIn, .serviceAccount])
    }

    func testGuideMethodsOfTheWizardFollowTheFlag() {
        let off = config(flags(googlePlaySignIn: false)).kindConfig(for: .provider(.googlePlay))
        XCTAssertEqual(off?.methods.compactMap(\.connectionMethod), [.serviceAccount])
    }

    // MARK: - Add Account engine

    private func makeAddAccount(_ provider: ProviderType, flags: FeatureFlags, mode: AddAccountCredentialMode? = nil) -> AddAccountViewModel {
        AddAccountViewModel(
            providerType: provider,
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            googlePlayConnectionFactory: { _ in MockGooglePlayAccountConnection() },
            analytics: MockAnalyticsTracker(),
            featureFlags: flags,
            googleAuth: MockGoogleAuthService(),
            googleResources: MockGoogleResourceListing(),
            credentialMode: mode
        )
    }

    func testAddAccountGooglePlayFallsBackToTheKeyFileWhileOff() {
        for mode: AddAccountCredentialMode? in [nil, .googleSignIn, .keyFile] {
            let sut = makeAddAccount(.googlePlay, flags: flags(googlePlaySignIn: false), mode: mode)

            XCTAssertFalse(sut.uiState.isGoogleSignInAvailable, "mode \(String(describing: mode))")
            XCTAssertEqual(sut.uiState.credentialMode, .keyFile, "mode \(String(describing: mode))")
            XCTAssertFalse(sut.uiState.isGoogleSignInMode)
        }
    }

    func testAddAccountGooglePlayRefusesGoogleWhileOff() async {
        let auth = MockGoogleAuthService()
        let sut = AddAccountViewModel(
            providerType: .googlePlay,
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            googlePlayConnectionFactory: { _ in MockGooglePlayAccountConnection() },
            analytics: MockAnalyticsTracker(),
            featureFlags: flags(googlePlaySignIn: false),
            googleAuth: auth,
            googleResources: MockGoogleResourceListing()
        )

        sut.setCredentialMode(.googleSignIn)
        XCTAssertEqual(sut.uiState.credentialMode, .keyFile)

        await sut.signInWithGoogle()
        XCTAssertEqual(sut.uiState.google.step, .idle, "No sign-in started")
        XCTAssertTrue(auth.signInCalls.isEmpty)
    }

    func testAddAccountGooglePlayOffersGoogleWhileOn() {
        let sut = makeAddAccount(.googlePlay, flags: flags(googlePlaySignIn: true))

        XCTAssertTrue(sut.uiState.isGoogleSignInAvailable)
        XCTAssertEqual(sut.uiState.credentialMode, .googleSignIn)
    }

    func testAddAccountFirebaseKeepsGoogleWhileTheGooglePlayFlagIsOff() {
        let sut = makeAddAccount(.firebase, flags: flags(googleSignIn: true, googlePlaySignIn: false))

        XCTAssertTrue(sut.uiState.isGoogleSignInAvailable)
        XCTAssertEqual(sut.uiState.credentialMode, .googleSignIn)
    }

    // MARK: - Flag OFF: existing accounts keep their reconnect

    private let googlePlaySignInAccount = AccountModel(id: "play.signin", name: "Play", providerType: .googlePlay, authMethod: .googleSignIn)

    func testExistingGoogleSignInAccountStillReconnectsWhileOff() {
        for googleSignIn in [true, false] {
            let off = config(flags(googleSignIn: googleSignIn, googlePlaySignIn: false), entry: .reconnect(googlePlaySignInAccount))

            XCTAssertEqual(off.initialMethod, .googleSignIn, "googleSignIn \(googleSignIn)")
            XCTAssertEqual(off.initialKind?.kind, .provider(.googlePlay))
            XCTAssertEqual(off.initialKind?.methods, [.googleSignIn])
            XCTAssertEqual(AccountWizardFlow.steps(entry: off.entry, kind: off.initialKind, method: off.initialMethod),
                           [.credentials])
        }
    }

    func testExpiredGoogleSignInAccountShowsSignInAgainWhileOff() {
        let keychain = MockKeyStorable()
        keychain.setObject(GooglePlayCredentials(googleLoginId: "user-1"), forKey: "credentials.\(googlePlaySignInAccount.id)")
        let status = AccountStatus(issues: [.signInExpired])

        // The flag is OFF, yet `AccountReconnect` reads the account, never the flags.
        XCTAssertFalse(flags(googlePlaySignIn: false).isGoogleSignInOffered(for: .googlePlay, isConfigured: true))
        XCTAssertEqual(AccountReconnect.method(for: googlePlaySignInAccount, status: status, keychain: keychain), .googleSignIn)
    }

    func testServiceAccountGooglePlayAccountIsNeverOfferedGoogleToReconnect() {
        let serviceAccount = AccountModel(id: "play.sa", name: "SA", providerType: .googlePlay)

        XCTAssertNil(AccountWizardConfig.reconnectMethod(for: serviceAccount))
        XCTAssertNil(AccountWizardConfig.reconnectKind(for: serviceAccount))
        XCTAssertFalse(AccountWizardConfig.canReconnect(serviceAccount))
    }
}
