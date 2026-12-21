import XCTest
@testable import StackConnect

/// Project rule: every feature flag is readable from Firebase Remote Config
/// (`FeatureFlag.remoteConfigKey`), with the usual precedence: stored value /
/// launch argument > Remote Config > session default > compiled-in default.
/// Pins the keys of the flags that used to be local only.
final class FeatureFlagRemoteKeysTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    /// The flags that gained a Remote Config key, with their parameter.
    private let formerlyLocalOnly: [(FeatureFlag, String)] = [
        (.useRustCoreDebugLogging, "rust_core_debug_logging_enabled"),
        (.googlePlayReleaseWrites, "google_play_release_writes_enabled"),
        (.googleSignIn, "google_sign_in_enabled"),
        (.networkAudit, "network_audit_enabled"),
    ]

    override func setUp() {
        super.setUp()
        suiteName = "FeatureFlagRemoteKeysTests.\(UUID().uuidString)"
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

    // MARK: - Keys

    func testEveryFlagHasARemoteConfigKey() {
        for flag in FeatureFlag.allCases {
            XCTAssertNotNil(flag.remoteConfigKey, "\(flag) must be readable from Remote Config")
        }
    }

    func testRemoteConfigKeysAreUniqueSnakeCaseAndEndInEnabled() {
        let keys = FeatureFlag.allCases.compactMap(\.remoteConfigKey)
        XCTAssertEqual(Set(keys).count, keys.count, "two flags share a Remote Config key")
        for key in keys {
            XCTAssertTrue(key.hasSuffix("_enabled"), key)
            XCTAssertNil(key.range(of: "[^a-z_]", options: .regularExpression), key)
        }
    }

    func testFormerlyLocalOnlyFlagsHaveTheirKeys() {
        for (flag, key) in formerlyLocalOnly {
            XCTAssertEqual(flag.remoteConfigKey, key, "\(flag)")
        }
    }

    func testCompiledInDefaultsAreUnchanged() {
        XCTAssertFalse(FeatureFlag.useRustCoreDebugLogging.defaultValue)
        XCTAssertFalse(FeatureFlag.googlePlayReleaseWrites.defaultValue)
        XCTAssertTrue(FeatureFlag.googleSignIn.defaultValue)
        XCTAssertTrue(FeatureFlag.networkAudit.defaultValue)
    }

    // MARK: - Precedence

    func testWithoutRemoteValueTheDefaultApplies() {
        let flags = flags(remote: [:])
        for (flag, _) in formerlyLocalOnly {
            XCTAssertEqual(flags.isEnabled(flag), flag.defaultValue, "\(flag)")
        }
    }

    func testRemoteValueOverridesTheDefault() {
        for (flag, key) in formerlyLocalOnly {
            let value = !flag.defaultValue
            XCTAssertEqual(flags(remote: [key: value]).isEnabled(flag), value, "\(flag)")
        }
    }

    func testStoredValueWinsOverRemote() {
        for (flag, key) in formerlyLocalOnly {
            let stored = flag.defaultValue
            defaults.set(stored, forKey: flag.rawValue)
            XCTAssertEqual(flags(remote: [key: !stored]).isEnabled(flag), stored, "\(flag)")
        }
    }

    func testRemoteValueWinsOverTheSessionDefault() {
        // The DEBUG fake data mode turns release writes on for the session.
        FeatureFlags.sessionDefaults = [.googlePlayReleaseWrites: true]
        XCTAssertTrue(flags(remote: [:]).isEnabled(.googlePlayReleaseWrites))
        XCTAssertFalse(flags(remote: ["google_play_release_writes_enabled": false]).isEnabled(.googlePlayReleaseWrites))
    }

    func testRemoteFalseWithdrawsGoogleSignInForEveryProvider() {
        let flags = flags(remote: ["google_sign_in_enabled": false])
        XCTAssertFalse(flags.isGoogleSignInOffered(for: .firebase, isConfigured: true))
        XCTAssertFalse(flags.isGoogleSignInOffered(for: .googlePlay, isConfigured: true))
    }

    @MainActor
    func testRemoteFalseHidesTheNetworkAuditSettingsRow() {
        let viewModel = SettingsViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: flags(remote: ["network_audit_enabled": false])
        )
        XCTAssertFalse(viewModel.uiState.showsNetworkAudit)
    }
}
