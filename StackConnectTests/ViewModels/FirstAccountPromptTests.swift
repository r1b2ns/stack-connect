import XCTest
import StackProtocols
@testable import StackConnect

/// The no-accounts call to action shared by the Home, the iPad dashboard and
/// Settings › Accounts: one generic "Connect Your Accounts" card whose only
/// button opens the wizard's Type step, whatever the `appleIdSignIn` flag.
/// Also the wizard's `AccountWizardEntry.method` entry (email and password
/// stays reachable from the wizard itself).
@MainActor
final class FirstAccountPromptTests: XCTestCase {

    private var suites: [String] = []

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        try await super.tearDown()
    }

    private func flags(appleIdSignIn: Bool) -> FeatureFlags {
        let suite = "FirstAccountPromptTests.\(UUID().uuidString)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.set(appleIdSignIn, forKey: FeatureFlag.appleIdSignIn.rawValue)
        defaults.set(false, forKey: FeatureFlag.googleSignIn.rawValue)
        defaults.set(false, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }

    private var copy: String {
        [FirstAccountPrompt.title, FirstAccountPrompt.message, FirstAccountPrompt.buttonTitle].joined(separator: " ")
    }

    // MARK: - Prompt

    func testCopyInvitesToConnectEveryKindOfAccount() {
        XCTAssertEqual(FirstAccountPrompt.title, "Connect Your Accounts")
        XCTAssertEqual(FirstAccountPrompt.message,
                       "Connect app stores, analytics and code repositories to follow releases, reviews and builds in one place.")
        XCTAssertEqual(FirstAccountPrompt.buttonTitle, "Connect an Account")
        XCTAssertEqual(FirstAccountPrompt.systemImage, "person.crop.circle.badge.plus")
    }

    func testButtonOpensTheTypeStep() {
        XCTAssertEqual(FirstAccountPrompt.entry, .chooseKind)
        XCTAssertEqual(FirstAccountPrompt.buttonIdentifier, "firstAccount.addAccount")
    }

    func testTypeStepEntryIsTheSameWhateverTheFlag() {
        for signIn in [true, false] {
            let config = AccountWizardConfig.make(entry: FirstAccountPrompt.entry,
                                                  featureFlags: flags(appleIdSignIn: signIn), isGoogleSignInConfigured: false)
            XCTAssertEqual(AccountWizardUiState(config: config).step, .type, "signIn: \(signIn)")
        }
    }

    func testCopyNeverNamesASignInMethodOrAStoreByName() {
        let lowercased = copy.lowercased()
        for word in ["email", "password", "api key", ".p8", "app store connect", "firebase"] {
            XCTAssertFalse(lowercased.contains(word), word)
        }
        XCTAssertFalse(copy.contains("Sign in with Apple"))
        XCTAssertFalse(copy.contains("Recommended"))
        XCTAssertFalse(copy.contains("Google Play"))
        XCTAssertFalse(copy.contains("Android"))
    }

    // MARK: - Wizard config of the email and password entry (the Method step)

    func testEmailAndPasswordEntryStartsOnItsCredentialsWithTheFlagOn() {
        let config = AccountWizardConfig.make(entry: .method(.provider(.apple), .appleIdSignIn),
                                              featureFlags: flags(appleIdSignIn: true), isGoogleSignInConfigured: false)
        let state = AccountWizardUiState(config: config)

        XCTAssertEqual(config.initialKind?.kind, .provider(.apple))
        XCTAssertEqual(config.initialMethod, .appleIdSignIn)
        XCTAssertTrue(config.startsOnCredentials)
        XCTAssertEqual(state.step, .credentials)
        XCTAssertEqual(state.method, .appleIdSignIn)
        // The Method step stays in the flow, before Credentials: Back reaches it.
        XCTAssertEqual(state.steps, [.method, .credentials, .code, .items, .review])
        XCTAssertFalse(state.steps.contains(.type))
    }

    func testEmailAndPasswordEntryFallsBackToTheMethodStepWithTheFlagOff() {
        let config = AccountWizardConfig.make(entry: .method(.provider(.apple), .appleIdSignIn),
                                              featureFlags: flags(appleIdSignIn: false), isGoogleSignInConfigured: false)
        let state = AccountWizardUiState(config: config)

        XCTAssertNil(config.initialMethod, "Email and password isn't offered")
        XCTAssertFalse(config.startsOnCredentials)
        XCTAssertEqual(state.step, .method)
        XCTAssertEqual(config.initialKind?.methods, [.teamApiKey, .individualApiKey])
    }

    func testApiKeyEntryStartsOnTheMethodStep() {
        for signIn in [true, false] {
            let config = AccountWizardConfig.make(entry: .kind(.provider(.apple)),
                                                  featureFlags: flags(appleIdSignIn: signIn), isGoogleSignInConfigured: false)
            XCTAssertEqual(AccountWizardUiState(config: config).step, .method, "signIn: \(signIn)")
            XCTAssertFalse(config.startsOnCredentials)
        }
    }

    func testMethodEntryIdIsStable() {
        XCTAssertEqual(AccountWizardEntry.method(.provider(.apple), .appleIdSignIn).id, "method.apple.appleIdSignIn")
        XCTAssertFalse(AccountWizardEntry.method(.provider(.apple), .appleIdSignIn).isReconnect)
    }
}
