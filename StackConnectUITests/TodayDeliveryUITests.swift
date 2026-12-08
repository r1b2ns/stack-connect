import XCTest

/// Today's deliveries (flag `today`, plan `today.md` §7) on fake data with
/// the Azure DevOps account ON: the white label's delivery still in CI and
/// the one ready in TestFlight in Live, the failed one in Needs attention,
/// and the delivery tracker's timeline.
final class TodayDeliveryUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testTodayShowsTheDeliveriesInLiveAndNeedsAttention() {
        app = launch()

        let live = element("today.section.live")
        XCTAssertTrue(live.waitForExistence(timeout: 60), "Live")
        let running = live.descendants(matching: .any)["today.card.delivery_running"].firstMatch
        XCTAssertTrue(running.waitForExistence(timeout: 60), "The delivery still in CI, in Live")
        XCTAssertTrue(running.label.contains("deploy/qa/3.6.1"), "Its branch: \(running.label)")
        let ready = live.descendants(matching: .any)["today.card.delivery_ready"].firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 60), "The delivery ready in TestFlight, in Live")
        XCTAssertTrue(ready.label.contains("Amperia QA 3.6.0 (2041)"), "The app and its build: \(ready.label)")
        XCTAssertTrue(running.label.contains("stage 2 of 5"), "The stage strip reads the current stage and the progress: \(running.label)")
        let attention = element("today.section.attention")
        XCTAssertTrue(attention.waitForExistence(timeout: 30), "Needs attention")
        XCTAssertTrue(attention.descendants(matching: .any)["today.card.delivery_failed"].firstMatch.waitForExistence(timeout: 30),
                      "The failed delivery in Needs attention")
    }

    func testOpeningADeliveryShowsItsTimeline() {
        app = launch()

        let card = app.buttons["today.card.delivery_running"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "The running delivery card")
        card.tap()

        XCTAssertTrue(element("deliveryTracker.header").waitForExistence(timeout: 15), "The tracker")
        XCTAssertTrue(element("deliveryTracker.state").label.contains("CI running"), "Its state")
        let push = element("deliveryTracker.stage.push")
        XCTAssertTrue(push.waitForExistence(timeout: 5), "The push stage")
        XCTAssertEqual(push.value as? String, "Done", "The status is the row's own value: \(push.label)")
        XCTAssertTrue(element("deliveryTracker.stage.ci").exists, "The CI stage")
        let upload = element("deliveryTracker.stage.upload")
        XCTAssertTrue(scrollTo(upload), "The upload stage")
        XCTAssertTrue(scrollTo(element("deliveryTracker.stage.ready")), "The ready stage")
        XCTAssertTrue(scrollTo(element("deliveryTracker.footnote")), "How the stages were linked")
        XCTAssertTrue(element("deliveryTracker.footnote").label.contains(FakeIds.projectName), "Linked through the project")
    }

    func testTheFailedDeliveryShowsTheStagesThatNeverStarted() {
        app = launch()

        let card = app.buttons["today.card.delivery_failed"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "The failed delivery card")
        XCTAssertTrue(scrollTo(card))
        card.tap()

        XCTAssertTrue(element("deliveryTracker.header").waitForExistence(timeout: 15), "The tracker")
        XCTAssertTrue(element("deliveryTracker.state").label.contains("Failed"), "Its state")
        let ci = element("deliveryTracker.stage.ci")
        XCTAssertTrue(ci.waitForExistence(timeout: 5), "The CI stage")
        XCTAssertEqual(ci.value as? String, "Failed", ci.label)
        for stage in ["upload", "processing", "ready"] {
            let row = element("deliveryTracker.stage.\(stage)")
            XCTAssertTrue(scrollTo(row), "The \(stage) stage")
            XCTAssertEqual(row.value as? String, "Not started", "\(stage): \(row.label)")
        }
    }

    // MARK: - Helpers

    private enum FakeIds {
        static let projectName = "Amperia White Label"
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.today", "YES",
            "-featureFlag.githubAccounts", "NO",
            "-featureFlag.gitlabAccounts", "NO",
            "-featureFlag.azureDevOpsAccounts", "YES",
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
