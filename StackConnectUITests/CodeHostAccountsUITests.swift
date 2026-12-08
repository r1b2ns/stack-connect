import XCTest

/// Code host accounts (flags `githubAccounts`, `gitlabAccounts`,
/// `azureDevOpsAccounts`, plan `projects.md` phase 5a) on fake data: with
/// the GitHub flag ON the accounts list has a Code group and the fake GitHub
/// account lists its repositories; with the flag OFF the wizard's Type step
/// has no GitHub row (and with it ON, it has). On each host's Credentials
/// step, "Copy Link" sits next to the token page link.
final class CodeHostAccountsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Accounts list and repositories

    func testGitHubFlagOnShowsTheCodeGroupAndTheFakeRepositories() {
        app = launch(github: true, empty: false)

        let accounts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row of Home")
        accounts.tap()

        let header = app.descendants(matching: .any)["accountGroup.header.code"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 15), "The Code group")

        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Northwind Labs, Personal Access Token")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10), "The fake GitHub account")
        account.tap()

        let repository = app.descendants(matching: .any)["codeRepository.northwind-labs/trailhead-ios"].firstMatch
        XCTAssertTrue(repository.waitForExistence(timeout: 15), "The fake GitHub repositories are listed")
        XCTAssertTrue(app.descendants(matching: .any)["codeRepository.northwind-labs/ledger-pocket"].firstMatch.exists)
    }

    func testGitHubFlagOffShowsNoCodeGroup() {
        app = launch(github: false, empty: false)

        let accounts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row of Home")
        accounts.tap()

        let firebase = app.descendants(matching: .any)["accountGroup.header.firebase"].firstMatch
        XCTAssertTrue(firebase.waitForExistence(timeout: 15), "The list is shown")
        XCTAssertFalse(app.descendants(matching: .any)["accountGroup.header.code"].firstMatch.exists, "No fake code host account")
    }

    // MARK: - Wizard

    func testGitHubIsAbsentFromTheWizardWithTheFlagOff() {
        app = launch(github: false, empty: true)
        openTypeStep()

        XCTAssertTrue(app.buttons["accountWizard.kind.apple"].firstMatch.exists, "The Type step")
        XCTAssertFalse(app.buttons["accountWizard.kind.github"].firstMatch.exists, "No GitHub with the flag OFF")
    }

    func testGitHubIsOfferedByTheWizardWithTheFlagOn() {
        app = launch(github: true, empty: true)
        openTypeStep()

        let github = app.buttons["accountWizard.kind.github"].firstMatch
        if !github.exists { app.swipeUp() }
        XCTAssertTrue(github.waitForExistence(timeout: 5), "GitHub in the Code section")
        XCTAssertFalse(app.buttons["accountWizard.kind.gitlab"].firstMatch.exists, "GitLab has its own flag (OFF)")
        github.tap()

        XCTAssertTrue(app.secureTextFields["codeHost.token"].firstMatch.waitForExistence(timeout: 10), "Straight to the token form")
    }

    // MARK: - Copy the token page link

    func testGitHubCredentialsCopyTheTokenPageLinkWithoutLeavingTheApp() {
        app = launch(github: true, empty: true)
        openTypeStep()
        openCredentials(of: "github")

        let copy = revealCopyTokenPageButton()
        XCTAssertEqual(copy.label, "Copy Link")
        XCTAssertTrue(app.buttons["Create a Token on GitHub"].firstMatch.exists, "The link stays, next to the copy button")

        copy.tap()

        XCTAssertEqual(app.state, .runningForeground, "Copying doesn't open the browser")
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "Still on the Credentials step")
        XCTAssertTrue(app.secureTextFields["codeHost.token"].firstMatch.exists, "Still on the Credentials step")
    }

    func testGitLabCredentialsOfferToCopyTheTokenPageLink() {
        app = launch(github: false, gitlab: true, empty: true)
        openTypeStep()
        openCredentials(of: "gitlab")

        _ = revealCopyTokenPageButton()
        XCTAssertTrue(app.buttons["Create a Token on GitLab"].firstMatch.exists, "The link stays, next to the copy button")
    }

    func testAzureDevOpsCredentialsOfferToCopyTheTokenPageLink() {
        app = launch(github: false, azureDevOps: true, empty: true)
        openTypeStep()
        openCredentials(of: "azureDevOps")

        _ = revealCopyTokenPageButton()
        XCTAssertTrue(app.buttons["Create a Token on Azure DevOps"].firstMatch.exists, "The link stays, next to the copy button")
    }

    // MARK: - Helpers

    private func launch(github: Bool, gitlab: Bool = false, azureDevOps: Bool = false, empty: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.githubAccounts", github ? "YES" : "NO",
            "-featureFlag.gitlabAccounts", gitlab ? "YES" : "NO",
            "-featureFlag.azureDevOpsAccounts", azureDevOps ? "YES" : "NO",
            "-featureFlag.appleIdSignIn", "NO",
            "-featureFlag.googlePlayAccounts", "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        if empty {
            app.launchArguments += ["-StackFakeDataEmpty", "YES"]
        }
        app.launch()
        return app
    }

    /// Empty Home › "Add Account" › the Type step.
    private func openTypeStep(file: StaticString = #filePath, line: UInt = #line) {
        let addAccount = app.firstAccountButton("addAccount")
        XCTAssertTrue(addAccount.waitForExistence(timeout: 20), "The empty Home's Add Account", file: file, line: line)
        addAccount.tap()
        XCTAssertTrue(app.buttons["accountWizard.kind.apple"].firstMatch.waitForExistence(timeout: 10), "The Type step", file: file, line: line)
    }

    /// The Type step › a code host (`github`, `gitlab`, `azureDevOps`) › its
    /// Credentials step (the token form).
    private func openCredentials(of kind: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.buttons["accountWizard.kind.\(kind)"].firstMatch
        if !row.exists { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(kind) in the Code section", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.secureTextFields["codeHost.token"].firstMatch.waitForExistence(timeout: 10), "The token form", file: file, line: line)
    }

    /// "Copy Link", next to the token page link below the bottom button.
    private func revealCopyTokenPageButton(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let copy = app.buttons["externalLink.copy"].firstMatch
        var swipes = 0
        while !(copy.exists && copy.isHittable) && swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "The token page's copy button", file: file, line: line)
        XCTAssertTrue(copy.isHittable, "The copy button can be tapped", file: file, line: line)
        return copy
    }
}
