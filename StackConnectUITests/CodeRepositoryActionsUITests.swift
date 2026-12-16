import XCTest

/// The repository home's actions (plan `code-repositories-and-feed.md`,
/// phase 4) on fake data with `codeBrowsing` and `codeDiscovery` ON: star /
/// unstar (the header count follows), watch with its note, the fork sheet to
/// "Open Fork", Azure DevOps with only Fork, GitLab's read-only token
/// ("This Token Only Reads"), and no action row with `codeDiscovery` OFF.
final class CodeRepositoryActionsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - GitHub

    func testGitHubStarUnstarAndWatch() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        let star = app.buttons["codeRepositoryHome.star"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 15), "The Star button")
        let stars = app.element("codeRepositoryHome.stars")
        XCTAssertTrue(waitForLabel(of: star, containing: "Starred", timeout: 10), star.label)
        XCTAssertTrue(stars.label.contains("128"), stars.label)
        XCTAssertTrue(app.buttons["codeRepositoryHome.watch"].exists)
        XCTAssertTrue(app.buttons["codeRepositoryHome.fork"].exists)
        XCTAssertFalse(app.buttons["codeRepositoryHome.project"].exists, "Project needs the projects flag")
        attachScreenshot("github-home-actions")

        // Unstar, then star again: the header count follows.
        star.tap()
        XCTAssertTrue(waitForLabel(of: star, containing: "Star", timeout: 5))
        XCTAssertFalse(star.label.contains("Starred"), star.label)
        XCTAssertTrue(waitForLabel(of: stars, containing: "127", timeout: 5), stars.label)
        attachScreenshot("github-unstarred")
        star.tap()
        XCTAssertTrue(waitForLabel(of: star, containing: "Starred", timeout: 5))
        XCTAssertTrue(waitForLabel(of: stars, containing: "128", timeout: 5), stars.label)

        // Watching shows what it changes; stop, then watch again.
        let watch = app.buttons["codeRepositoryHome.watch"].firstMatch
        let note = app.element("codeRepositoryHome.watchNote")
        XCTAssertTrue(waitForLabel(of: watch, containing: "Watching", timeout: 5), watch.label)
        XCTAssertTrue(note.exists, "The watch note")
        watch.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5), "No note once not watching")
        XCTAssertFalse(watch.label.contains("Watching"), watch.label)
        attachScreenshot("github-not-watching")
        watch.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5), "The note again")
        attachScreenshot("github-watching-note")
    }

    func testGitHubForkFlowToOpenFork() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        let fork = app.buttons["codeRepositoryHome.fork"].firstMatch
        XCTAssertTrue(fork.waitForExistence(timeout: 15), "The Fork button")
        fork.tap()

        // Your own account is disabled for your own repository; the first
        // organization is picked.
        let own = app.buttons["codeFork.destination.northwind-labs"].firstMatch
        XCTAssertTrue(own.waitForExistence(timeout: 10), "The account row")
        XCTAssertFalse(own.isEnabled, "Your own account can't take the fork")
        let organization = app.buttons["codeFork.destination.trailhead-oss"].firstMatch
        XCTAssertTrue(organization.exists)
        XCTAssertTrue(organization.isSelected, "The first organization is picked")
        XCTAssertTrue(app.textFields["codeFork.name"].exists, "The name")
        XCTAssertTrue(app.switches["codeFork.defaultBranchOnly"].exists, "Default Branch Only")
        XCTAssertTrue(app.element("codeFork.note").exists, "Why the account is disabled")
        attachScreenshot("github-fork-form")

        app.buttons["codeFork.create"].firstMatch.tap()
        XCTAssertTrue(app.element("codeFork.creating").waitForExistence(timeout: 5), "Creating Fork…")
        attachScreenshot("github-fork-creating")
        let open = app.buttons["codeFork.doneButton"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 20), "Fork Created")
        XCTAssertTrue(app.staticTexts["trailhead-oss/trailhead-ios"].exists, "The fork's path")
        attachScreenshot("github-fork-created")
        open.tap()

        // The fork's home.
        let header = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "trailhead-oss/trailhead-ios")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 15), "The fork's home")
        XCTAssertTrue(app.element("codeRepositoryHome.branch").waitForExistence(timeout: 10))
        attachScreenshot("github-fork-home")
    }

    // MARK: - Layout (regression)

    /// Regression: the action row was the last cell of the inset-grouped
    /// header section, whose large corner clip cut the outer bottom corners
    /// of Star and Watch (most visible when not watching, with no note
    /// under the row). The row now lives in the section footer: no button
    /// may sit inside a list cell, and the row still spans the cards' width.
    func testActionRowIsNotClippedByTheHeaderCell() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        let star = app.buttons["codeRepositoryHome.star"].firstMatch
        let watch = app.buttons["codeRepositoryHome.watch"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 15), "The Star button")
        XCTAssertTrue(watch.exists, "The Watch button")

        // The clipping case: not watching, so the buttons end the section.
        if waitForLabel(of: watch, containing: "Watching", timeout: 5) {
            watch.tap()
            XCTAssertTrue(app.element("codeRepositoryHome.watchNote").waitForNonExistence(timeout: 5))
        }

        for identifier in ["codeRepositoryHome.star", "codeRepositoryHome.fork", "codeRepositoryHome.watch"] {
            XCTAssertEqual(app.cells.containing(.button, identifier: identifier).count, 0,
                           "\(identifier) must not be inside a (clipped) list cell")
        }

        let card = app.cells.containing(.button, identifier: "codeRepositoryHome.branch").firstMatch
        XCTAssertTrue(card.exists, "The branch card")
        XCTAssertEqual(star.frame.minX, card.frame.minX, accuracy: 2, "Star aligns with the cards' leading edge")
        XCTAssertEqual(watch.frame.maxX, card.frame.maxX, accuracy: 2, "Watch aligns with the cards' trailing edge")
        attachScreenshot("github-actions-not-clipped")
    }

    // MARK: - Azure DevOps

    func testAzureDevOpsOffersOnlyFork() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: true, azureDevOps: true)
        app.openCodeRepository(CodePullRequestUITest.azureRepository)

        let fork = app.buttons["codeRepositoryHome.fork"].firstMatch
        XCTAssertTrue(fork.waitForExistence(timeout: 15), "Fork on Azure DevOps")
        XCTAssertFalse(app.buttons["codeRepositoryHome.star"].exists, "No stars on Azure DevOps")
        XCTAssertFalse(app.buttons["codeRepositoryHome.watch"].exists, "No watching on Azure DevOps")
        attachScreenshot("azure-home-actions")

        fork.tap()
        let source = app.buttons["codeFork.destination.Mobile"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10), "The repository's project")
        XCTAssertTrue(source.isSelected)
        XCTAssertFalse(app.switches["codeFork.defaultBranchOnly"].exists, "Azure DevOps copies every branch")
        XCTAssertEqual(app.textFields["codeFork.name"].value as? String, "Trailhead-fork", "Another name in the same project")
        attachScreenshot("azure-fork-form")
        app.buttons["codeFork.cancel"].firstMatch.tap()
        XCTAssertTrue(fork.waitForExistence(timeout: 5))
    }

    // MARK: - GitLab (read-only token)

    func testGitLabReadOnlyTokenOpensTheUpdateTokenSheet() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: true, gitlab: true)
        app.openCodeRepository(CodeNavigationUITest.gitlabRepository)

        let star = app.buttons["codeRepositoryHome.star"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 15), "The Star button")
        star.tap()

        XCTAssertTrue(app.staticTexts["This Token Only Reads"].firstMatch.waitForExistence(timeout: 10), "The read-only sheet")
        let updateToken = app.buttons["permissionNeeded.primary"].firstMatch
        XCTAssertTrue(updateToken.waitForExistence(timeout: 5), "Update Token")
        attachScreenshot("gitlab-read-only")
        app.buttons["permissionNeeded.secondary"].firstMatch.tap()

        XCTAssertTrue(star.waitForExistence(timeout: 5))
        XCTAssertFalse(star.label.contains("Starred"), "Rolled back: \(star.label)")
    }

    // MARK: - Flag OFF

    func testNoActionRowWithDiscoveryOff() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: false)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        XCTAssertTrue(app.element("codeRepositoryHome.branch").waitForExistence(timeout: 15), "The home")
        XCTAssertFalse(app.buttons["codeRepositoryHome.star"].exists)
        XCTAssertFalse(app.buttons["codeRepositoryHome.watch"].exists)
        XCTAssertFalse(app.buttons["codeRepositoryHome.fork"].exists)
        XCTAssertFalse(app.element("codeRepositoryHome.actions").exists)
    }

    // MARK: - Helpers

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
