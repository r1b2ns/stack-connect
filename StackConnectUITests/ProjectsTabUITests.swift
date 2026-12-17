import XCTest

/// Projects as a tab of its own (flags `projects` + `projectsTab`) on fake
/// data: the tab bar is Apps | Projects | Authenticator | Settings, the Home
/// shows the Accounts card instead of the Projects card, and the Projects
/// tab's root is the projects list (no Accounts card, no back button) with
/// its own stack.
final class ProjectsTabUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    private var projectsTab: XCUIElement { app.tabBars.buttons["Projects"].firstMatch }
    private var appsTab: XCUIElement { app.tabBars.buttons["Apps"].firstMatch }

    private func trailheadRow() -> XCUIElement {
        app.buttons.matching(identifier: "projects.row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
    }

    // MARK: - Flag OFF

    func testWithoutTheFlagThereIsNoProjectsTab() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-featureFlag.projectsTab", "NO"])

        XCTAssertTrue(app.buttons["home.projects"].firstMatch.waitForExistence(timeout: 20), "The Projects card of Home")
        XCTAssertFalse(projectsTab.exists, "No Projects tab with the flag OFF")
        XCTAssertFalse(app.buttons["home.accounts"].exists, "The Accounts card lives in the projects list")
    }

    // MARK: - Flag ON

    func testTheTabBarOrderIsAppsProjectsAuthenticatorSettings() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-featureFlag.projectsTab", "YES"])

        XCTAssertTrue(projectsTab.waitForExistence(timeout: 20), "The Projects tab")
        let labels = app.tabBars.buttons.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(labels, ["Apps", "Projects", "Authenticator", "Settings"])
    }

    func testTheHomeShowsTheAccountsCardInsteadOfTheProjectsCard() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-featureFlag.projectsTab", "YES"])

        XCTAssertTrue(app.buttons["home.accounts"].firstMatch.waitForExistence(timeout: 20), "The Accounts card is back on the Home")
        XCTAssertFalse(app.buttons["home.projects"].exists, "The tab replaces the Projects card")
    }

    func testTheProjectsTabRootIsTheListWithoutTheAccountsCard() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-featureFlag.projectsTab", "YES"])
        XCTAssertTrue(projectsTab.waitForExistence(timeout: 20))
        projectsTab.tap()

        XCTAssertTrue(trailheadRow().waitForExistence(timeout: 15), "The Trailhead row on the tab's root")
        XCTAssertFalse(app.buttons["projects.accounts"].exists, "No Accounts card on the Projects tab")
        let bar = app.navigationBars["Projects"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertFalse(bar.buttons["Back"].exists, "The list is the tab's root: no back button")
    }

    func testAProjectPushesOnTheTabsOwnStack() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-featureFlag.projectsTab", "YES"])
        XCTAssertTrue(projectsTab.waitForExistence(timeout: 20))
        projectsTab.tap()

        let trailhead = trailheadRow()
        XCTAssertTrue(trailhead.waitForExistence(timeout: 15))
        trailhead.tap()
        XCTAssertTrue(app.navigationBars["Trailhead"].waitForExistence(timeout: 10), "The project detail")

        // Another tab and back: the project is still on the Projects stack.
        appsTab.tap()
        XCTAssertTrue(app.buttons["home.accounts"].firstMatch.waitForExistence(timeout: 10), "The Home, unchanged")
        projectsTab.tap()
        XCTAssertTrue(app.navigationBars["Trailhead"].waitForExistence(timeout: 10), "The tab keeps its stack")
    }

    func testTheIntroShowsOnTheFirstVisitOfTheTab() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-featureFlag.projectsTab", "YES", "-StackFakeProjectsIntro", "YES"])
        XCTAssertTrue(projectsTab.waitForExistence(timeout: 20))
        projectsTab.tap()

        let sheet = app.otherElements["projectsIntro.sheet"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "The intro sheet on the first visit of the tab")
        app.buttons["projectsIntro.skip"].firstMatch.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    func testCreateProjectOpensFromTheTab() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-featureFlag.projectsTab", "YES"])
        XCTAssertTrue(projectsTab.waitForExistence(timeout: 20))
        projectsTab.tap()
        XCTAssertTrue(trailheadRow().waitForExistence(timeout: 15))

        app.navigationBars["Projects"].buttons.element(boundBy: app.navigationBars["Projects"].buttons.count - 1).tap()
        let newProject = app.buttons["projects.newProject"].firstMatch
        XCTAssertTrue(newProject.waitForExistence(timeout: 5), "The + menu's New Project")
        newProject.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", "Project")).firstMatch
            .waitForExistence(timeout: 10), "The project editor")
    }
}
