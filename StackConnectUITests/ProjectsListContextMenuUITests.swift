import XCTest

/// Projects list › press and hold a project: the floating menu offers the
/// same "Move" and "Delete" as the row's swipe actions. Runs on fake data,
/// where "Trailhead" is the only project (and every tip is hidden).
final class ProjectsListContextMenuUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testPressAndHoldOffersMoveAndDelete() {
        let trailhead = openTrailheadMenu()

        let move = app.buttons["projects.menu.move"].firstMatch
        let delete = app.buttons["projects.menu.delete"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5), "The menu's Move")
        XCTAssertTrue(delete.exists, "The menu's Delete")
        XCTAssertEqual(move.label, "Move", "Same label as the swipe action")
        XCTAssertEqual(delete.label, "Delete", "Same label as the swipe action")

        delete.tap()
        let confirm = app.buttons["projects.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete still asks for a confirmation")
        confirm.tap()
        XCTAssertTrue(trailhead.waitForNonExistence(timeout: 10), "Trailhead is deleted after Delete Project")
    }

    func testPressAndHoldMoveOpensTheMoveToGroupSheet() {
        openTrailheadMenu()

        let move = app.buttons["projects.menu.move"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5), "The menu's Move")
        move.tap()

        let cancel = app.buttons["projects.moveToGroup.cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "The Move to Group sheet")
    }

    @discardableResult
    private func openTrailheadMenu() -> XCUIElement {
        app = .launchedOnFakeDataWithProjects()
        app.openProjectsList()

        let trailhead = app.buttons.matching(identifier: "projects.row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 15), "The Trailhead row of the projects list")
        trailhead.press(forDuration: 1.2)
        return trailhead
    }
}
