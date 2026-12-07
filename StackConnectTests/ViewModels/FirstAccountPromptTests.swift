import XCTest
import StackProtocols
@testable import StackConnect

/// The no-accounts call to action (plan `account-connection-conversion.md`
/// §2.5.1, §2.5.7) shared by the Home, the iPad dashboard and Settings ›
/// Accounts: email and password (and the links around it) only while the
/// `appleIdSignIn` flag is ON; with it OFF, the "Add Account" card as before.
/// Also the wizard entry it opens (`AccountWizardEntry.method`).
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

    // MARK: - Prompt

    func testFlagOnLeadsWithEmailAndPassword() {
        let prompt = FirstAccountPrompt(featureFlags: flags(appleIdSignIn: true))

        XCTAssertTrue(prompt.offersEmailAndPassword)
        XCTAssertEqual(prompt.primaryAction, .emailAndPassword)
        XCTAssertEqual(prompt.secondaryActions, [.apiKey, .otherAccount])
        XCTAssertEqual(prompt.title, "Connect App Store Connect in About a Minute")
        XCTAssertEqual(FirstAccountPrompt.title(for: .emailAndPassword), "Use Email and Password")
        XCTAssertEqual(FirstAccountPrompt.title(for: .apiKey), "Use an API Key Instead")
        XCTAssertEqual(FirstAccountPrompt.title(for: .otherAccount), "Firebase and Other Accounts")
    }

    func testFlagOffKeepsTheAddAccountCard() {
        let prompt = FirstAccountPrompt(featureFlags: flags(appleIdSignIn: false))

        XCTAssertFalse(prompt.offersEmailAndPassword)
        XCTAssertEqual(prompt.actions, [.addAccount])
        XCTAssertEqual(prompt.title, "Connect your first account")
        XCTAssertEqual(prompt.message, "Add an App Store Connect or Firebase account to see your apps, releases and reviews.")
        XCTAssertEqual(FirstAccountPrompt.title(for: .addAccount), "Add Account")
    }

    func testFlagOffCopyNeverMentionsEmailAndPassword() {
        let prompt = FirstAccountPrompt(offersEmailAndPassword: false)
        let copy = ([prompt.title, prompt.message] + prompt.actions.map(FirstAccountPrompt.title(for:)))
            .joined(separator: " ").lowercased()

        XCTAssertFalse(copy.contains("email"))
        XCTAssertFalse(copy.contains("password"))
    }

    func testCopyNeverReadsAsSignInWithAppleOrMentionsGooglePlay() {
        for offers in [true, false] {
            let prompt = FirstAccountPrompt(offersEmailAndPassword: offers)
            let copy = ([prompt.title, prompt.message] + prompt.actions.map(FirstAccountPrompt.title(for:)))
                .joined(separator: " ")
            XCTAssertFalse(copy.contains("Sign in with Apple"))
            XCTAssertFalse(copy.contains("Recommended"))
            XCTAssertFalse(copy.contains("Google Play"))
            XCTAssertFalse(copy.contains("Android"))
        }
    }

    // MARK: - Entries

    func testEachActionOpensItsWizardEntry() {
        XCTAssertEqual(FirstAccountAction.addAccount.entry, .chooseKind)
        XCTAssertEqual(FirstAccountAction.emailAndPassword.entry, .method(.provider(.apple), .appleIdSignIn))
        XCTAssertEqual(FirstAccountAction.apiKey.entry, .kind(.provider(.apple)))
        XCTAssertEqual(FirstAccountAction.otherAccount.entry, .chooseKind)
    }

    // MARK: - Wizard config of the email and password entry

    func testEmailAndPasswordEntryStartsOnItsCredentialsWithTheFlagOn() {
        let config = AccountWizardConfig.make(entry: FirstAccountAction.emailAndPassword.entry,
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
        let config = AccountWizardConfig.make(entry: FirstAccountAction.emailAndPassword.entry,
                                              featureFlags: flags(appleIdSignIn: false), isGoogleSignInConfigured: false)
        let state = AccountWizardUiState(config: config)

        XCTAssertNil(config.initialMethod, "Email and password isn't offered")
        XCTAssertFalse(config.startsOnCredentials)
        XCTAssertEqual(state.step, .method)
        XCTAssertEqual(config.initialKind?.methods, [.teamApiKey, .individualApiKey])
    }

    func testApiKeyEntryStartsOnTheMethodStep() {
        for signIn in [true, false] {
            let config = AccountWizardConfig.make(entry: FirstAccountAction.apiKey.entry,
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
