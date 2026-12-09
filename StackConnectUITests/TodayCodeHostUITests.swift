import XCTest

/// Today's code host cards (flag `today`, plan `today.md` §10 phase 2) on
/// fake data with the GitHub and GitLab accounts ON: a running pipeline in
/// Live, a failed one in Needs attention, and the failed run's detail with
/// its jobs and the failing step's last lines.
final class TodayCodeHostUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testTodayShowsARunningAndAFailedPipeline() {
        app = launch()

        let live = element("today.section.live")
        XCTAssertTrue(live.waitForExistence(timeout: 60), "Live")
        XCTAssertTrue(live.descendants(matching: .any)["today.card.pipeline_running"].firstMatch.waitForExistence(timeout: 30),
                      "A running pipeline in Live")
        let attention = element("today.section.attention")
        XCTAssertTrue(attention.waitForExistence(timeout: 30), "Needs attention")
        XCTAssertTrue(attention.descendants(matching: .any)["today.card.pipeline_failed"].firstMatch.exists,
                      "A failed pipeline in Needs attention")
        XCTAssertTrue(scrollTo(element("today.metric.metric_open_pull_requests")), "Open pull requests in Numbers")
    }

    func testOpeningTheFailedPipelineShowsItsJobsAndTheExcerpt() {
        app = launch()

        let card = app.buttons["today.card.pipeline_failed"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "The failed pipeline card")
        card.tap()

        XCTAssertTrue(element("pipelineRunDetail.status").waitForExistence(timeout: 15), "The run detail")
        XCTAssertTrue(element("pipelineRunDetail.job.810002-job-lint").waitForExistence(timeout: 15), "The passed job")
        XCTAssertTrue(element("pipelineRunDetail.job.810002-job-tests").exists, "The failed job")
        let excerpt = element("pipelineRunDetail.excerpt")
        XCTAssertTrue(scrollTo(excerpt), "The failing step's last lines")
        let lastLine = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "exit code 65")).firstMatch
        XCTAssertTrue(lastLine.exists, "The log's end")
        XCTAssertTrue(scrollTo(element("pipelineRunDetail.open")), "Open in GitHub")

        // Selecting the passed job hides the excerpt.
        app.swipeDown()
        let lint = app.buttons["pipelineRunDetail.job.810002-job-lint"].firstMatch
        XCTAssertTrue(scrollTo(lint))
        lint.tap()
        XCTAssertFalse(element("pipelineRunDetail.excerpt").waitForExistence(timeout: 3))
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
        for _ in 0..<8 {
            if element.exists, element.isHittable { return true }
            app.swipeUp()
        }
        return element.exists
    }
}
