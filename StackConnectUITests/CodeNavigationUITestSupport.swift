import XCTest

/// Shared launch, navigation and waiting of the code navigation UI tests
/// (plan `code-navigation.md`, phase 6): the fake data mode's code host
/// accounts (Northwind Labs on GitHub / GitLab), in English, with the
/// `codeBrowsing` and `codeHostCIWrites` flags as asked.
enum CodeNavigationUITest {

    /// The fake GitHub repository every test opens, and its run ids
    /// (`FakeCodeBrowsingCatalog`: `<externalId>-run-<number>`).
    static let githubRepository = "northwind-labs/trailhead-ios"
    static let githubFailedRun = "810001-run-811"
    static let githubLiveRun = "810001-run-812"
    static let githubDispatchedRun = "810001-run-78"
    static let gitlabRepository = "northwind/mobile/trailhead-android"
    static let gitlabFailedRun = "42001-run-811"

    static let featureBranch = "feature/projects"
    /// The fake repositories' newest tag: a release, "Build & Test" #808
    /// passed on it (`FakeCodeBrowsingCatalog.releaseTag`).
    static let releaseTag = "v2.6.0"
    static let deployBranch = "deploy/qa/amperia"
    static let richCommitTitle = "fix(projects): one column on iPhone"

    /// Launches on fresh fake data with one code host account: GitHub, or
    /// GitLab when `gitlab`, or Azure DevOps when `azureDevOps`. `language`
    /// other than English only for the tests that need a longer copy.
    /// `discovery`, `issues` and `feed` turn on `codeDiscovery`,
    /// `codeIssues` and `codeFeed` (plan `code-repositories-and-feed.md`;
    /// effective only with `codeBrowsing`). `animations: true` opts out of
    /// the UI tests' `-UITestsDisableAnimations YES`, for the tests that read
    /// pixels the system draws through an animation.
    static func launch(codeBrowsing: Bool, ciWrites: Bool = false, discovery: Bool = false, issues: Bool = false,
                       feed: Bool = false, gitlab: Bool = false, azureDevOps: Bool = false,
                       language: String = "en", locale: String = "en_US", animations: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeCodeHosts", gitlab ? "gitlab" : azureDevOps ? "azureDevOps" : "github",
            "-featureFlag.codeBrowsing", codeBrowsing ? "YES" : "NO",
            "-featureFlag.codeHostCIWrites", ciWrites ? "YES" : "NO",
            "-featureFlag.codeDiscovery", discovery ? "YES" : "NO",
            "-featureFlag.codeIssues", issues ? "YES" : "NO",
            "-featureFlag.codeFeed", feed ? "YES" : "NO",
            "-featureFlag.today", "NO",
            "-featureFlag.authenticator", "NO",
            "-featureFlag.appleIdSignIn", "NO",
            "-featureFlag.googlePlayAccounts", "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale
        ]
        if animations {
            app.launchArguments += ["-UITestsDisableAnimations", "NO"]
        }
        app.launchForUITests()
        return app
    }
}

extension XCUIApplication {

    /// The first element of any type with `identifier`.
    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Home › Accounts › the fake code host account › its repository
    /// `path` (the repository home with `codeBrowsing`, the old detail
    /// without). The labels default to English.
    func openCodeRepository(_ path: String, accountsLabel: String = "Accounts", tokenLabel: String = "Personal Access Token",
                            file: StaticString = #filePath, line: UInt = #line) {
        let accounts = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", accountsLabel)).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row of Home", file: file, line: line)
        accounts.tap()
        let account = buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Northwind Labs, \(tokenLabel)")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "The fake code host account", file: file, line: line)
        account.tap()
        let repository = buttons["codeRepository.\(path)"].firstMatch
        XCTAssertTrue(repository.waitForExistence(timeout: 15), "The repository \(path)", file: file, line: line)
        repository.tap()
    }

    /// The repository home › Runs (the menu row).
    func openRuns(file: StaticString = #filePath, line: UInt = #line) {
        let runs = element("codeRepositoryHome.runs")
        XCTAssertTrue(scrollTo(runs), "The Runs row of the repository home", file: file, line: line)
        runs.tap()
        XCTAssertTrue(element("codeRuns.filters").waitForExistence(timeout: 15), "The Runs list", file: file, line: line)
    }

    /// The repository home › Tags (the menu row).
    func openTags(file: StaticString = #filePath, line: UInt = #line) {
        let tags = element("codeRepositoryHome.tags")
        XCTAssertTrue(scrollTo(tags), "The Tags row of the repository home", file: file, line: line)
        tags.tap()
    }

    /// The row of tag `name` in Tags.
    func tagRow(_ name: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "codeTag.row", name)).firstMatch
    }

    /// A filter chip of the Runs list ("All", "Failed", "Running", "Mine").
    func runsFilter(_ title: String) -> XCUIElement {
        let chip = element("codeRuns.filters").buttons[title].firstMatch
        return chip.exists ? chip : buttons[title].firstMatch
    }

    /// The row of run `id` in the Runs list.
    func runRow(_ id: String) -> XCUIElement {
        buttons["codeRuns.run.\(id)"].firstMatch
    }

    /// Swipes up until `element` is on screen and hittable (a few times at
    /// most).
    @discardableResult
    func scrollTo(_ element: XCUIElement, timeout: TimeInterval = 15) -> Bool {
        _ = element.waitForExistence(timeout: timeout)
        for _ in 0..<8 {
            if element.exists, element.isHittable { return true }
            swipeUp()
        }
        return element.exists && element.isHittable
    }

    /// Swipes down until `element` is hittable (back to the top of a list).
    @discardableResult
    func scrollBackTo(_ element: XCUIElement) -> Bool {
        for _ in 0..<8 {
            if element.exists, element.isHittable { return true }
            swipeDown()
        }
        return element.exists && element.isHittable
    }

    /// Pull to refresh on the list at the top of the screen.
    func pullToRefresh() {
        let start = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let end = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// The navigation bar's back button.
    func goBack() {
        navigationBars.buttons.element(boundBy: 0).tap()
    }
}

extension XCTestCase {

    /// Waits until `element`'s label contains `text`.
    func waitForLabel(of element: XCUIElement, containing text: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Pulls to refresh until `element`'s label contains `text` (each pull
    /// waits a few seconds for it): how a fake run moves on (one phase per
    /// read, at most one every 2 s).
    func refresh(_ app: XCUIApplication, until element: XCUIElement, contains text: String, attempts: Int = 12) -> Bool {
        for _ in 0..<attempts {
            if element.exists, element.label.contains(text) { return true }
            app.pullToRefresh()
            if waitForLabel(of: element, containing: text, timeout: 4) { return true }
        }
        return element.label.contains(text)
    }
}
