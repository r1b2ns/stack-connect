import XCTest

/// Today's activity (plan `today.md` §10 phase 3) on fake data
/// with the GitHub and GitLab accounts ON: a pull request comments card in
/// Activity that opens the pull request detail, and See All opening All
/// activity with its host filter.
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
        let seeAll = app.buttons["now.widget.activity.seeAll"].firstMatch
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

    /// The comment card opens the pull request detail (the read-only
    /// comments screen is gone).
    func testOpeningTheCommentCardShowsThePullRequestDetail() {
        app = launch()

        XCTAssertTrue(element("today.section.activity").waitForExistence(timeout: 60), "Today")
        let card = app.buttons["today.card.pull_request_comments"].firstMatch
        XCTAssertTrue(scrollTo(card), "The comments card")
        card.tap()

        let title = element("codePullRequestDetail.title")
        XCTAssertTrue(title.waitForExistence(timeout: 15), "The pull request detail")
        XCTAssertTrue(waitForLabel(of: title, containing: "Bump version", timeout: 10), "Pull request #42: \(title.label)")
        XCTAssertFalse(element("pullRequestComments.header").exists, "Not the old comments screen")
    }

    // MARK: - Helpers

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeCodeHosts", "github,gitlab",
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
}
