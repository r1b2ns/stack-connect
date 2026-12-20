import XCTest

/// Code host accounts (plan `projects.md` phase 5a) on fake data: the
/// accounts list has a Code group and the fake GitHub account lists its
/// repositories; the wizard's Type step offers GitHub, GitLab and Azure
/// DevOps. On each host's Credentials step, "Copy Link" sits next to the
/// token page link. Repositories can be favorited, archived and unarchived
/// like apps.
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

    func testTheCodeGroupShowsTheFakeRepositories() {
        app = launch(empty: false)

        app.openAccountsList()

        let header = app.descendants(matching: .any)["accountGroup.header.code"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 15), "The Code group")

        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Northwind Labs, Personal Access Token")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10), "The fake GitHub account")
        account.tap()

        let repository = app.descendants(matching: .any)["codeRepository.northwind-labs/trailhead-ios"].firstMatch
        XCTAssertTrue(repository.waitForExistence(timeout: 15), "The fake GitHub repositories are listed")
        XCTAssertTrue(app.descendants(matching: .any)["codeRepository.northwind-labs/ledger-pocket"].firstMatch.exists)
    }

    // MARK: - Favorite and archive

    /// Like an app list: favoriting a repository (swipe) moves it to the
    /// Favorites section; hiding one (swipe) takes it out of the list and
    /// into "Hidden Repositories" (the last row), where Show puts it back.
    func testRepositoriesCanBeFavoritedArchivedAndUnarchived() {
        app = launch(empty: false)
        openGitHubRepositories()

        // Favorite.
        let ledger = app.buttons["codeRepository.northwind-labs/ledger-pocket"].firstMatch
        XCTAssertTrue(ledger.waitForExistence(timeout: 15), "The fake repositories are listed")
        XCTAssertFalse(app.staticTexts["Pinned"].firstMatch.exists, "No Pinned section yet")
        ledger.swipeLeft()
        let favorite = swipeAction("Pin")
        XCTAssertTrue(favorite.waitForExistence(timeout: 5), "The Pin swipe action")
        favorite.tap()
        XCTAssertTrue(app.staticTexts["Pinned"].firstMatch.waitForExistence(timeout: 5), "The Pinned section")
        XCTAssertLessThan(ledger.frame.minY, app.buttons["codeRepository.northwind-labs/trailhead-ios"].firstMatch.frame.minY,
                          "The favorite moves to the top")

        // Hide.
        let tokens = app.buttons["codeRepository.northwind-labs/design-tokens"].firstMatch
        XCTAssertTrue(tokens.waitForExistence(timeout: 5))
        tokens.swipeLeft()
        let hide = swipeAction("Hide")
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "The Hide swipe action")
        hide.tap()
        XCTAssertTrue(tokens.waitForNonExistence(timeout: 5), "A hidden repository leaves the list")

        // The hidden screen, from the last row.
        let archivedRow = app.buttons["codeRepositoryList.archivedRepositories"].firstMatch
        var swipes = 0
        while !(archivedRow.exists && archivedRow.isHittable) && swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(archivedRow.waitForExistence(timeout: 5), "The Hidden Repositories row")
        XCTAssertTrue(archivedRow.label.contains("Hidden Repositories"))
        archivedRow.tap()

        let archived = app.buttons["archivedCodeRepository.northwind-labs/design-tokens"].firstMatch
        XCTAssertTrue(archived.waitForExistence(timeout: 10), "The hidden repository is on the hidden screen")
        XCTAssertFalse(app.buttons["archivedCodeRepository.northwind-labs/ledger-pocket"].firstMatch.exists, "Only hidden ones")

        // Show.
        archived.swipeLeft()
        let show = swipeAction("Show")
        XCTAssertTrue(show.waitForExistence(timeout: 5), "The Show swipe action")
        show.tap()
        XCTAssertTrue(app.staticTexts["No Hidden Repositories"].firstMatch.waitForExistence(timeout: 5), "The hidden screen is empty")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(tokens.waitForExistence(timeout: 10), "The shown repository is back in the list")
        XCTAssertTrue(app.staticTexts["Pinned"].firstMatch.exists, "The favorite stays")
    }

    // MARK: - Import scope

    /// "Stop Importing" (swipe, confirmed) takes a repository out of the
    /// account's list; "Not Imported Repositories" (under Hidden
    /// Repositories) lists it, and "Import" puts it back.
    func testARepositoryCanStopBeingImportedAndBeImportedAgain() {
        app = launch(empty: false)
        openGitHubRepositories()

        let tokens = app.buttons["codeRepository.northwind-labs/design-tokens"].firstMatch
        XCTAssertTrue(tokens.waitForExistence(timeout: 15), "The fake repositories are listed")
        XCTAssertFalse(app.buttons["codeRepositoryList.notImportedRepositories"].firstMatch.exists,
                       "Every repository is imported: no Not Imported row")

        // Stop importing.
        tokens.swipeLeft()
        let stop = swipeAction("Stop Importing")
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "The Stop Importing swipe action")
        stop.tap()
        let confirm = app.buttons["codeRepositoryList.stopImportingConfirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "The confirmation")
        confirm.tap()
        XCTAssertTrue(tokens.waitForNonExistence(timeout: 10), "It leaves the list")

        // The Not Imported screen, from under Hidden Repositories.
        let notImportedRow = app.buttons["codeRepositoryList.notImportedRepositories"].firstMatch
        var swipes = 0
        while !(notImportedRow.exists && notImportedRow.isHittable) && swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(notImportedRow.waitForExistence(timeout: 5), "The Not Imported Repositories row")
        notImportedRow.tap()

        let row = app.buttons["notImportedCodeRepository.northwind-labs/design-tokens"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "It is listed as not imported")
        XCTAssertFalse(app.buttons["notImportedCodeRepository.northwind-labs/ledger-pocket"].firstMatch.exists, "Only the left-out ones")

        // Import.
        let importButton = app.buttons["notImportedCodeRepository.import.northwind-labs/design-tokens"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 5), "The row's Import button")
        importButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["notImportedCodeRepositories.empty"].firstMatch.waitForExistence(timeout: 10),
                      "Everything is imported again")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(tokens.waitForExistence(timeout: 10), "It is back in the list")
    }

    // MARK: - Wizard

    func testEveryCodeHostIsOfferedByTheWizard() {
        app = launch(empty: true)
        openTypeStep()

        for kind in ["github", "gitlab", "azureDevOps"] {
            XCTAssertTrue(revealKind(kind).exists, "\(kind) in the Code section")
        }
        let github = app.buttons["accountWizard.kind.github"].firstMatch
        if !github.isHittable { app.swipeDown() }
        github.tap()

        XCTAssertTrue(app.secureTextFields["codeHost.token"].firstMatch.waitForExistence(timeout: 10), "Straight to the token form")
    }

    // MARK: - Copy the token page link

    func testGitHubCredentialsCopyTheTokenPageLinkWithoutLeavingTheApp() {
        app = launch(empty: true)
        openTypeStep()
        openCredentials(of: "github")

        let copy = revealCopyTokenPageButton()
        XCTAssertEqual(copy.label, "Copy Link")
        XCTAssertTrue(app.buttons["Create a Token on GitHub"].firstMatch.exists, "The link stays, next to the copy button")

        copy.tap()

        XCTAssertEqual(app.state, .runningForeground, "Copying doesn't open the browser")
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "Still on the Credentials step")
        // The form is a lazy List: with the copy button in view, the token
        // field at the top is scrolled out of the accessibility tree.
        // Scroll back up to it.
        XCTAssertTrue(revealTokenField().waitForExistence(timeout: 5), "Still on the Credentials step")
    }

    func testGitLabCredentialsOfferToCopyTheTokenPageLink() {
        app = launch(empty: true)
        openTypeStep()
        openCredentials(of: "gitlab")

        _ = revealCopyTokenPageButton()
        XCTAssertTrue(app.buttons["Create a Token on GitLab"].firstMatch.exists, "The link stays, next to the copy button")
    }

    func testAzureDevOpsCredentialsOfferToCopyTheTokenPageLink() {
        app = launch(empty: true)
        openTypeStep()
        openCredentials(of: "azureDevOps")

        _ = revealCopyTokenPageButton()
        XCTAssertTrue(app.buttons["Create a Token on Azure DevOps"].firstMatch.exists, "The link stays, next to the copy button")
    }

    // MARK: - Helpers

    /// Now › All apps and accounts › the fake GitHub account's repositories.
    private func openGitHubRepositories(file: StaticString = #filePath, line: UInt = #line) {
        app.openAccountsList(file: file, line: line)
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Northwind Labs, Personal Access Token")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "The fake GitHub account", file: file, line: line)
        account.tap()
    }

    /// A row's swipe action button (not a row's inline pin, which shares
    /// the "Pin" label).
    private func swipeAction(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH %@)", label, "codeRepository.")).firstMatch
    }

    /// Fake data with only the GitHub account seeded (one "Northwind Labs,
    /// Personal Access Token" row), or an empty store.
    private func launch(empty: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeCodeHosts", "github",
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
        app.launchForUITests()
        return app
    }

    /// Empty Now › "Connect an Account" › the Type step.
    private func openTypeStep(file: StaticString = #filePath, line: UInt = #line) {
        let addAccount = app.nowConnectAccountButton
        XCTAssertTrue(addAccount.waitForExistence(timeout: 20), "The empty Now's Connect an Account", file: file, line: line)
        addAccount.tap()
        XCTAssertTrue(app.buttons["accountWizard.kind.apple"].firstMatch.waitForExistence(timeout: 10), "The Type step", file: file, line: line)
    }

    /// The Type step › a code host (`github`, `gitlab`, `azureDevOps`) › its
    /// Credentials step (the token form).
    private func openCredentials(of kind: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = revealKind(kind)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(kind) in the Code section", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.secureTextFields["codeHost.token"].firstMatch.waitForExistence(timeout: 10), "The token form", file: file, line: line)
    }

    /// The Type step's row of `kind`, scrolled into view (the code hosts sit
    /// below the stores).
    private func revealKind(_ kind: String) -> XCUIElement {
        let row = app.buttons["accountWizard.kind.\(kind)"].firstMatch
        var swipes = 0
        while !(row.exists && row.isHittable) && swipes < 3 {
            app.swipeUp()
            swipes += 1
        }
        return row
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

    /// The Credentials step's token field, scrolled back into view (it sits
    /// at the top, above the bottom button and the token help).
    private func revealTokenField() -> XCUIElement {
        let field = app.secureTextFields["codeHost.token"].firstMatch
        var swipes = 0
        while !(field.exists && field.isHittable) && swipes < 6 {
            app.swipeDown()
            swipes += 1
        }
        return field
    }
}
