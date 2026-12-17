import XCTest

/// Projects as a tab of its own (no flag) on fake data: the tab bar is
/// Now | Projects | Authenticator | Settings, and the Projects tab's root is
/// the projects list (no Accounts card, no back button) with its own stack.
final class ProjectsTabUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    private var projectsTabButton: XCUIElement { app.tabBars.buttons["Projects"].firstMatch }
    private var nowTab: XCUIElement { app.tabBars.buttons["Now"].firstMatch }

    private func trailheadRow() -> XCUIElement {
        app.buttons.matching(identifier: "projects.row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
    }

    func testTheTabBarOrderIsNowProjectsAuthenticatorSettings() {
        app = .launchedOnFakeDataWithProjects()

        XCTAssertTrue(projectsTabButton.waitForExistence(timeout: 20), "The Projects tab")
        let labels = app.tabBars.buttons.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(labels, ["Now", "Projects", "Authenticator", "Settings"])
    }

    func testTheProjectsTabRootIsTheListWithoutTheAccountsCard() {
        app = .launchedOnFakeDataWithProjects()
        XCTAssertTrue(projectsTabButton.waitForExistence(timeout: 20))
        projectsTabButton.tap()

        XCTAssertTrue(trailheadRow().waitForExistence(timeout: 15), "The Trailhead row on the tab's root")
        XCTAssertFalse(app.buttons["projects.accounts"].exists, "No Accounts card on the Projects tab")
        let bar = app.navigationBars["Projects"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertFalse(bar.buttons["Back"].exists, "The list is the tab's root: no back button")
    }

    func testAProjectPushesOnTheTabsOwnStack() {
        app = .launchedOnFakeDataWithProjects()
        XCTAssertTrue(projectsTabButton.waitForExistence(timeout: 20))
        projectsTabButton.tap()

        let trailhead = trailheadRow()
        XCTAssertTrue(trailhead.waitForExistence(timeout: 15))
        trailhead.tap()
        XCTAssertTrue(app.navigationBars["Trailhead"].waitForExistence(timeout: 10), "The project detail")

        // Another tab and back: the project is still on the Projects stack.
        nowTab.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "today.allApps").firstMatch
            .waitForExistence(timeout: 10), "Now, unchanged")
        projectsTabButton.tap()
        XCTAssertTrue(app.navigationBars["Trailhead"].waitForExistence(timeout: 10), "The tab keeps its stack")
    }

    func testTheIntroShowsOnTheFirstVisitOfTheTab() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-StackFakeProjectsIntro", "YES"])
        XCTAssertTrue(projectsTabButton.waitForExistence(timeout: 20))
        projectsTabButton.tap()

        let sheet = app.otherElements["projectsIntro.sheet"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "The intro sheet on the first visit of the tab")
        app.buttons["projectsIntro.skip"].firstMatch.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    func testCreateProjectOpensFromTheTab() {
        app = .launchedOnFakeDataWithProjects()
        XCTAssertTrue(projectsTabButton.waitForExistence(timeout: 20))
        projectsTabButton.tap()
        XCTAssertTrue(trailheadRow().waitForExistence(timeout: 15))

        app.navigationBars["Projects"].buttons.element(boundBy: app.navigationBars["Projects"].buttons.count - 1).tap()
        let newProject = app.buttons["projects.newProject"].firstMatch
        XCTAssertTrue(newProject.waitForExistence(timeout: 5), "The + menu's New Project")
        newProject.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS %@", "Project")).firstMatch
            .waitForExistence(timeout: 10), "The project editor")
    }
}
