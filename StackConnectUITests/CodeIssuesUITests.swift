import XCTest

/// Issues / Work items (plan `code-repositories-and-feed.md`, phase 5) on
/// fake data with `codeBrowsing` and `codeIssues` ON: the home's menu order
/// and Issues row, the list's chips, the detail's task toggle, comment and
/// close / reopen, a new issue to "Issue #120 Created", Azure DevOps work
/// items, GitLab's read-only token, and no Issues row with the flag OFF.
final class CodeIssuesUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - GitHub

    func testHomeMenuFollowsTheBoardOrder() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, issues: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        let ids = ["pullRequests", "issues", "runs", "releases", "commits", "branches", "tags", "contributors"]
        let rows = ids.map { app.element("codeRepositoryHome.\($0)") }
        XCTAssertTrue(app.scrollTo(rows[0]), "The menu")
        let issues = rows[1]
        XCTAssertTrue(waitForLabel(of: issues, containing: "4 open", timeout: 15), issues.label)
        XCTAssertTrue(issues.label.contains("NEW") || issues.label.contains("New"), issues.label)
        attachScreenshot("github-home-menu")
        // Each row sits below the previous one (scrolling as needed).
        for (index, row) in rows.enumerated() {
            XCTAssertTrue(app.scrollTo(row), "Row \(ids[index])")
            if index > 0, rows[index - 1].isHittable {
                XCTAssertGreaterThan(row.frame.minY, rows[index - 1].frame.minY, "\(ids[index]) after \(ids[index - 1])")
            }
        }
    }

    func testGitHubListChipsDetailTaskCommentCloseAndReopen() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, issues: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        openIssues()

        XCTAssertTrue(app.buttons["codeIssues.filter.open"].firstMatch.label.contains("Open · 4"))
        XCTAssertTrue(app.buttons["codeIssues.issue.117"].firstMatch.exists)
        attachScreenshot("github-issues-open")

        app.buttons["codeIssues.filter.closed"].firstMatch.tap()
        XCTAssertTrue(app.buttons["codeIssues.issue.90"].firstMatch.waitForExistence(timeout: 5), "A closed issue")
        XCTAssertFalse(app.buttons["codeIssues.issue.117"].firstMatch.exists)
        attachScreenshot("github-issues-closed")
        app.buttons["codeIssues.filter.assignedToMe"].firstMatch.tap()
        XCTAssertTrue(app.buttons["codeIssues.issue.117"].firstMatch.waitForExistence(timeout: 5), "Assigned to me")
        app.buttons["codeIssues.filter.open"].firstMatch.tap()

        app.buttons["codeIssues.issue.117"].firstMatch.tap()
        let progress = app.element("codeIssueDetail.taskProgress")
        XCTAssertTrue(progress.waitForExistence(timeout: 15), "The detail")
        XCTAssertTrue(progress.label.contains("0 of 5 tasks"), progress.label)
        attachScreenshot("github-issue-detail")

        // Check a task: the count follows.
        let task = app.buttons["codeIssueDetail.task.0"].firstMatch
        XCTAssertTrue(app.scrollTo(task), "The first task")
        task.tap()
        XCTAssertTrue(waitForLabel(of: progress, containing: "1 of 5 tasks", timeout: 10), progress.label)
        attachScreenshot("github-issue-task-checked")

        // Comment.
        let field = app.element("codeIssueDetail.commentField")
        XCTAssertTrue(app.scrollTo(field), "The comment field")
        field.tap()
        field.typeText("Taking the API part today.")
        app.buttons["codeIssueDetail.sendComment"].firstMatch.tap()
        let comment = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Taking the API part today.")).firstMatch
        XCTAssertTrue(comment.waitForExistence(timeout: 10), "The comment")
        // Regression: the field came back focused after the send and the
        // keyboard covered Reopen.
        XCTAssertTrue(waitForDisappearance(of: app.keyboards.firstMatch, timeout: 5), "The keyboard goes after sending")
        attachScreenshot("github-issue-commented")

        // Close as completed, then reopen.
        let close = app.buttons["codeIssueDetail.close"].firstMatch
        XCTAssertTrue(app.scrollTo(close), "Close as Completed")
        XCTAssertTrue(app.buttons["codeIssueDetail.closeNotPlanned"].exists, "Close as Not Planned on GitHub")
        close.tap()
        let reopen = app.buttons["codeIssueDetail.reopen"].firstMatch
        XCTAssertTrue(reopen.waitForExistence(timeout: 10), "Reopen")
        let state = app.element("codeIssueDetail.state")
        XCTAssertTrue(app.scrollBackTo(state))
        XCTAssertTrue(state.label.contains("Closed"), state.label)
        attachScreenshot("github-issue-closed")
        XCTAssertTrue(app.scrollTo(reopen))
        reopen.tap()
        XCTAssertTrue(app.buttons["codeIssueDetail.close"].firstMatch.waitForExistence(timeout: 10), "Open again")
        XCTAssertTrue(app.scrollBackTo(state))
        XCTAssertTrue(state.label.contains("Open"), state.label)
    }

    func testSubIssueOpensItsDetail() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, issues: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        openIssues()
        app.buttons["codeIssues.issue.117"].firstMatch.tap()

        let sub = app.buttons["codeIssueDetail.subIssue.118"].firstMatch
        XCTAssertTrue(app.scrollTo(sub), "The sub-issue")
        sub.tap()
        let title = app.staticTexts["Spike: park service API"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "The sub-issue's detail")
    }

    func testNewIssueIsCreatedAndOpens() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, issues: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        openIssues()

        app.buttons["codeIssues.new"].firstMatch.tap()
        let create = app.buttons["codeNewIssue.create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10), "The New Issue sheet")
        XCTAssertFalse(create.isEnabled, "Needs a title")
        let title = app.element("codeNewIssue.title")
        title.tap()
        title.typeText("Kyoto sync crashes in background task")
        app.buttons["codeNewIssue.taskList"].firstMatch.tap()
        app.buttons["codeNewIssue.bold"].firstMatch.tap()
        let bug = app.buttons["codeNewIssue.label.bug"].firstMatch
        XCTAssertTrue(app.scrollTo(bug), "The bug label")
        bug.tap()
        attachScreenshot("github-new-issue-form")

        let preview = app.buttons["Preview"].firstMatch
        XCTAssertTrue(app.scrollBackTo(preview), "Write / Preview")
        preview.tap()
        XCTAssertTrue(app.element("codeNewIssue.preview").waitForExistence(timeout: 5), "The preview")
        attachScreenshot("github-new-issue-preview")

        XCTAssertTrue(create.isEnabled)
        create.tap()
        let created = app.staticTexts["Issue #120 Created"].firstMatch
        XCTAssertTrue(created.waitForExistence(timeout: 10), "Created")
        attachScreenshot("github-new-issue-created")
        app.buttons["codeNewIssue.createdButton"].firstMatch.tap()

        let header = app.staticTexts["Kyoto sync crashes in background task"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 10), "The new issue's detail")
        app.goBack()
        XCTAssertTrue(app.buttons["codeIssues.issue.120"].firstMatch.waitForExistence(timeout: 10), "Listed")
        XCTAssertTrue(waitForLabel(of: app.buttons["codeIssues.filter.open"].firstMatch, containing: "Open · 5", timeout: 10))
    }

    // MARK: - Azure DevOps

    func testAzureWorkItemsListAndDetail() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, issues: true, azureDevOps: true)
        app.openCodeRepository(CodePullRequestUITest.azureRepository)

        let row = app.element("codeRepositoryHome.issues")
        XCTAssertTrue(app.scrollTo(row), "The Work Items row")
        XCTAssertTrue(row.label.contains("Work Items"), row.label)
        row.tap()

        let bug = app.buttons["codeIssues.issue.4821"].firstMatch
        XCTAssertTrue(bug.waitForExistence(timeout: 15), "A work item")
        XCTAssertTrue(bug.label.contains("Bug 4821"), bug.label)
        XCTAssertTrue(bug.label.contains("Active"), bug.label)
        attachScreenshot("azure-work-items")

        bug.tap()
        let type = app.element("codeIssueDetail.type")
        XCTAssertTrue(type.waitForExistence(timeout: 10), "The type row")
        XCTAssertTrue(type.label.contains("Bug"), type.label)
        XCTAssertTrue(app.element("codeIssueDetail.area").exists, "Area")
        attachScreenshot("azure-work-item-detail")

        let close = app.buttons["codeIssueDetail.close"].firstMatch
        XCTAssertTrue(app.scrollTo(close))
        XCTAssertTrue(close.label.contains("Close Work Item"), close.label)
        XCTAssertFalse(app.buttons["codeIssueDetail.closeNotPlanned"].exists, "No close reason on Azure DevOps")
        close.tap()
        XCTAssertTrue(app.buttons["codeIssueDetail.reopen"].firstMatch.waitForExistence(timeout: 10))
        let state = app.element("codeIssueDetail.state")
        XCTAssertTrue(app.scrollBackTo(state))
        XCTAssertTrue(state.label.contains("Closed"), state.label)
    }

    func testAzureNewWorkItemTakesAType() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, issues: true, azureDevOps: true)
        app.openCodeRepository(CodePullRequestUITest.azureRepository)
        openIssues()

        app.buttons["codeIssues.new"].firstMatch.tap()
        let title = app.element("codeNewIssue.title")
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(app.element("codeNewIssue.type").exists, "The type picker")
        title.tap()
        title.typeText("Closure banner")
        attachScreenshot("azure-new-work-item")
        app.buttons["codeNewIssue.create"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Work Item 4822 Created"].firstMatch.waitForExistence(timeout: 10))
    }

    // MARK: - GitLab (read-only token)

    func testGitLabReadOnlyTokenOnAWrite() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, issues: true, gitlab: true)
        app.openCodeRepository(CodeNavigationUITest.gitlabRepository)
        openIssues()

        app.buttons["codeIssues.issue.117"].firstMatch.tap()
        let progress = app.element("codeIssueDetail.taskProgress")
        XCTAssertTrue(progress.waitForExistence(timeout: 15))
        let task = app.buttons["codeIssueDetail.task.0"].firstMatch
        XCTAssertTrue(app.scrollTo(task))
        task.tap()

        XCTAssertTrue(app.staticTexts["This Token Only Reads"].firstMatch.waitForExistence(timeout: 10), "The read-only sheet")
        XCTAssertTrue(app.buttons["permissionNeeded.primary"].firstMatch.exists, "Update Token")
        attachScreenshot("gitlab-issue-read-only")
        app.buttons["permissionNeeded.secondary"].firstMatch.tap()
        XCTAssertTrue(app.scrollBackTo(progress))
        XCTAssertTrue(progress.label.contains("0 of 5 tasks"), "Rolled back: \(progress.label)")

        // New Issue knows: the banner, Create off.
        app.goBack()
        app.buttons["codeIssues.new"].firstMatch.tap()
        XCTAssertTrue(app.element("codeNewIssue.readOnly").waitForExistence(timeout: 10), "The banner")
        XCTAssertFalse(app.buttons["codeNewIssue.create"].firstMatch.isEnabled)
        attachScreenshot("gitlab-new-issue-read-only")
    }

    // MARK: - Flag OFF

    func testNoIssuesRowWithTheFlagOff() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, issues: false)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        XCTAssertTrue(app.scrollTo(app.element("codeRepositoryHome.runs")), "The menu")
        XCTAssertFalse(app.element("codeRepositoryHome.issues").exists)
    }

    // MARK: - Helpers

    private func openIssues(file: StaticString = #filePath, line: UInt = #line) {
        let row = app.element("codeRepositoryHome.issues")
        XCTAssertTrue(app.scrollTo(row), "The Issues row", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.element("codeIssues.filters").waitForExistence(timeout: 15), "The Issues list", file: file, line: line)
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
