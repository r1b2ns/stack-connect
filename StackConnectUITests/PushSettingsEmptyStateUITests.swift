import XCTest

/// Settings › Push › a store or code host without any account (flag
/// `ciLiveActivity`): the screen is one empty state (the store's tile, "No …
/// Account", why to connect one) with "Connect … Account", which opens the
/// account wizard straight on that provider (no Type step). App Store
/// Connect's email and password stays behind `appleIdSignIn`, as everywhere
/// in the wizard.
final class PushSettingsEmptyStateUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testGooglePlayOpensTheWizardOnGooglePlay() {
        app = launch()
        openPushSettings("pushSettings.googlePlay")

        assertEmptyState(provider: "googlePlay", title: "No Google Play Account",
                         message: "Connect a Google Play account to get its revenue alerts here.",
                         button: "Connect Google Play Account")
        tapConnect(provider: "googlePlay")

        XCTAssertTrue(app.buttons["stackKeyFileInput.import"].firstMatch.waitForExistence(timeout: 10),
                      "Straight to the Google Play service account key form")
        XCTAssertFalse(app.buttons["accountWizard.kind.apple"].exists, "No Type step")
    }

    func testAppStoreConnectOpensTheWizardOnAppStoreConnectWithTheFlagOff() {
        app = launch(appleIdSignIn: false)
        openPushSettings("pushSettings.appStoreConnect")

        assertEmptyState(provider: "apple", title: "No App Store Connect Account",
                         message: "Connect an App Store Connect account to get its alerts here.",
                         button: "Connect App Store Connect Account")
        tapConnect(provider: "apple")

        XCTAssertTrue(app.methodCard("teamApiKey").waitForExistence(timeout: 10), "App Store Connect's Method step")
        XCTAssertFalse(app.methodCard("appleIdSignIn").exists, "No email and password while appleIdSignIn is OFF")
        XCTAssertFalse(app.buttons["accountWizard.kind.apple"].exists, "No Type step")
    }

    func testAppStoreConnectOffersEmailAndPasswordOnlyWithTheFlagOn() {
        app = launch(appleIdSignIn: true)
        openPushSettings("pushSettings.appStoreConnect")
        tapConnect(provider: "apple")

        XCTAssertTrue(app.methodCard("appleIdSignIn").waitForExistence(timeout: 10), "Email and password, as the wizard offers it")
        XCTAssertTrue(app.methodCard("teamApiKey").exists)
    }

    func testGitHubHidesTheSearchAndOpensTheWizardOnGitHub() {
        app = launch()
        openPushSettings("pushSettings.github")

        assertEmptyState(provider: "github", title: "No GitHub Account",
                         message: "Connect a GitHub account to follow its CI runs here.",
                         button: "Connect GitHub Account")
        XCTAssertFalse(app.searchFields.firstMatch.exists, "No search without an account")
        tapConnect(provider: "github")

        XCTAssertTrue(app.secureTextFields["codeHost.token"].firstMatch.waitForExistence(timeout: 10), "Straight to GitHub's token form")
        XCTAssertFalse(app.buttons["accountWizard.kind.apple"].exists, "No Type step")
    }

    /// The Azure DevOps row shows without any Azure DevOps account.
    func testAzureDevOpsShowsWithoutAnAccountAndOpensTheWizardOnAzureDevOps() {
        app = launch()
        openPushSettings("pushSettings.azureDevOps")

        assertEmptyState(provider: "azureDevOps", title: "No Azure DevOps Account",
                         message: "Connect an Azure DevOps account to follow its CI runs here.",
                         button: "Connect Azure DevOps Account")
        tapConnect(provider: "azureDevOps")

        XCTAssertTrue(app.secureTextFields["codeHost.token"].firstMatch.waitForExistence(timeout: 10), "Straight to Azure DevOps' token form")
        XCTAssertFalse(app.buttons["accountWizard.kind.apple"].exists, "No Type step")
    }

    // MARK: - Helpers

    private func launch(appleIdSignIn: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeDataEmpty", "YES",
            "-featureFlag.ciLiveActivity", "YES",
            "-featureFlag.googlePlayAccounts", "YES",
            "-featureFlag.appleIdSignIn", appleIdSignIn ? "YES" : "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.googlePlaySignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launch()
        return app
    }

    /// Settings tab › Push › the row `identifier`.
    private func openPushSettings(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let settingsTab = app.tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The Settings tab", file: file, line: line)
        settingsTab.tap()

        let push = app.buttons["settings.push"].firstMatch
        XCTAssertTrue(push.waitForExistence(timeout: 10), "Settings › Push", file: file, line: line)
        push.tap()

        let row = app.buttons[identifier].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The \(identifier) row", file: file, line: line)
        row.tap()
    }

    private func assertEmptyState(provider: String, title: String, message: String, button: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let state = app.descendants(matching: .any)["pushSettings.emptyState.\(provider)"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 15), "The empty state", file: file, line: line)
        XCTAssertTrue(app.staticTexts[title].exists, "Its title", file: file, line: line)
        XCTAssertTrue(app.staticTexts[message].exists, "Its explanation", file: file, line: line)
        XCTAssertEqual(app.buttons["pushSettings.emptyState.connect.\(provider)"].firstMatch.label, button, file: file, line: line)
    }

    private func tapConnect(provider: String, file: StaticString = #filePath, line: UInt = #line) {
        let connect = app.buttons["pushSettings.emptyState.connect.\(provider)"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 15), "Connect … Account", file: file, line: line)
        connect.tap()
    }
}
