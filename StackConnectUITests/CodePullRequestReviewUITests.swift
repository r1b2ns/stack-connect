import XCTest

/// Pull request reviews (plan `pull-request-reviews.md`, phase 6) on the fake
/// GitHub repository `northwind-labs/trailhead-ios`, with `codeBrowsing` ON
/// (GitHub's token can write): the list's filters, #48's detail (header,
/// reviewers, checks, conversation and its "New" divider), its diff with a
/// pending comment, a comment sent at once and a reply, an approving review;
/// your own #47 merged with squash (and the repository list counting one
/// less); the blocked merges of #48 and #45.
final class CodePullRequestReviewUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - List and detail

    func testTheListFiltersAndThePullRequestDetail() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openPullRequests()

        // All, To Review (asked of you, not yours), Mine.
        let tags = app.pullRequestRow(CodePullRequestUITest.tagsPullRequest)
        let own = app.pullRequestRow(CodePullRequestUITest.ownApprovedPullRequest)
        XCTAssertTrue(own.exists, "All lists your own pull request")
        XCTAssertTrue(tags.label.contains("#48"), tags.label)
        app.pullRequestsFilter("To Review").tap()
        XCTAssertTrue(waitForDisappearance(of: own, timeout: 5), "To Review leaves your own out")
        XCTAssertTrue(tags.exists, "#48 awaits your review")
        app.pullRequestsFilter("Mine").tap()
        XCTAssertTrue(own.waitForExistence(timeout: 5), "Mine lists #47")
        XCTAssertTrue(app.pullRequestRow(CodePullRequestUITest.conflictsPullRequest).exists, "Mine lists #45")
        XCTAssertFalse(tags.exists, "Mine leaves ana-lima's #48 out")
        app.pullRequestsFilter("All").tap()

        // #48: header, reviewers and the checks card.
        app.openPullRequest(CodePullRequestUITest.tagsPullRequest)
        XCTAssertEqual(app.element("codePullRequestDetail.title").label, CodePullRequestUITest.tagsTitle)
        XCTAssertTrue(app.element("codePullRequestDetail.state").label.contains("Open"))
        XCTAssertTrue(app.navigationBars["#48"].exists, "#48 in the navigation bar")
        let marina = app.reviewerRow("marina-k")
        XCTAssertTrue(app.scrollTo(marina), "marina-k among the reviewers")
        XCTAssertTrue(marina.label.contains("Changes Requested"), marina.label)
        XCTAssertTrue(app.reviewerRow("diego-s").label.contains("Approved"), app.reviewerRow("diego-s").label)
        XCTAssertTrue(app.reviewerRow("You").label.contains("Pending"), app.reviewerRow("You").label)

        let checks = app.buttons["codePullRequestDetail.checks"].firstMatch
        XCTAssertTrue(app.scrollBackTo(checks), "The checks card")
        XCTAssertTrue(checks.label.contains("Failed") || checks.label.contains("failed"), checks.label)
        checks.tap()
        XCTAssertTrue(app.runRow(CodePullRequestUITest.tagsFailedCheckRun).waitForExistence(timeout: 15), "The head's runs")
        app.goBack()

        // Conversation: a general comment of yours, then no "New" divider
        // on the next visit: your own comments are never new (the divider
        // only marks someone else's comment sent after your last visit,
        // `firstNewItemId`; the fake catalog has none, see the view model
        // tests for the divider itself).
        XCTAssertTrue(app.pullRequestTab("Conversation").waitForExistence(timeout: 10))
        app.pullRequestTab("Conversation").tap()
        XCTAssertTrue(app.element(prefix: "codePullRequestDetail.comment.", containing: "Looks good").waitForExistence(timeout: 10),
                      "diego-s's review")
        XCTAssertFalse(app.element("codePullRequestDetail.newDivider").exists, "No divider on the first visit")
        let field = app.element("codePullRequestDetail.commentField")
        XCTAssertTrue(app.scrollTo(field), "The conversation's composer")
        field.tap()
        field.typeText("Checked on the simulator.")
        app.buttons["codePullRequestDetail.sendComment"].firstMatch.tap()
        XCTAssertTrue(app.element(prefix: "codePullRequestDetail.comment.", containing: "Checked on the simulator.")
            .waitForExistence(timeout: 15), "The comment joins the conversation")

        app.goBack()
        app.openPullRequest(CodePullRequestUITest.tagsPullRequest)
        app.pullRequestTab("Conversation").tap()
        XCTAssertTrue(app.element(prefix: "codePullRequestDetail.comment.", containing: "Checked on the simulator.")
            .waitForExistence(timeout: 10), "Your comment is still in the conversation")
        XCTAssertFalse(app.element("codePullRequestDetail.newDivider").exists, "Your own comment isn't new since your last visit")
    }

    // MARK: - Diff, comments and review

    func testCommentingOnTheDiffAndApprovingThePullRequest() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openPullRequests()
        app.openPullRequest(CodePullRequestUITest.tagsPullRequest)
        app.openChangedFile(CodePullRequestUITest.tagsFile)

        // Add to Review: a pending comment under the line, counted in the bar.
        app.comment(onLine: 38, "Make selection private.")
        app.buttons["codeReview.composer.addToReview"].firstMatch.tap()
        let pending = app.container(prefix: "codeReview.pending.", containing: "Make selection private.")
        XCTAssertTrue(pending.waitForExistence(timeout: 10), "The pending comment under line 38")
        XCTAssertTrue(app.container(prefix: "codeReview.pending.", containing: "Pending").exists, "Its Pending badge")
        let count = app.element("codeReview.pendingCount")
        XCTAssertTrue(waitForLabel(of: count, containing: "1 pending", timeout: 5), "The bar counts it: \(count.label)")

        // Send Now on another line: a toast and a new thread.
        app.comment(onLine: 41, "Nice use of the row.")
        app.buttons["codeReview.composer.sendNow"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Comment sent"].firstMatch.waitForExistence(timeout: 10), "The toast")
        XCTAssertTrue(app.container(prefix: "codeReview.thread.", containing: "Nice use of the row.").waitForExistence(timeout: 10),
                      "A new thread under line 41")
        XCTAssertTrue(waitForLabel(of: count, containing: "1 pending", timeout: 5), "Sent at once: still one pending")

        // Reply to marina-k's thread on line 42.
        let reply = app.buttons["codeReview.reply.\(CodePullRequestUITest.tagsThread)"].firstMatch
        XCTAssertTrue(app.scrollTo(reply), "Reply on marina-k's thread")
        reply.tap()
        app.typeInComposer("Paging added.")
        app.buttons["codeReview.composer.sendReply"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Reply sent"].firstMatch.waitForExistence(timeout: 10), "The toast")
        let replied = app.container(prefix: "codeReview.thread.\(CodePullRequestUITest.tagsThread)", containing: "Paging added.")
        XCTAssertTrue(replied.waitForExistence(timeout: 10), "The reply in the thread")

        // Review › Approve › sent.
        let review = app.buttons["codeReview.review"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        XCTAssertTrue(app.element(prefix: "codeReview.sheet.pending.", containing: "Make selection private.").waitForExistence(timeout: 10),
                      "The pending comment in the review sheet")
        let approve = app.verdict("approve")
        XCTAssertTrue(approve.isEnabled, "Approve is offered on someone else's pull request")
        approve.tap()
        let submit = app.buttons["codeReview.sheet.submit"].firstMatch
        XCTAssertTrue(waitForLabel(of: submit, containing: "Approve", timeout: 5), submit.label)
        submit.tap()
        XCTAssertTrue(app.element("codeReview.sheet.sent").waitForExistence(timeout: 15), "Review Sent")
        XCTAssertTrue(app.element("codeReview.sheet.sentMessage").label.contains("approved"), app.element("codeReview.sheet.sentMessage").label)
        app.buttons["codeReview.sheet.sentButton"].firstMatch.tap()

        // The drafts are gone; the detail reads "Approved" for you.
        XCTAssertTrue(waitForDisappearance(of: pending, timeout: 10), "The pending comment was sent")
        XCTAssertFalse(app.element("codeReview.pendingCount").exists, "Nothing pending")
        app.goBack()
        app.goBack()
        let you = app.reviewerRow("You")
        XCTAssertTrue(app.scrollTo(you), "You among the reviewers")
        XCTAssertTrue(waitForLabel(of: you, containing: "Approved", timeout: 15), you.label)
    }

    // MARK: - Merge

    func testYourOwnPullRequestCanOnlyBeCommentedAndMergesWithSquash() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        let countBefore = openCount(of: CodeNavigationUITest.githubRepository)
        app.buttons["codeRepository.\(CodeNavigationUITest.githubRepository)"].firstMatch.tap()
        app.openPullRequests()
        app.openPullRequest(CodePullRequestUITest.ownApprovedPullRequest)

        // Review: Approve and Request Changes are off on your own.
        app.buttons["codePullRequestDetail.review"].firstMatch.tap()
        XCTAssertTrue(app.verdict("comment").waitForExistence(timeout: 10), "The review sheet")
        XCTAssertFalse(app.verdict("approve").isEnabled, "No Approve on your own pull request")
        XCTAssertFalse(app.verdict("requestChanges").isEnabled, "No Request Changes on your own pull request")
        app.buttons["codeReview.sheet.cancel"].firstMatch.tap()

        // Merge with squash, deleting the branch.
        app.openMergeSheet()
        XCTAssertFalse(app.element("codeMerge.sheet.reason").exists, "Nothing blocks #47")
        let squash = app.element("codeMerge.sheet.method").buttons["Squash"].firstMatch
        XCTAssertTrue(squash.exists, "Squash among the methods")
        squash.tap()
        XCTAssertTrue(squash.isSelected, "Squash picked")
        let deleteBranch = app.switches["codeMerge.sheet.deleteBranch"].firstMatch
        XCTAssertTrue(app.scrollTo(deleteBranch), "Delete Branch")
        if (deleteBranch.value as? String) != "1" {
            deleteBranch.switches.firstMatch.exists ? deleteBranch.switches.firstMatch.tap() : deleteBranch.tap()
        }
        XCTAssertEqual(deleteBranch.value as? String, "1", "The branch is deleted after the merge")
        let merge = app.buttons["codeMerge.sheet.merge"].firstMatch
        XCTAssertTrue(merge.isEnabled)
        XCTAssertTrue(merge.label.contains("Squash and Merge"), merge.label)
        merge.tap()

        XCTAssertTrue(app.element("codeMerge.sheet.done").waitForExistence(timeout: 15), "The merged state")
        XCTAssertTrue(app.staticTexts["Pull Request #47 Merged"].firstMatch.exists, "Merged title")
        app.buttons["codeMerge.sheet.doneButton"].firstMatch.tap()

        // Back on the list, without #47; the repository list counts one less.
        XCTAssertTrue(app.pullRequestRow(CodePullRequestUITest.tagsPullRequest).waitForExistence(timeout: 10), "The pull request list")
        XCTAssertTrue(waitForDisappearance(of: app.pullRequestRow(CodePullRequestUITest.ownApprovedPullRequest), timeout: 10),
                      "#47 left the open list")
        app.goBack()
        app.goBack()
        if let countBefore {
            let row = app.buttons["codeRepository.\(CodeNavigationUITest.githubRepository)"].firstMatch
            XCTAssertTrue(waitForLabel(of: row, containing: "\(countBefore - 1) open", timeout: 10),
                          "The repository list counts the merge: \(row.label)")
        } else {
            XCTFail("The repository list showed no open count")
        }
    }

    func testABlockedMergeSaysWhyAndKeepsMergeOff() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openPullRequests()

        // #48: a failing check and a change request.
        app.openPullRequest(CodePullRequestUITest.tagsPullRequest)
        app.openMergeSheet()
        XCTAssertTrue(app.element("codeMerge.sheet.ready.checksFailing").exists, "Checks line")
        XCTAssertTrue(app.element("codeMerge.sheet.ready.changesRequested").exists, "Approvals line")
        XCTAssertTrue(app.element("codeMerge.sheet.reason").exists, "The reason above Merge")
        XCTAssertFalse(app.buttons["codeMerge.sheet.merge"].firstMatch.isEnabled, "Merge stays off")
        app.buttons["codeMerge.sheet.cancel"].firstMatch.tap()
        app.goBack()

        // #45: conflicts, and no checks at all.
        app.openPullRequest(CodePullRequestUITest.conflictsPullRequest)
        app.openMergeSheet()
        let conflicts = app.element("codeMerge.sheet.ready.conflicts")
        XCTAssertTrue(conflicts.exists, "Conflicts line")
        XCTAssertTrue(conflicts.label.contains("conflicts with main"), conflicts.label)
        let noChecks = app.element("codeMerge.sheet.ready.noChecks")
        XCTAssertTrue(noChecks.exists, "The Checks line says there are none")
        XCTAssertTrue(noChecks.label.contains("No checks on this pull request"), noChecks.label)
        XCTAssertTrue(app.element("codeMerge.sheet.reason").label.contains("conflicts"), app.element("codeMerge.sheet.reason").label)
        XCTAssertFalse(app.buttons["codeMerge.sheet.merge"].firstMatch.isEnabled, "Merge stays off")
    }

    // MARK: - Helpers

    /// The open pull request count on the repository list's row of `path`
    /// ("6 open"), going back to the list from the repository home.
    private func openCount(of path: String) -> Int? {
        XCTAssertTrue(app.element("codeRepositoryHome.pullRequests").waitForExistence(timeout: 15), "The repository home")
        app.goBack()
        let row = app.buttons["codeRepository.\(path)"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        let opened = NSPredicate { _, _ in row.label.range(of: #"\d+ open"#, options: .regularExpression) != nil }
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: opened, object: nil)], timeout: 15)
        guard let range = row.label.range(of: #"\d+(?= open)"#, options: .regularExpression) else { return nil }
        return Int(row.label[range])
    }
}
