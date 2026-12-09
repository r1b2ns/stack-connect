import XCTest

/// Today's runs and deliveries (flag `today`, plan `today.md` §7) on fake
/// data with the Azure DevOps account ON: the white label's deploy still in
/// CI is a generic live run card (its real stages, no store wording), the
/// one whose build is ready in TestFlight is a delivery card in Live, the
/// one whose CI failed is a failed run card in Needs attention; and where
/// each card leads.
final class TodayDeliveryUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testTheRunStillInCIIsAGenericLiveRunCardWithItsStages() {
        app = launch()

        let live = element("today.section.live")
        XCTAssertTrue(live.waitForExistence(timeout: 60), "Live")
        let running = liveRunCard(in: live)
        XCTAssertTrue(running.waitForExistence(timeout: 60), "The white label's run still in CI, in Live")
        let label = running.label
        XCTAssertTrue(label.contains("Deploy QA #8123"), "The pipeline and its run number: \(label)")
        XCTAssertTrue(label.contains("Running"), "Its state: \(label)")
        XCTAssertTrue(label.contains("Test, stage 2 of 3"), "The run's real stages, the current one read: \(label)")
        XCTAssertTrue(label.contains("Test · Run UI tests"), "The current stage and job: \(label)")
        XCTAssertTrue(label.contains("push by Jordan Avery on deploy/qa/3.6.1"), "What started it, generic: \(label)")
        XCTAssertFalse(label.contains("on its way"), "No store wording while CI runs: \(label)")
        XCTAssertFalse(app.descendants(matching: .any)["today.card.delivery_running"].exists, "No delivery card while CI runs")

        let ready = live.descendants(matching: .any)["today.card.delivery_ready"].firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 30), "The build ready in TestFlight, in Live")
        XCTAssertTrue(ready.label.contains("Amperia QA 3.6.0 (2041) ready in TestFlight"), "The store part: \(ready.label)")

        let attention = element("today.section.attention")
        XCTAssertTrue(attention.waitForExistence(timeout: 30), "Needs attention")
        let failed = attention.descendants(matching: .any).matching(identifier: "today.card.pipeline_failed")
            .matching(NSPredicate(format: "label CONTAINS %@", "Deploy Production")).firstMatch
        XCTAssertTrue(failed.waitForExistence(timeout: 30), "The deploy whose CI failed is a failed run card")
        XCTAssertFalse(app.descendants(matching: .any)["today.card.delivery_failed"].exists, "No 'delivery failed' for a CI failure")
    }

    func testOpeningTheLiveRunCardShowsTheRunDetail() {
        app = launch()

        let live = element("today.section.live")
        XCTAssertTrue(live.waitForExistence(timeout: 60), "Live")
        let card = liveRunCard(in: live)
        XCTAssertTrue(card.waitForExistence(timeout: 60), "The live run card")
        card.tap()

        XCTAssertTrue(element("pipelineRunDetail.status").waitForExistence(timeout: 15), "The run detail")
        XCTAssertTrue(element("pipelineRunDetail.job.8123-job-tests").waitForExistence(timeout: 15), "The running job")
    }

    func testOpeningTheReadyDeliveryShowsItsTimeline() {
        app = launch()

        let card = app.buttons["today.card.delivery_ready"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "The ready delivery card")
        XCTAssertTrue(scrollTo(card))
        card.tap()

        XCTAssertTrue(element("deliveryTracker.header").waitForExistence(timeout: 15), "The tracker")
        XCTAssertTrue(element("deliveryTracker.state").label.contains("Ready"), "Its state")
        let push = element("deliveryTracker.stage.push")
        XCTAssertTrue(push.waitForExistence(timeout: 5), "The push stage")
        XCTAssertEqual(push.value as? String, "Done", "The status is the row's own value: \(push.label)")
        XCTAssertTrue(element("deliveryTracker.stage.ci").exists, "The CI stage")
        XCTAssertTrue(scrollTo(element("deliveryTracker.stage.upload")), "The upload stage")
        let ready = element("deliveryTracker.stage.ready")
        XCTAssertTrue(scrollTo(ready), "The ready stage")
        XCTAssertEqual(ready.value as? String, "Done", ready.label)
        XCTAssertTrue(scrollTo(element("deliveryTracker.footnote")), "How the stages were linked")
        XCTAssertTrue(element("deliveryTracker.footnote").label.contains(FakeIds.projectName), "Linked through the project")
    }

    func testTheFailedRunCardOpensTheFailingJob() {
        app = launch()

        let attention = element("today.section.attention")
        XCTAssertTrue(attention.waitForExistence(timeout: 60), "Needs attention")
        let card = attention.buttons.matching(identifier: "today.card.pipeline_failed")
            .matching(NSPredicate(format: "label CONTAINS %@", "Deploy Production")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "The failed run card")
        XCTAssertTrue(scrollTo(card))
        card.tap()

        XCTAssertTrue(element("pipelineRunDetail.status").waitForExistence(timeout: 15), "The run detail")
        XCTAssertTrue(element("pipelineRunDetail.job.\(FakeIds.failedJobId)").waitForExistence(timeout: 15), "The failing job")
    }

    // MARK: - Helpers

    private enum FakeIds {
        static let projectName = "Amperia White Label"
        static let failedJobId = "8102-job-sign"
    }

    /// The white label's run still in CI (`FakeDeliveryCatalog.runningRunId`).
    private func liveRunCard(in live: XCUIElement) -> XCUIElement {
        live.descendants(matching: .any).matching(identifier: "today.card.pipeline_running")
            .matching(NSPredicate(format: "label CONTAINS %@", "Deploy QA #8123")).firstMatch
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
