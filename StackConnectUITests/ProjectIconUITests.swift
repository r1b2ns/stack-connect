import XCTest

/// The project editor's "Project Icon" sheet: picking a symbol, then the
/// icon of one of the project's apps, each applied with OK and shown on the
/// editor's preview. Fake data with flag `projects` ON: Trailhead links the
/// Trailhead App Store app (with its icon).
final class ProjectIconUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    private var editorIcon: XCUIElement { app.buttons["projectEditor.icon"].firstMatch }

    /// Projects › Trailhead › ⋯ › Edit.
    private func openTrailheadEditor() {
        app = .launchedOnFakeDataWithProjects(extraArguments: ["-featureFlag.projectsTab", "NO"])
        app.openProjectsList()
        let trailhead = app.buttons.matching(identifier: "projects.row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 15), "The Trailhead row")
        trailhead.tap()
        let menu = app.buttons["project.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "The project's menu")
        menu.tap()
        let edit = app.buttons["project.edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "Edit Project")
        edit.tap()
        XCTAssertTrue(editorIcon.waitForExistence(timeout: 10), "The editor's icon preview")
    }

    private func openIconSheet() {
        let change = app.buttons["projectEditor.changeIcon"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 5), "Change Icon")
        change.tap()
        XCTAssertTrue(app.otherElements["projectIcon.preview"].firstMatch.waitForExistence(timeout: 10)
                      || app.images["projectIcon.preview"].firstMatch.waitForExistence(timeout: 2),
                      "The sheet's live preview")
    }

    private func tapOK() {
        let ok = app.buttons["projectIcon.ok"].firstMatch
        XCTAssertTrue(ok.waitForExistence(timeout: 5), "OK")
        ok.tap()
        XCTAssertTrue(ok.waitForNonExistence(timeout: 10), "The sheet closes")
    }

    func testPickingASymbolThenAnAppIcon() {
        openTrailheadEditor()

        // Symbol: a purple bolt.
        openIconSheet()
        let symbolTab = app.segmentedControls.buttons["Symbol"].firstMatch
        XCTAssertTrue(symbolTab.waitForExistence(timeout: 5))
        symbolTab.tap()
        let purple = app.buttons["Purple"].firstMatch
        XCTAssertTrue(purple.waitForExistence(timeout: 5), "The purple swatch")
        purple.tap()
        let bolt = app.buttons["projectIcon.symbol.bolt.fill"].firstMatch
        XCTAssertTrue(bolt.waitForExistence(timeout: 5), "The bolt symbol")
        bolt.tap()
        XCTAssertEqual(bolt.value as? String, "Selected")
        tapOK()
        XCTAssertEqual(editorIcon.value as? String, "Bolt, Purple", "The editor's preview shows the picked symbol")

        // Apps: Trailhead's store icon.
        openIconSheet()
        XCTAssertTrue(app.buttons["projectIcon.symbol.bolt.fill"].firstMatch.waitForExistence(timeout: 5),
                      "The sheet opens on the tab of the current icon")
        app.segmentedControls.buttons["Apps"].firstMatch.tap()
        let trailheadIcon = app.buttons["projectIcon.app.Trailhead"].firstMatch
        XCTAssertTrue(trailheadIcon.waitForExistence(timeout: 5), "Trailhead, an app of the project with an icon")
        trailheadIcon.tap()
        tapOK()
        XCTAssertEqual(editorIcon.value as? String, "Trailhead", "The editor's preview shows the app's icon")

        app.buttons["projectEditor.save"].firstMatch.tap()
        XCTAssertTrue(editorIcon.waitForNonExistence(timeout: 10), "Saved: the editor closes")
    }

    func testCancelKeepsTheEditorsIcon() {
        openTrailheadEditor()
        let before = editorIcon.value as? String

        openIconSheet()
        app.segmentedControls.buttons["Symbol"].firstMatch.tap()
        app.buttons["projectIcon.symbol.heart.fill"].firstMatch.tap()
        app.buttons["projectIcon.cancel"].firstMatch.tap()

        XCTAssertTrue(app.buttons["projectIcon.cancel"].firstMatch.waitForNonExistence(timeout: 10))
        XCTAssertEqual(editorIcon.value as? String, before, "Cancel changes nothing")
    }
}
