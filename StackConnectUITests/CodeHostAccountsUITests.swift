import XCTest

/// Code host accounts (flags `githubAccounts`, `gitlabAccounts`,
/// `azureDevOpsAccounts`, plan `projects.md` phase 5a) on fake data: with
/// the GitHub flag ON the accounts list has a Code group and the fake GitHub
/// account lists its repositories; with the flag OFF the wizard's Type step
/// has no GitHub row (and with it ON, it has). On each host's Credentials
/// step, "Copy Link" sits next to the token page link. Repositories can be
/// favorited, archived and unarchived like apps.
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

    // MARK: - Favorite and archive

    /// Like an app list: favoriting a repository (swipe) moves it to the
    /// Favorites section; archiving one (swipe) takes it out of the list and
    /// into "Archived Repositories" (the last row), where unarchiving puts it
    /// back.
    func testRepositoriesCanBeFavoritedArchivedAndUnarchived() {
        app = launch(github: true, empty: false)
        openGitHubRepositories()

        // Favorite.
        let ledger = app.buttons["codeRepository.northwind-labs/ledger-pocket"].firstMatch
        XCTAssertTrue(ledger.waitForExistence(timeout: 15), "The fake repositories are listed")
        XCTAssertFalse(app.staticTexts["Favorites"].firstMatch.exists, "No Favorites section yet")
        ledger.swipeLeft()
        let favorite = swipeAction("Favorite")
        XCTAssertTrue(favorite.waitForExistence(timeout: 5), "The Favorite swipe action")
        favorite.tap()
        XCTAssertTrue(app.staticTexts["Favorites"].firstMatch.waitForExistence(timeout: 5), "The Favorites section")
        XCTAssertLessThan(ledger.frame.minY, app.buttons["codeRepository.northwind-labs/trailhead-ios"].firstMatch.frame.minY,
                          "The favorite moves to the top")

        // Archive.
        let tokens = app.buttons["codeRepository.northwind-labs/design-tokens"].firstMatch
        XCTAssertTrue(tokens.waitForExistence(timeout: 5))
        tokens.swipeLeft()
        let archive = swipeAction("Archive")
        XCTAssertTrue(archive.waitForExistence(timeout: 5), "The Archive swipe action")
        archive.tap()
        XCTAssertTrue(tokens.waitForNonExistence(timeout: 5), "An archived repository leaves the list")

        // The archived screen, from the last row.
        let archivedRow = app.buttons["codeRepositoryList.archivedRepositories"].firstMatch
        var swipes = 0
        while !(archivedRow.exists && archivedRow.isHittable) && swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(archivedRow.waitForExistence(timeout: 5), "The Archived Repositories row")
        XCTAssertTrue(archivedRow.label.contains("Archived Repositories"))
        archivedRow.tap()

        let archived = app.buttons["archivedCodeRepository.northwind-labs/design-tokens"].firstMatch
        XCTAssertTrue(archived.waitForExistence(timeout: 10), "The archived repository is on the archived screen")
        XCTAssertFalse(app.buttons["archivedCodeRepository.northwind-labs/ledger-pocket"].firstMatch.exists, "Only archived ones")

        // Unarchive.
        archived.swipeLeft()
        let unarchive = swipeAction("Unarchive")
        XCTAssertTrue(unarchive.waitForExistence(timeout: 5), "The Unarchive swipe action")
        unarchive.tap()
        XCTAssertTrue(app.staticTexts["No Archived Repositories"].firstMatch.waitForExistence(timeout: 5), "The archived screen is empty")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(tokens.waitForExistence(timeout: 10), "The unarchived repository is back in the list")
        XCTAssertTrue(app.staticTexts["Favorites"].firstMatch.exists, "The favorite stays")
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

    /// Home › Accounts › the fake GitHub account's repositories.
    private func openGitHubRepositories(file: StaticString = #filePath, line: UInt = #line) {
        let accounts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row of Home", file: file, line: line)
        accounts.tap()
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Northwind Labs, Personal Access Token")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "The fake GitHub account", file: file, line: line)
        account.tap()
    }

    /// A row's swipe action button (not a row's inline star, which shares
    /// the "Favorite" label).
    private func swipeAction(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH %@)", label, "codeRepository.")).firstMatch
    }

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
