import XCTest

/// The Running Pipelines Home widget on fake data: pinned by a fresh fake
/// session (`FakeDataBootstrap.seededDashboard`), it lists the GitHub run in
/// progress (trailhead-ios, Release #808) and opens its run detail (the Home
/// is reached from Now); with no code host account it stays and asks to
/// connect one.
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
        openAllAppsAndAccounts()

        openTheRunningPipeline()
    }

    /// Regression: with no code host account the widget stays on the Home;
    /// nothing is synced, so it asks to connect one.
    func testWithNoCodeHostAccountTheWidgetStaysAndAsksToConnectAnAccount() {
        app = launch(codeHosts: false)
        openAllAppsAndAccounts()

        openCustomizeWidgets()
        XCTAssertTrue(element("customizeWidgets.active.runningPipelines").waitForExistence(timeout: 5), "Pinned by the fake session")
        app.buttons["Close"].firstMatch.tap()

        XCTAssertTrue(scrollTo(element("runningPipelines.noAccounts"), waitingUpTo: 30), "The widget asks to connect a code host account")
    }

    // MARK: - Steps

    /// Now → the Numbers widget's title → All Apps and Accounts (the Home's
    /// widgets). The toolbar button opens the Widgets gallery now.
    private func openAllAppsAndAccounts() {
        let numbers = element("today.section.numbers.header")
        XCTAssertTrue(scrollTo(numbers, waitingUpTo: 60), "The Numbers widget's title on Now")
        numbers.tap()
        XCTAssertTrue(app.navigationBars["All Apps and Accounts"].waitForExistence(timeout: 10), "The Apps Home, pushed")
    }

    private func openCustomizeWidgets() {
        let customize = app.navigationBars.buttons["Customize Widgets"].firstMatch
        XCTAssertTrue(customize.waitForExistence(timeout: 60), "The Customize Widgets button")
        customize.tap()
    }

    private func openTheRunningPipeline() {
        // Pinned by the fresh fake session (`-StackFakeDataReset YES`).
        openCustomizeWidgets()
        XCTAssertTrue(element("customizeWidgets.active.runningPipelines").waitForExistence(timeout: 5), "Pinned by the fake session")
        app.buttons["Close"].firstMatch.tap()

        // Wait for the run while scrolling.
        let row = app.buttons["runningPipelines.run.trailhead-ios.810001-run-live"].firstMatch
        XCTAssertTrue(scrollTo(row, waitingUpTo: 60), "The GitHub run in progress in the widget")
        XCTAssertTrue(row.label.contains("Release #808"), "The workflow and its run number: \(row.label)")
        XCTAssertTrue(row.label.contains("release/3.2"), "The branch: \(row.label)")
        row.tap()

        XCTAssertTrue(element("pipelineRunDetail.status").waitForExistence(timeout: 15), "The run detail")
    }

    // MARK: - Helpers

    private func launch(codeHosts: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeCodeHosts", codeHosts ? "github,gitlab" : "none",
            "-featureFlag.googlePlayAccounts", "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.appleIdSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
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
