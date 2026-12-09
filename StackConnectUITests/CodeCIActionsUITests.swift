import XCTest

/// CI write actions (flag `codeHostCIWrites`, plan `code-navigation.md`
/// phase 5) on fake data, with `codeBrowsing` ON: OFF, no Restart / Run
/// anywhere; ON with the GitHub account (can write), restarting the failed
/// jobs of UI Tests #811 moves it queued → running → passed and the Runs list
/// shows it when coming back, and running Release TestFlight adds #78 on top;
/// ON with the GitLab account (read-only token), Restart Failed opens "This
/// Token Only Reads" and "Update Token" opens the reconnect wizard.
final class CodeCIActionsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Flag OFF

    func testWithTheWritesFlagOffThereIsNoRestartOrRun() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, ciWrites: false)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        // The home card: a failed run, View Run only.
        let viewRun = app.buttons["codeRepositoryHome.viewRun"].firstMatch
        XCTAssertTrue(viewRun.waitForExistence(timeout: 15), "The latest run card")
        XCTAssertTrue(waitForLabel(of: app.element("codeRepositoryHome.latestRun"), containing: "Failed", timeout: 10))
        XCTAssertFalse(app.buttons["codeRepositoryHome.restartFailed"].exists, "No Restart Failed on the card")

        // Runs: no Run in the toolbar.
        app.openRuns()
        XCTAssertTrue(app.runRow(CodeNavigationUITest.githubFailedRun).waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["codeRuns.runWorkflow"].exists, "No Run button")

        // The failed run's detail: no Restart Failed / Restart All.
        app.runRow(CodeNavigationUITest.githubFailedRun).tap()
        XCTAssertTrue(waitForLabel(of: app.element("pipelineRunDetail.status"), containing: "Failed", timeout: 15))
        XCTAssertTrue(app.element("pipelineRunDetail.stage.Build").waitForExistence(timeout: 15), "The jobs are loaded")
        XCTAssertFalse(app.buttons["pipelineRunDetail.restartFailed"].exists, "No Restart Failed")
        XCTAssertFalse(app.buttons["pipelineRunDetail.restartAll"].exists, "No Restart All")
        XCTAssertFalse(app.buttons["pipelineRunDetail.cancel"].exists, "No Cancel")
    }

    // MARK: - GitHub (can write)

    /// Restart Failed › confirmation › toast › queued, running, passed; back
    /// on Runs the row says Passed without a pull to refresh (regression:
    /// the list kept "Failed" until refreshed by hand).
    func testRestartingTheFailedJobsRunsThemAgainUntilTheRunPasses() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, ciWrites: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openRuns()
        let row = app.runRow(CodeNavigationUITest.githubFailedRun)
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertTrue(row.label.contains("Failed"), row.label)
        row.tap()

        let status = app.element("pipelineRunDetail.status")
        XCTAssertTrue(waitForLabel(of: status, containing: "Failed", timeout: 15))
        let restart = app.buttons["pipelineRunDetail.restartFailed"].firstMatch
        XCTAssertTrue(restart.waitForExistence(timeout: 15), "Restart Failed")
        restart.tap()
        confirmAction()

        XCTAssertTrue(app.staticTexts["Restarting the failed jobs of UI Tests #811"].firstMatch.waitForExistence(timeout: 10), "The toast")
        XCTAssertTrue(waitForLabel(of: status, containing: "Queued", timeout: 15), "Queued: \(status.label)")
        XCTAssertTrue(refresh(app, until: status, contains: "Running"), "Running: \(status.label)")
        XCTAssertTrue(refresh(app, until: status, contains: "Passed", attempts: 16), "Passed: \(status.label)")

        app.goBack()
        XCTAssertTrue(waitForLabel(of: row, containing: "Passed", timeout: 15), "The Runs list reads it again: \(row.label)")
    }

    /// Regression (iOS 26): the confirmation is a popover anchored to the
    /// tapped Restart Failed, not to the run's header card at the top of
    /// the screen. On iOS 17–18 it is an action sheet at the bottom.
    func testTheRestartFailedConfirmationIsAnchoredToTheTappedButton() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, ciWrites: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openRuns()
        let row = app.runRow(CodeNavigationUITest.githubFailedRun)
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()

        let restart = app.buttons["pipelineRunDetail.restartFailed"].firstMatch
        XCTAssertTrue(restart.waitForExistence(timeout: 15), "Restart Failed")
        XCTAssertTrue(app.element("pipelineRunDetail.stage.Build").waitForExistence(timeout: 15), "The jobs are loaded")
        let header = app.element("pipelineRunDetail.status")
        XCTAssertTrue(header.exists, "The header card")
        let restartFrame = restart.frame
        restart.tap()

        let confirm = app.buttons["codeCI.confirm"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "The confirmation")
        let confirmFrame = confirm.frame
        let screen = app.windows.firstMatch.frame
        let summary = "confirm \(confirmFrame), Restart Failed \(restartFrame), header \(header.frame), screen \(screen)"
        if #available(iOS 26, *) {
            // The popover sits right below (or above) the tapped button.
            let distance = min(abs(confirmFrame.minY - restartFrame.maxY), abs(restartFrame.minY - confirmFrame.maxY))
            XCTAssertLessThan(distance, screen.height * 0.25, "Next to the tapped button: \(summary)")
        } else {
            XCTAssertGreaterThan(confirmFrame.midY, screen.midY, "The action sheet at the bottom: \(summary)")
        }

    }

    func testRunningReleaseTestFlightOnTheWhiteLabelBranchAddsTheRunOnTop() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, ciWrites: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openRuns()
        XCTAssertTrue(app.runRow(CodeNavigationUITest.githubLiveRun).waitForExistence(timeout: 15))

        let runButton = app.buttons["codeRuns.runWorkflow"].firstMatch
        XCTAssertTrue(runButton.waitForExistence(timeout: 10), "Run in the toolbar")
        runButton.tap()

        // Release TestFlight, on deploy/qa/amperia, white_label amperia-qa.
        let workflow = app.element("codeRunWorkflow.workflow")
        XCTAssertTrue(workflow.waitForExistence(timeout: 15), "The run sheet")
        if !(workflow.label + " " + ((workflow.value as? String) ?? "")).contains("Release TestFlight") {
            workflow.tap()
            app.buttons["Release TestFlight"].firstMatch.tap()
        }
        let branch = app.buttons["codeRunWorkflow.branch"].firstMatch
        XCTAssertTrue(branch.waitForExistence(timeout: 10), "The branch picker")
        branch.tap()
        let deploy = app.buttons[CodeNavigationUITest.deployBranch].firstMatch
        XCTAssertTrue(deploy.waitForExistence(timeout: 10), "deploy/qa/amperia among the branches")
        deploy.tap()

        let run = app.buttons["codeRunWorkflow.run"].firstMatch
        XCTAssertTrue(waitForLabel(of: run, containing: CodeNavigationUITest.deployBranch, timeout: 10), "Run on the branch: \(run.label)")
        let whiteLabel = app.element("codeRunWorkflow.input.white_label")
        XCTAssertTrue(app.scrollTo(whiteLabel), "The white_label input")
        let picker = whiteLabel.buttons.firstMatch.exists ? whiteLabel.buttons.firstMatch : whiteLabel
        picker.tap()
        let qa = app.buttons["amperia-qa"].firstMatch
        XCTAssertTrue(qa.waitForExistence(timeout: 5), "The white labels")
        qa.tap()
        XCTAssertTrue(waitForLabel(of: whiteLabel.buttons.firstMatch.exists ? whiteLabel.buttons.firstMatch : whiteLabel,
                                   containing: "amperia-qa", timeout: 5), "amperia-qa picked")
        XCTAssertTrue(run.isEnabled)
        run.tap()

        XCTAssertTrue(app.staticTexts["Release TestFlight #78 queued"].firstMatch.waitForExistence(timeout: 15), "The toast")
        let added = app.runRow(CodeNavigationUITest.githubDispatchedRun)
        XCTAssertTrue(added.waitForExistence(timeout: 15), "Release TestFlight #78 in the list")
        XCTAssertTrue(added.label.contains(CodeNavigationUITest.deployBranch), added.label)
        let live = app.runRow(CodeNavigationUITest.githubLiveRun)
        XCTAssertLessThan(added.frame.minY, live.frame.minY, "The new run is on top")
    }

    // MARK: - GitLab (read-only token)

    func testAReadOnlyTokenOpensTheUpdateTokenSheetAndTheWizard() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, ciWrites: true, gitlab: true)
        app.openCodeRepository(CodeNavigationUITest.gitlabRepository)
        app.openRuns()
        app.runsFilter("Failed").tap()
        let row = app.runRow(CodeNavigationUITest.gitlabFailedRun)
        XCTAssertTrue(row.waitForExistence(timeout: 15), "The failed pipeline")
        row.tap()

        let restart = app.buttons["pipelineRunDetail.restartFailed"].firstMatch
        XCTAssertTrue(restart.waitForExistence(timeout: 15), "Restart Failed is shown (writes ON)")
        restart.tap()

        // The token is known to only read: the sheet comes without a
        // confirmation (or after it, when the host can't tell up front).
        let title = app.staticTexts["This Token Only Reads"].firstMatch
        let shown = NSPredicate { _, _ in title.exists || self.confirmButton().exists }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 10), .completed)
        if !title.exists {
            confirmButton().tap()
        }
        XCTAssertTrue(title.waitForExistence(timeout: 10), "The read-only sheet")
        let updateToken = app.buttons["permissionNeeded.primary"].firstMatch
        XCTAssertTrue(updateToken.waitForExistence(timeout: 5), "Update Token")
        XCTAssertTrue(updateToken.label.contains("Update Token"), updateToken.label)
        updateToken.tap()

        XCTAssertTrue(app.secureTextFields["codeHost.token"].firstMatch.waitForExistence(timeout: 15), "The reconnect wizard's token form")
    }

    // MARK: - Helpers

    /// The confirmation's action button: its identifier, else a "Restart…"
    /// button that isn't one of the run detail's.
    private func confirmButton() -> XCUIElement {
        let byIdentifier = app.buttons["codeCI.confirm"].firstMatch
        if byIdentifier.exists { return byIdentifier }
        return app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT (identifier BEGINSWITH %@)",
                                                "Restart", "pipelineRunDetail.")).firstMatch
    }

    private func confirmAction(file: StaticString = #filePath, line: UInt = #line) {
        let shown = NSPredicate { _, _ in self.confirmButton().exists }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 10), .completed,
                       "The confirmation", file: file, line: line)
        confirmButton().tap()
    }
}
