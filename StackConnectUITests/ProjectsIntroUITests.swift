import XCTest

/// The projects intro sheet: shown on the first visit of the projects list
/// (`-StackFakeProjectsIntro YES`: the fake data mode marks it seen
/// otherwise, so the other projects UI tests never meet it), pages with
/// "Continue" and the page dots, closes with Skip or its last button, and
/// is not shown again. Fake data, where "Trailhead"
/// exists (the last page says "Get Started").
final class ProjectsIntroUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    private var sheet: XCUIElement { app.otherElements["projectsIntro.sheet"].firstMatch }
    private var counter: XCUIElement { app.staticTexts["projectsIntro.counter"].firstMatch }
    private var primary: XCUIElement { app.buttons["projectsIntro.next"].firstMatch }
    /// A project row: the projects list (the Projects tab's root has no
    /// Accounts card).
    private var projectRow: XCUIElement { app.buttons.matching(identifier: "projects.row").firstMatch }

    private func launchWithIntro() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-StackFakeProjectsIntro", "YES"])
        app.openProjectsList()
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "The intro sheet on the first visit")
    }

    func testTheIntroPagesThenSkipClosesItForGood() {
        launchWithIntro()
        XCTAssertEqual(counter.label, "1 of 4")
        XCTAssertTrue(app.otherElements["projectsIntro.page.1"].exists, "The first page")
        XCTAssertEqual(primary.label, "Continue")

        primary.tap()
        XCTAssertTrue(counter.waitForLabel("2 of 4"), "Continue moves to the second page")

        app.buttons["projectsIntro.dot.3"].firstMatch.tap()
        XCTAssertTrue(counter.waitForLabel("3 of 4"), "The third dot moves to the third page")
        XCTAssertEqual(primary.label, "Continue", "The third page is not the last")

        app.buttons["projectsIntro.dot.4"].firstMatch.tap()
        XCTAssertTrue(counter.waitForLabel("4 of 4"), "The fourth dot moves to the last page")
        XCTAssertTrue(app.otherElements["projectsIntro.page.4"].exists, "The groups page")
        XCTAssertEqual(primary.label, "Get Started", "Projects exist: the last page only closes")

        app.buttons["projectsIntro.dot.1"].firstMatch.tap()
        XCTAssertTrue(counter.waitForLabel("1 of 4"), "The first dot moves back")

        app.buttons["projectsIntro.skip"].firstMatch.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Skip closes the intro")
        XCTAssertTrue(projectRow.waitForExistence(timeout: 10), "The projects list under it")

        reopenProjectsList()
        XCTAssertTrue(projectRow.waitForExistence(timeout: 15), "The projects list again")
        XCTAssertFalse(sheet.waitForExistence(timeout: 3), "The intro is not shown again")
    }

    func testGetStartedOnTheLastPageClosesTheIntro() {
        launchWithIntro()

        primary.tap()
        XCTAssertTrue(counter.waitForLabel("2 of 4"))
        primary.tap()
        XCTAssertTrue(counter.waitForLabel("3 of 4"))
        XCTAssertEqual(primary.label, "Continue")
        primary.tap()
        XCTAssertTrue(counter.waitForLabel("4 of 4"))
        XCTAssertEqual(primary.label, "Get Started")

        primary.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Get Started closes the intro")
        XCTAssertFalse(app.buttons["projectEditor.save"].exists, "Get Started opens no editor")

        reopenProjectsList()
        XCTAssertFalse(sheet.waitForExistence(timeout: 3), "The intro is not shown again")
    }

    func testTheIntroIsNotShownWithoutTheSwitch() {
        app = .launchedOnFakeDataWithProjects()
        app.openProjectsList()

        XCTAssertTrue(projectRow.waitForExistence(timeout: 15), "The projects list")
        XCTAssertFalse(sheet.waitForExistence(timeout: 3), "The fake data mode marks the intro seen")
    }

    /// The Now tab, then the Projects tab again (the projects list is the
    /// Projects tab's root: no back button).
    private func reopenProjectsList() {
        let bar = app.navigationBars["Projects"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "The projects list's navigation bar")
        let nowTab = app.tabBars.buttons[XCUIApplication.firstTabLabel].firstMatch
        XCTAssertTrue(nowTab.waitForExistence(timeout: 10), "The Now tab")
        nowTab.tap()
        XCTAssertTrue(app.nowAllAppsRow.waitForExistence(timeout: 30), "Now")
        app.openProjectsList()
    }
}

private extension XCUIElement {
    /// Waits until the element's label is `label`.
    func waitForLabel(_ label: String, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "label == %@", label)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
