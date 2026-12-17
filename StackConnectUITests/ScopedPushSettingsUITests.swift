import XCTest

/// Edit Project › Push: the project's push settings list only its
/// providers, and a provider row opens that provider's push settings
/// limited to the project's items. Fake data: Trailhead links the
/// Trailhead App Store app; the fake subscription is active (no paywall).
final class ScopedPushSettingsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    /// Projects › Trailhead › ⋯ › Edit.
    private func openTrailheadEditor() {
        app = .launchedOnFakeDataWithProjects()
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
    }

    func testEditProjectPushListsOnlyTheProjectsProviders() {
        openTrailheadEditor()

        let push = app.buttons["projectEditor.push"].firstMatch
        for _ in 0..<4 where !push.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(push.waitForExistence(timeout: 10), "Edit Project's Push row")
        push.tap()

        let appStore = app.buttons["projectPushSettings.appStoreConnect"].firstMatch
        XCTAssertTrue(appStore.waitForExistence(timeout: 10), "The project's App Store Connect row")
        XCTAssertFalse(app.buttons["pushSettings.subscription.manage"].exists, "No Settings › Push subscription section here")

        appStore.tap()
        XCTAssertTrue(app.navigationBars["App Store Connect"].waitForExistence(timeout: 10),
                      "The provider's push settings, limited to the project's apps")
    }
}
