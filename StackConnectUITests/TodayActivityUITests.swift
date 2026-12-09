import XCTest

/// Today's activity (flag `today`, plan `today.md` §10 phase 3) on fake data
/// with the GitHub and GitLab accounts ON: a pull request comments card in
/// Activity, See All opening All activity with its host filter, and the
/// comment card opening the pull request's comments.
final class TodayActivityUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testTodaysActivityShowsAPullRequestCommentsCard() {
        app = launch()

        let activity = element("today.section.activity")
        XCTAssertTrue(activity.waitForExistence(timeout: 60), "Today")
        XCTAssertTrue(scrollTo(activity), "Activity")
        let card = activity.descendants(matching: .any)["today.card.pull_request_comments"].firstMatch
        XCTAssertTrue(scrollTo(card), "A pull request comments card in Activity")
        XCTAssertTrue(card.label.contains("commented on #42"), "Who commented on which pull request: \(card.label)")
    }

    func testSeeAllOpensAllActivityAndTheHostFilterNarrowsIt() {
        app = launch()

        XCTAssertTrue(element("today.section.activity").waitForExistence(timeout: 60), "Today")
        let seeAll = app.buttons["today.section.activity.seeAll"].firstMatch
        XCTAssertTrue(scrollTo(seeAll), "See All of Activity")
        seeAll.tap()

        let filter = app.segmentedControls["todayActivity.filter"].firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 15), "All activity's host filter")
        XCTAssertTrue(filter.buttons["GitHub"].exists)
        XCTAssertTrue(filter.buttons["GitLab"].exists)
        XCTAssertFalse(filter.buttons["Azure DevOps"].exists, "only the hosts the user has")
        XCTAssertTrue(element("todayActivity.row.pull_request_comments").waitForExistence(timeout: 10), "GitHub's comments")

        filter.buttons["GitLab"].tap()

        XCTAssertTrue(element("todayActivity.row.code_merge").waitForExistence(timeout: 10), "GitLab's merge")
        XCTAssertFalse(element("todayActivity.row.pull_request_comments").exists, "GitHub's comments filtered out")

        filter.buttons["All"].tap()
        XCTAssertTrue(element("todayActivity.row.pull_request_comments").waitForExistence(timeout: 10), "Everything again")
    }

    func testOpeningTheCommentCardShowsThePullRequestsComments() {
        app = launch()

        let activity = element("today.section.activity")
        XCTAssertTrue(activity.waitForExistence(timeout: 60), "Today")
        let card = app.buttons["today.card.pull_request_comments"].firstMatch
        XCTAssertTrue(scrollTo(card), "The comments card")
        card.tap()

        XCTAssertTrue(element("pullRequestComments.header").waitForExistence(timeout: 15), "The PR comments screen")
        let title = element("pullRequestComments.title")
        XCTAssertTrue(title.exists)
        XCTAssertEqual(title.label, "Bump version to 3.2.0")
        let review = element("pullRequestComments.comment.review.9001")
        XCTAssertTrue(review.waitForExistence(timeout: 10), "The review comment")
        XCTAssertTrue(review.label.contains("Info.plist:22"), "Its file and line: \(review.label)")
        XCTAssertTrue(element("pullRequestComments.checks").exists, "The source branch's latest run")
        XCTAssertTrue(scrollTo(element("pullRequestComments.open")), "Open in GitHub")
        XCTAssertFalse(app.textFields.firstMatch.exists, "Read only: no reply field")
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
            // Code navigation OFF: the comment card opens the read-only
            // comments screen (ON it opens the pull request detail).
            "-featureFlag.codeBrowsing", "NO",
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
