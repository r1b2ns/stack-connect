import XCTest
@testable import StackConnect

/// Regression tests for the bug "the individual API key tutorial points to
/// Integrations › Individual Keys": individual keys are created on the user's
/// own profile (App Store Connect › Users and Access › your user ›
/// "Individual API Key" › Generate API Key), never under Integrations. Pins
/// the path in the tutorial, the Credentials caption and the 401 message.
@MainActor
final class IndividualApiKeyPathTests: XCTestCase {

    private var suites: [String] = []

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        try await super.tearDown()
    }

    private func text(of steps: [TutorialStep]) -> String {
        steps.map { "\($0.text) \($0.detail ?? "")" }.joined(separator: "\n")
    }

    // MARK: - Tutorial

    func testTheIndividualKeyTutorialGoesThroughTheUsersOwnProfile_bugIndividualKeyPath() {
        let steps = AppStoreConnectKeyTutorial.steps(for: .individual)
        let all = text(of: steps)

        XCTAssertEqual(steps[1].text, "Users and Access › your user")
        XCTAssertTrue(steps[1].detail?.contains("select your own name") == true, steps[1].detail ?? "")
        XCTAssertTrue(steps[2].detail?.contains("Individual API Key section") == true, steps[2].detail ?? "")
        XCTAssertTrue(steps[2].detail?.contains("Generate API Key") == true, steps[2].detail ?? "")
        XCTAssertFalse(all.contains("Integrations"), "Individual keys are not under Integrations:\n\(all)")
        XCTAssertFalse(all.contains("Individual Keys"), "No \"Individual Keys\" page:\n\(all)")
    }

    func testTheTeamKeyTutorialStillGoesThroughIntegrations() {
        let all = text(of: AppStoreConnectKeyTutorial.steps(for: .team))

        XCTAssertTrue(all.contains("Integrations"), all)
        XCTAssertTrue(all.contains("Team Keys"), all)
    }

    // MARK: - Caption and error

    func testTheIndividualKeyCaptionNamesTheProfilePath_bugIndividualKeyPath() {
        let suite = "IndividualApiKeyPathTests.\(UUID().uuidString)"
        suites.append(suite)
        let flags = FeatureFlags(defaults: UserDefaults(suiteName: suite) ?? .standard, remoteValues: StubRemoteFeatureValues())
        var state = AccountWizardUiState(config: AccountWizardConfig.make(
            entry: .kind(.provider(.apple)), featureFlags: flags, isGoogleSignInConfigured: false
        ))
        state.method = .individualApiKey
        state.step = .credentials

        let caption = AccountWizardCopy.caption(for: state)

        XCTAssertEqual(caption, "In App Store Connect › Users and Access › your user › Individual API Key.")
    }

    func testTheRefusedIndividualKeyMessageNamesTheProfilePath_bugIndividualKeyPath() {
        let message = AddAccountViewModel.appleKeyRefusedMessage(for: .individual)

        XCTAssertTrue(message.contains("Users and Access › your user › Individual API Key"), message)
        XCTAssertFalse(message.contains("Individual Keys"), message)
    }
}
