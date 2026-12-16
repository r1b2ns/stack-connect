import XCTest

/// The account repository list's discovery (plan
/// `code-repositories-and-feed.md`, phase 3) on fake data: GitHub's Mine /
/// Watching / Starred chips, the search on the whole host with its order and
/// a result that opens the repository home; GitLab's partial Watching;
/// Azure DevOps without chips or host search; and no chips with
/// `codeDiscovery` OFF.
final class CodeRepositoryListDiscoveryUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testGitHubScopesSearchAndOpeningAResultOfTheHost() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: true)
        openAccount(waitingFor: CodeNavigationUITest.githubRepository)

        let watching = app.buttons["codeRepositoryList.scope.watching"]
        XCTAssertTrue(watching.waitForExistence(timeout: 15), "The Watching chip")
        XCTAssertTrue(waitForLabel(of: watching, containing: "Watching · 3", timeout: 15), "Its count")
        XCTAssertTrue(app.buttons["codeRepositoryList.scope.mine"].label.hasPrefix("Mine · "))
        XCTAssertTrue(app.element("codeRepositoryList.accountSection").exists)
        saveShot("github-mine")

        watching.tap()
        let watched = app.buttons["codeRepository.orbitkit/orbit-ffi"]
        XCTAssertTrue(watched.waitForExistence(timeout: 10), "A watched repository of another owner")
        XCTAssertTrue(watched.label.contains("Watching"), "The eye on the row")
        saveShot("github-watching")

        app.buttons["codeRepositoryList.scope.starred"].tap()
        XCTAssertTrue(app.buttons["codeRepository.orbitkit/orbit-swift"].waitForExistence(timeout: 10), "A starred repository")
        saveShot("github-starred")
        app.buttons["codeRepositoryList.scope.mine"].tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("orbit")

        XCTAssertTrue(app.element("codeRepositoryList.globalSection").waitForExistence(timeout: 10), "The On GitHub section")
        let swift = app.buttons["codeRepositoryList.result.orbitkit/orbit-swift"]
        let ffi = app.buttons["codeRepositoryList.result.orbitkit/orbit-ffi"]
        XCTAssertTrue(swift.waitForExistence(timeout: 10), "A result of the host")
        XCTAssertTrue(ffi.exists)
        XCTAssertTrue(app.element("codeRepositoryList.scopeEmpty").exists, "No repository of the account matches")
        saveShot("github-search")

        app.element("codeRepositoryList.searchSort").tap()
        let mostStars = app.buttons["Most Stars"].firstMatch
        XCTAssertTrue(mostStars.waitForExistence(timeout: 5), "The sort menu")
        mostStars.tap()
        let predicate = NSPredicate { _, _ in ffi.exists && swift.exists && ffi.frame.minY < swift.frame.minY }
        let ordered = expectation(for: predicate, evaluatedWith: nil)
        wait(for: [ordered], timeout: 10)
        saveShot("github-search-most-stars")

        swift.tap()
        XCTAssertTrue(app.navigationBars["orbit-swift"].waitForExistence(timeout: 15), "The repository home of a result outside the account")
    }

    func testGitLabWatchingIsPartial() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: true, gitlab: true)
        openAccount(waitingFor: CodeNavigationUITest.gitlabRepository)

        let watching = app.buttons["codeRepositoryList.scope.watching"]
        XCTAssertTrue(watching.waitForExistence(timeout: 15))
        watching.tap()
        let note = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "GitLab has no list")).firstMatch
        XCTAssertTrue(app.scrollTo(note), "The partial list note")
        saveShot("gitlab-watching")
    }

    func testAzureDevOpsHasNoChipsNorSearchOnTheHost() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: true, azureDevOps: true)
        openAccount(waitingFor: CodePullRequestUITest.azureRepository)

        XCTAssertFalse(app.element("codeRepositoryList.scopes").exists, "No chips on Azure DevOps")
        XCTAssertFalse(app.buttons["codeRepositoryList.scope.mine"].exists)
        saveShot("azure-list")

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Trail")
        XCTAssertTrue(app.buttons["codeRepository.\(CodePullRequestUITest.azureRepository)"].waitForExistence(timeout: 5),
                      "The organization filtered on device")
        XCTAssertFalse(app.element("codeRepositoryList.globalSection").exists, "No search on the host")
        saveShot("azure-search")
    }

    func testWithTheFlagOffThereAreNoChips() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: false)
        openAccount(waitingFor: CodeNavigationUITest.githubRepository)

        XCTAssertFalse(app.element("codeRepositoryList.scopes").exists)
        XCTAssertFalse(app.buttons["codeRepositoryList.scope.watching"].exists)

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("orbit")
        // The on-device filter applied (nothing of the account matches); the
        // host's section would show with it (`showsGlobalSearch`).
        XCTAssertTrue(app.buttons["codeRepository.\(CodeNavigationUITest.githubRepository)"].waitForNonExistence(timeout: 10),
                      "The account's repositories filtered on device")
        XCTAssertFalse(app.element("codeRepositoryList.globalSection").exists, "No search on the host")
        saveShot("flag-off-search")
    }

    // MARK: - Helpers

    /// Home › Accounts › the fake code host account, until `path`'s row shows.
    private func openAccount(waitingFor path: String, file: StaticString = #filePath, line: UInt = #line) {
        let accounts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row of Home", file: file, line: line)
        accounts.tap()
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Northwind Labs, Personal Access Token")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "The fake code host account", file: file, line: line)
        account.tap()
        XCTAssertTrue(app.buttons["codeRepository.\(path)"].waitForExistence(timeout: 15), "The repository \(path)", file: file, line: line)
    }

    /// Attaches a screenshot; also writes it to `STACK_SHOTS_DIR` when set
    /// (`TEST_RUNNER_STACK_SHOTS_DIR` on the xcodebuild command line).
    private func saveShot(_ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["STACK_SHOTS_DIR"], !directory.isEmpty {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try? screenshot.pngRepresentation.write(to: url)
        }
    }
}
