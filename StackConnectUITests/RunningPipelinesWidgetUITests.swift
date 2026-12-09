import XCTest

/// The Running Pipelines Home widget on fake data (flag `today` and the
/// GitHub and GitLab accounts ON): added from Customize Widgets, it lists
/// the GitHub run in progress (trailhead-ios, Release #808) and opens its
/// run detail.
final class RunningPipelinesWidgetUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testAddingTheWidgetShowsARunningPipelineThatOpensItsDetail() {
        app = launch()

        // Today → All Apps and Accounts (the Home's widgets).
        let allApps = app.buttons["today.toolbar.allApps"].firstMatch
        XCTAssertTrue(allApps.waitForExistence(timeout: 60), "Today's All Apps and Accounts button")
        allApps.tap()

        let customize = app.navigationBars.buttons["Customize Widgets"].firstMatch
        XCTAssertTrue(customize.waitForExistence(timeout: 15), "The Customize Widgets button")
        customize.tap()

        let add = app.buttons["customizeWidgets.add.runningPipelines"].firstMatch
        XCTAssertTrue(scrollTo(add), "Running Pipelines offered in Customize Widgets")
        // The gallery is grouped by account category: the widget sits in Code.
        let codeSection = element("customizeWidgets.section.code")
        XCTAssertTrue(codeSection.exists, "The gallery's Code section")
        XCTAssertLessThanOrEqual(codeSection.frame.maxY, add.frame.minY, "Running Pipelines listed under the Code header")
        add.tap()
        XCTAssertTrue(element("customizeWidgets.active.runningPipelines").waitForExistence(timeout: 5), "Added to the active widgets")
        app.buttons["Close"].firstMatch.tap()

        let row = app.buttons["runningPipelines.run.trailhead-ios.810001-run-live"].firstMatch
        XCTAssertTrue(scrollTo(row), "The GitHub run in progress in the widget")
        XCTAssertTrue(row.label.contains("Release #808"), "The workflow and its run number: \(row.label)")
        XCTAssertTrue(row.label.contains("release/3.2"), "The branch: \(row.label)")
        row.tap()

        XCTAssertTrue(element("pipelineRunDetail.status").waitForExistence(timeout: 15), "The run detail")
    }

    // MARK: - Helpers

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.today", "YES",
            "-featureFlag.githubAccounts", "YES",
            "-featureFlag.gitlabAccounts", "YES",
            "-featureFlag.azureDevOpsAccounts", "NO",
            "-featureFlag.projects", "NO",
            "-featureFlag.authenticator", "NO",
            "-featureFlag.googlePlayAccounts", "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.appleIdSignIn", "NO",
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

    /// Swipes up until `element` is on screen (at most a few times).
    private func scrollTo(_ element: XCUIElement) -> Bool {
        for _ in 0..<10 {
            if element.exists, element.isHittable { return true }
            app.swipeUp()
        }
        return element.exists && element.isHittable
    }
}
