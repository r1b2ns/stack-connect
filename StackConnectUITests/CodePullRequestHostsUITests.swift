import XCTest

/// Pull request reviews per host (plan `pull-request-reviews.md`, phase 6) on
/// fake data: GitLab's read-only token (a review opens "This Token Only
/// Reads", Update Token the reconnect wizard, and cancelling keeps the
/// pending comment) and its "!48" wording; Azure DevOps' Reject vote, shown
/// as "Rejected"; and `codeBrowsing` OFF, where the old repository detail's
/// pull request row opens the host. (Today's comment card opening the
/// comments screen with `codeBrowsing` OFF is
/// `TodayActivityUITests.testOpeningTheCommentCardShowsThePullRequestsComments`.)
final class CodePullRequestHostsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - GitLab (read-only token)

    func testGitLabSaysMergeRequestAndAReadOnlyTokenKeepsTheDrafts() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, gitlab: true)
        app.openCodeRepository(CodeNavigationUITest.gitlabRepository)
        app.openPullRequests()

        // "!48" on the row (regression: rows said "#48") and in the detail.
        let row = app.pullRequestRow(CodePullRequestUITest.tagsPullRequest)
        XCTAssertTrue(row.label.contains("!48"), row.label)
        XCTAssertFalse(row.label.contains("#48"), row.label)
        app.openPullRequest(CodePullRequestUITest.tagsPullRequest)
        XCTAssertTrue(app.navigationBars["!48"].exists, "!48 in the navigation bar")

        // A pending comment, then Review › Send.
        app.openChangedFile(CodePullRequestUITest.tagsFile)
        app.comment(onLine: 38, "Make selection private.")
        app.buttons["codeReview.composer.addToReview"].firstMatch.tap()
        XCTAssertTrue(app.container(prefix: "codeReview.pending.", containing: "Make selection private.").waitForExistence(timeout: 10))
        app.buttons["codeReview.review"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Review · !48"].waitForExistence(timeout: 10), "The review sheet says !48")
        let pendingInSheet = app.element(prefix: "codeReview.sheet.pending.", containing: "Make selection private.")
        XCTAssertTrue(pendingInSheet.waitForExistence(timeout: 5))
        let submit = app.buttons["codeReview.sheet.submit"].firstMatch
        XCTAssertTrue(submit.isEnabled)
        submit.tap()

        // This Token Only Reads › Update Token › the reconnect wizard.
        XCTAssertTrue(app.staticTexts["This Token Only Reads"].firstMatch.waitForExistence(timeout: 15), "The read-only sheet")
        let updateToken = app.buttons["permissionNeeded.primary"].firstMatch
        XCTAssertTrue(updateToken.waitForExistence(timeout: 5))
        updateToken.tap()
        XCTAssertTrue(app.secureTextFields["codeHost.token"].firstMatch.waitForExistence(timeout: 15), "The reconnect wizard's token form")

        // Cancel: back with the pending comment kept.
        cancelWizard()
        XCTAssertTrue(waitForDisappearance(of: app.secureTextFields["codeHost.token"].firstMatch, timeout: 10), "The wizard closed")
        let kept = NSPredicate { _, _ in
            pendingInSheet.exists
                || self.app.container(prefix: "codeReview.pending.", containing: "Make selection private.").exists
        }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: kept, object: nil)], timeout: 10), .completed,
                       "The pending comment is kept")
        if app.buttons["codeReview.sheet.cancel"].firstMatch.exists {
            app.buttons["codeReview.sheet.cancel"].firstMatch.tap()
        }
        XCTAssertTrue(waitForLabel(of: app.element("codeReview.pendingCount"), containing: "1 pending", timeout: 10),
                      "Still one pending comment")
    }

    // MARK: - Azure DevOps (Reject)

    func testAzureDevOpsRejectShowsRejected() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, azureDevOps: true)
        app.openCodeRepository(CodePullRequestUITest.azureRepository)
        app.openPullRequests()
        app.openPullRequest(CodePullRequestUITest.tagsPullRequest)
        // marina-k's −10 vote reads Rejected (regression: "Changes Requested").
        let marina = app.reviewerRow("Marina Kato")
        XCTAssertTrue(app.scrollTo(marina), "Marina Kato among the reviewers")
        XCTAssertTrue(marina.label.contains("Rejected"), marina.label)
        XCTAssertFalse(marina.label.contains("Changes Requested"), marina.label)
        app.scrollBackTo(app.element("codePullRequestDetail.files"))

        app.buttons["codePullRequestDetail.review"].firstMatch.tap()
        let reject = app.verdict("requestChanges")
        XCTAssertTrue(reject.waitForExistence(timeout: 10), "The review sheet")
        XCTAssertTrue(reject.label.hasPrefix("Reject"), reject.label)
        reject.tap()
        let submit = app.buttons["codeReview.sheet.submit"].firstMatch
        XCTAssertTrue(waitForLabel(of: submit, containing: "Reject", timeout: 5), submit.label)
        submit.tap()

        XCTAssertTrue(app.element("codeReview.sheet.sent").waitForExistence(timeout: 15), "Review Sent")
        XCTAssertTrue(app.element("codeReview.sheet.sentMessage").label.contains("You rejected"), app.element("codeReview.sheet.sentMessage").label)
        app.buttons["codeReview.sheet.sentButton"].firstMatch.tap()

        let you = app.reviewerRow("You")
        XCTAssertTrue(app.scrollTo(you), "You among the reviewers")
        XCTAssertTrue(waitForLabel(of: you, containing: "Rejected", timeout: 15), "Your badge reads Rejected: \(you.label)")
        XCTAssertFalse(you.label.contains("Changes Requested"), you.label)
    }

    // MARK: - codeBrowsing OFF

    func testWithCodeBrowsingOffAPullRequestRowOpensTheHost() {
        app = CodeNavigationUITest.launch(codeBrowsing: false)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        XCTAssertTrue(app.element("codeRepositoryDetail.latestRun").waitForExistence(timeout: 15), "The old repository detail")

        let row = app.buttons["codeRepositoryDetail.pullRequest.\(CodePullRequestUITest.tagsPullRequest)"].firstMatch
        XCTAssertTrue(app.scrollTo(row), "#48 in the old detail's pull requests")
        XCTAssertTrue(row.label.contains("#48"), row.label)
        row.tap()

        XCTAssertTrue(waitForLeavingTheForeground(app, timeout: 15), "The pull request opens on GitHub, outside the app")
        app.activate()
        XCTAssertFalse(app.element("codePullRequestDetail.title").exists, "No pull request detail in the app")
    }

    // MARK: - Helpers

    /// The wizard's Cancel (the topmost hittable one), then "Cancel Anyway"
    /// if it asks.
    private func cancelWizard(file: StaticString = #filePath, line: UInt = #line) {
        let cancels = app.navigationBars.buttons.matching(identifier: "Cancel")
        let hittable = (0..<cancels.count).map { cancels.element(boundBy: $0) }.last { $0.isHittable }
        guard let cancel = hittable else {
            XCTFail("The wizard's Cancel", file: file, line: line)
            return
        }
        cancel.tap()
        let anyway = app.buttons["Cancel Anyway"].firstMatch
        if anyway.waitForExistence(timeout: 2) {
            anyway.tap()
        }
    }
}
