import XCTest

/// The Running Pipelines Home widget on fake data: added from Customize
/// Widgets, it lists the GitHub run in progress (trailhead-ios, Release
/// #808) and opens its run detail, with flag `today` ON (Home reached from
/// Today) and OFF (Home is the first tab); with no code host flag it is
/// still offered and asks to connect an account.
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
        app = launch(today: true)

        // Today → All Apps and Accounts (the Home's widgets).
        let allApps = app.buttons["today.toolbar.allApps"].firstMatch
        XCTAssertTrue(allApps.waitForExistence(timeout: 60), "Today's All Apps and Accounts button")
        allApps.tap()

        addTheWidgetAndOpenTheRunningPipeline()
    }

    /// Regression: the widget needed flag `today`. With it OFF the Home is
    /// the first tab and the code host sync still stores the running run.
    func testWithTodayOffTheWidgetShowsARunningPipelineThatOpensItsDetail() {
        app = launch(today: false)

        addTheWidgetAndOpenTheRunningPipeline()
    }

    /// Regression: with no code host flag the widget is still offered; no
    /// code host account is synced, so it asks to connect one.
    func testWithNoCodeHostFlagTheWidgetIsOfferedAndAsksToConnectAnAccount() {
        app = launch(today: false, codeHosts: false)

        openCustomizeWidgets()
        let add = app.buttons["customizeWidgets.add.runningPipelines"].firstMatch
        XCTAssertTrue(scrollTo(add), "Running Pipelines offered in Customize Widgets")
        add.tap()
        XCTAssertTrue(element("customizeWidgets.active.runningPipelines").waitForExistence(timeout: 5), "Added to the active widgets")
        app.buttons["Close"].firstMatch.tap()

        XCTAssertTrue(scrollTo(element("runningPipelines.noAccounts"), waitingUpTo: 30), "The widget asks to connect a code host account")
    }

    // MARK: - Steps

    private func openCustomizeWidgets() {
        let customize = app.navigationBars.buttons["Customize Widgets"].firstMatch
        XCTAssertTrue(customize.waitForExistence(timeout: 60), "The Customize Widgets button")
        customize.tap()
    }

    private func addTheWidgetAndOpenTheRunningPipeline() {
        openCustomizeWidgets()

        let add = app.buttons["customizeWidgets.add.runningPipelines"].firstMatch
        XCTAssertTrue(scrollTo(add), "Running Pipelines offered in Customize Widgets")
        // The gallery is grouped by account category: the widget sits in Code.
        let codeSection = element("customizeWidgets.section.code")
        XCTAssertTrue(codeSection.exists, "The gallery's Code section")
        XCTAssertLessThanOrEqual(codeSection.frame.maxY, add.frame.minY, "Running Pipelines listed under the Code header")
        add.tap()
        XCTAssertTrue(element("customizeWidgets.active.runningPipelines").waitForExistence(timeout: 5), "Added to the active widgets")
        app.buttons["Close"].firstMatch.tap()

        // With Today OFF the run arrives with the launch sync (no seeded
        // snapshot): wait for it while scrolling.
        let row = app.buttons["runningPipelines.run.trailhead-ios.810001-run-live"].firstMatch
        XCTAssertTrue(scrollTo(row, waitingUpTo: 60), "The GitHub run in progress in the widget")
        XCTAssertTrue(row.label.contains("Release #808"), "The workflow and its run number: \(row.label)")
        XCTAssertTrue(row.label.contains("release/3.2"), "The branch: \(row.label)")
        row.tap()

        XCTAssertTrue(element("pipelineRunDetail.status").waitForExistence(timeout: 15), "The run detail")
    }

    // MARK: - Helpers

    private func launch(today: Bool, codeHosts: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.today", today ? "YES" : "NO",
            "-featureFlag.githubAccounts", codeHosts ? "YES" : "NO",
            "-featureFlag.gitlabAccounts", codeHosts ? "YES" : "NO",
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

    /// `scrollTo`, again until `timeout`: for what a sync brings later.
    private func scrollTo(_ element: XCUIElement, waitingUpTo timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if scrollTo(element) { return true }
            app.swipeDown()
            _ = element.waitForExistence(timeout: 3)
        } while Date() < deadline
        return element.exists && element.isHittable
    }
}
