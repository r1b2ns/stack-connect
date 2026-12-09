import XCTest

/// Project deep links (`stackconnect://project/<uuid>`, flag `projects`, plan
/// `projects.md` §9 phase 6) on fake data, on iPhone: a known project opens
/// on the Projects tab, an unknown one opens the list with a notice, and the
/// link is ignored with the flag OFF. The iPad sidebar paths are covered by
/// unit tests (`ProjectNavigationTests`): this target runs on iPhone only.
final class ProjectDeepLinkUITests: XCTestCase {

    /// `FakeDataSeeder.demoProjectId`, seeded by `-StackFakeDataProject YES`.
    private static let demoProjectId = "5C0FFEE0-0000-4000-8000-00000000C0DE"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testAProjectLinkOpensTheProjectOnTheProjectsTab() throws {
        app = launch(projects: true)
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 30), "The tab bar")

        app.open(try link(Self.demoProjectId))

        XCTAssertTrue(element("projectHome.header").waitForExistence(timeout: 15), "The project's home opens")
        XCTAssertTrue(app.navigationBars["Trailhead"].waitForExistence(timeout: 10), "The demo project")

        // Back returns to the projects list, on the Projects tab (a pushed
        // screen hides the tab bar).
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Projects"].waitForExistence(timeout: 10), "The list under the project")
        XCTAssertTrue(app.tabBars.buttons["Projects"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Projects"].isSelected, "On the Projects tab")
    }

    func testAnUnknownProjectLinkOpensTheListWithANotice() throws {
        app = launch(projects: true)
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 30), "The tab bar")

        app.open(try link(UUID().uuidString))

        // The notice first: a toast, gone after a few seconds.
        XCTAssertTrue(app.staticTexts["That project no longer exists."].waitForExistence(timeout: 15), "The notice")
        XCTAssertTrue(app.navigationBars["Projects"].exists, "The projects list")
        XCTAssertTrue(app.tabBars.buttons["Projects"].isSelected)
        XCTAssertFalse(element("projectHome.header").exists)
    }

    func testTheLinkIsIgnoredWithTheFlagOff() throws {
        app = launch(projects: false)
        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 30), "The tab bar")

        app.open(try link(Self.demoProjectId))

        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Apps"].isSelected, "The Home stays")
        XCTAssertFalse(app.tabBars.buttons["Projects"].exists)
        XCTAssertFalse(element("projectHome.header").waitForExistence(timeout: 3), "No project opens")
    }

    // MARK: - Helpers

    private func link(_ id: String) throws -> URL {
        try XCTUnwrap(URL(string: "stackconnect://project/\(id)"))
    }

    private func launch(projects: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeDataProject", "YES",
            "-featureFlag.projects", projects ? "YES" : "NO",
            "-featureFlag.googlePlayAccounts", "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launch()
        return app
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
