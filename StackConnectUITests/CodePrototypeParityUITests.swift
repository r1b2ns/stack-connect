import XCTest

/// Parity with the prototype (plan `code-repositories-and-feed.md`, phase 7):
/// one test per board × host variant (Repositories, Main, PullRequests,
/// PullRequestDetail, Issues and Feed on GitHub, GitLab and Azure DevOps;
/// IssueDetail, NewIssue, Release, Push and RunDetail once), asserting the
/// board's key elements on fake data with every code flag ON, plus the
/// three new flags OFF (no chips, no action row, no Issues row, no bell).
/// Each test writes a screenshot `<Board>-<host>.png` to `STACK_SHOTS_DIR`
/// when set (`TEST_RUNNER_STACK_SHOTS_DIR` on the xcodebuild command line).
final class CodePrototypeParityUITests: XCTestCase {

    private enum Host: String {
        case gh, gl, az
    }

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Repositories

    /// Mine / Watching / Starred, search, the bell with its badge.
    func testRepositoriesGitHub() {
        launch(.gh)
        openAccount(.gh)
        assertScopes(["Mine", "Watching", "Starred"])
        assertBell()
        XCTAssertTrue(app.searchFields.firstMatch.exists, "Search repositories")
        shot("Repositories-gh")
    }

    func testRepositoriesGitLab() {
        launch(.gl)
        openAccount(.gl)
        assertScopes(["Mine", "Watching", "Starred"])
        assertBell()
        shot("Repositories-gl")
    }

    /// Azure DevOps: no stars, watching nor public search, so no chips.
    func testRepositoriesAzureDevOps() {
        launch(.az)
        openAccount(.az)
        XCTAssertFalse(app.element("codeRepositoryList.scopes").exists, "No chips on Azure DevOps")
        assertBell()
        XCTAssertTrue(app.searchFields.firstMatch.exists, "Search in the organization")
        shot("Repositories-az")
    }

    // MARK: - Main (repository home)

    func testMainGitHub() { tourHome(.gh) }
    func testMainGitLab() { tourHome(.gl) }
    func testMainAzureDevOps() { tourHome(.az) }

    // MARK: - PullRequests

    func testPullRequestsGitHub() { tourPullRequests(.gh) }
    func testPullRequestsGitLab() { tourPullRequests(.gl) }
    func testPullRequestsAzureDevOps() { tourPullRequests(.az) }

    // MARK: - PullRequestDetail

    func testPullRequestDetailGitHub() { tourPullRequestDetail(.gh) }
    func testPullRequestDetailGitLab() { tourPullRequestDetail(.gl) }
    func testPullRequestDetailAzureDevOps() { tourPullRequestDetail(.az) }

    // MARK: - Issues

    func testIssuesGitHub() { tourIssues(.gh) }
    func testIssuesGitLab() { tourIssues(.gl) }
    func testIssuesAzureDevOps() { tourIssues(.az) }

    // MARK: - Feed

    func testFeedGitHub() { tourFeed(.gh) }
    func testFeedGitLab() { tourFeed(.gl) }
    func testFeedAzureDevOps() { tourFeed(.az) }

    // MARK: - Single variant boards

    func testIssueDetail() {
        launch(.gh)
        app.openCodeRepository(repository(.gh))
        openIssues()
        app.buttons["codeIssues.issue.117"].firstMatch.tap()
        let progress = app.element("codeIssueDetail.taskProgress")
        XCTAssertTrue(progress.waitForExistence(timeout: 15), "The detail")
        XCTAssertTrue(progress.label.contains("0 of 5 tasks"), progress.label)
        XCTAssertTrue(app.element("codeIssueDetail.state").label.contains("Open"))
        XCTAssertTrue(app.element("codeIssueDetail.labels").exists, "Labels")
        XCTAssertTrue(app.buttons["codeIssueDetail.task.0"].firstMatch.exists, "The task list")
        shot("IssueDetail-gh")
        app.swipeUp()
        shot("IssueDetail-gh-2")
        app.swipeUp()
        shot("IssueDetail-gh-3")
        XCTAssertTrue(app.element("codeIssueDetail.subIssue.118").exists || app.scrollTo(app.element("codeIssueDetail.subIssue.118")),
                      "Sub-issues")
        XCTAssertTrue(app.scrollTo(app.buttons["codeIssueDetail.close"].firstMatch), "Close as Completed")
        XCTAssertTrue(app.element("codeIssueDetail.commentField").exists, "Comment")
        XCTAssertTrue(app.element("codeIssueDetail.writeNote").exists, "Writes need a token that writes issues")
    }

    func testNewIssue() {
        launch(.gh)
        app.openCodeRepository(repository(.gh))
        openIssues()
        app.buttons["codeIssues.new"].firstMatch.tap()
        XCTAssertTrue(app.element("codeNewIssue.title").waitForExistence(timeout: 10))
        XCTAssertTrue(app.element("codeNewIssue.repository").exists, "Repository")
        XCTAssertTrue(app.element("codeNewIssue.mode").exists, "Write / Preview")
        XCTAssertTrue(app.buttons["codeNewIssue.label.bug"].firstMatch.exists, "Labels")
        XCTAssertTrue(app.element("codeNewIssue.assignee").exists, "Assignee")
        XCTAssertFalse(app.buttons["codeNewIssue.create"].firstMatch.isEnabled, "Create needs a title")
        shot("NewIssue-gh")
    }

    func testRelease() {
        launch(.gh)
        openFeed(.gh)
        let release = app.buttons["codeFeed.event.github.feed.release"]
        XCTAssertTrue(release.waitForExistence(timeout: 15))
        release.tap()
        XCTAssertTrue(app.element("codeReleaseDetail.header").waitForExistence(timeout: 15), "The release")
        XCTAssertTrue(app.element("codeReleaseDetail.notes").exists, "Notes")
        shot("Release-gh")
        XCTAssertTrue(app.scrollTo(app.element("codeReleaseDetail.asset")), "Files")
        // The tag row sits at the end of a short list: present once
        // scrolled (hittable can lag behind the last swipe's deceleration).
        let tag = app.element("codeReleaseDetail.tag")
        app.scrollTo(tag)
        XCTAssertTrue(tag.waitForExistence(timeout: 5), "The tag")
        app.swipeUp()
        shot("Release-gh-2")
    }

    func testPush() {
        launch(.gh)
        openFeed(.gh)
        let push = app.buttons["codeFeed.event.github.feed.push"]
        XCTAssertTrue(app.scrollTo(push), "The push event")
        push.tap()
        XCTAssertTrue(app.element("codePush.headline").waitForExistence(timeout: 15), "The Push screen")
        XCTAssertTrue(waitForLabel(of: app.element("codePush.headline"), containing: "pushed 3 commits to", timeout: 10))
        XCTAssertTrue(app.element("codePush.checks").exists, "The head commit's CI")
        XCTAssertTrue(app.element("codePush.viewRun").exists, "View Run")
        shot("Push-gh")
        XCTAssertTrue(app.scrollTo(app.element("codePush.compare")), "Compare")
        app.swipeUp()
        shot("Push-gh-2")
    }

    func testRunDetail() {
        launch(.gh)
        openFeed(.gh)
        openInbox("Notifications")
        let ci = app.buttons["codeFeed.inbox.github.inbox.ci"]
        XCTAssertTrue(ci.waitForExistence(timeout: 10))
        ci.tap()
        XCTAssertTrue(app.element("pipelineRunDetail.status").waitForExistence(timeout: 15), "The run detail")
        let job = app.element("pipelineRunDetail.job.810002-job-tests")
        XCTAssertTrue(job.waitForExistence(timeout: 10), "The failing job")
        XCTAssertTrue(job.isSelected, "Open on the failure")
        XCTAssertTrue(app.element("pipelineRunDetail.restartFailed").exists, "Restart Failed")
        XCTAssertTrue(app.element("pipelineRunDetail.restartAll").exists, "Restart All")
        shot("RunDetail-gh")
        app.swipeUp()
        shot("RunDetail-gh-2")
        XCTAssertTrue(app.scrollTo(app.element("pipelineRunDetail.excerpt")), "The failing step's last lines")
    }

    // MARK: - Flags OFF

    /// `codeDiscovery`, `codeIssues` and `codeFeed` OFF (with `codeBrowsing`
    /// ON): the screens as before this plan, on every host.
    func testFlagsOffGitHub() { assertFlagsOff(.gh) }
    func testFlagsOffGitLab() { assertFlagsOff(.gl) }
    func testFlagsOffAzureDevOps() { assertFlagsOff(.az) }

    private func assertFlagsOff(_ host: Host) {
        app = CodeNavigationUITest.launch(codeBrowsing: true, ciWrites: true, gitlab: host == .gl, azureDevOps: host == .az)
        openAccount(host)
        XCTAssertFalse(app.element("codeRepositoryList.scopes").exists, "No scope chips")
        XCTAssertFalse(app.buttons["codeRepositoryList.feedBell"].exists, "No bell")
        shot("FlagsOff-\(host.rawValue)-list")
        app.buttons["codeRepository.\(repository(host))"].tap()
        XCTAssertTrue(app.element("codeRepositoryHome.branch").waitForExistence(timeout: 15), "The home")
        XCTAssertFalse(app.element("codeRepositoryHome.actions").exists, "No action row")
        XCTAssertFalse(app.buttons["codeRepositoryHome.star"].exists)
        XCTAssertFalse(app.buttons["codeRepositoryHome.fork"].exists)
        XCTAssertTrue(app.scrollTo(app.element("codeRepositoryHome.runs")), "The menu")
        XCTAssertFalse(app.element("codeRepositoryHome.issues").exists, "No Issues row")
        shot("FlagsOff-\(host.rawValue)-home")
    }

    // MARK: - Tours

    /// The board's order: actions (Star, Watch, Fork; Fork only on Azure
    /// DevOps), branch, latest run, then Pull / Merge Requests, Issues /
    /// Work Items (NEW), Runs / Pipelines, Releases (NEW), Commits,
    /// Branches, Tags, Contributors (NEW), recent commits, README, Open on
    /// the host. Azure DevOps: no stars, watch, Releases nor Contributors.
    private func tourHome(_ host: Host) {
        launch(host)
        app.openCodeRepository(repository(host))
        XCTAssertTrue(app.element("codeRepositoryHome.branch").waitForExistence(timeout: 15), "The home")
        let fork = app.buttons["codeRepositoryHome.fork"].firstMatch
        XCTAssertTrue(fork.waitForExistence(timeout: 10), "Fork")
        XCTAssertEqual(app.buttons["codeRepositoryHome.star"].firstMatch.exists, host != .az, "Star")
        XCTAssertEqual(app.buttons["codeRepositoryHome.watch"].firstMatch.exists, host != .az, "Watch")
        XCTAssertEqual(app.element("codeRepositoryHome.stars").exists, host != .az, "Stars in the header")
        XCTAssertTrue(app.element("codeRepositoryHome.latestRun").exists, "The latest run")
        shot("Main-\(host.rawValue)")
        let pulls = app.element("codeRepositoryHome.pullRequests")
        XCTAssertTrue(app.scrollTo(pulls))
        XCTAssertTrue(pulls.label.contains(host == .gl ? "Merge Requests" : "Pull Requests"), pulls.label)
        let issues = app.element("codeRepositoryHome.issues")
        XCTAssertTrue(app.scrollTo(issues))
        XCTAssertTrue(issues.label.contains(host == .az ? "Work Items" : "Issues"), issues.label)
        XCTAssertTrue(issues.label.contains("New") || issues.label.contains("NEW"), "The NEW badge: \(issues.label)")
        let runs = app.element("codeRepositoryHome.runs")
        XCTAssertTrue(app.scrollTo(runs))
        XCTAssertTrue(runs.label.contains(host == .gh ? "Actions" : "Pipelines"), runs.label)
        XCTAssertGreaterThan(issues.frame.minY, pulls.frame.minY, "Issues after Pull Requests")
        XCTAssertGreaterThan(runs.frame.minY, issues.frame.minY, "Runs after Issues")
        XCTAssertTrue(app.scrollTo(app.element("codeRepositoryHome.tags")), "Tags")
        XCTAssertEqual(app.element("codeRepositoryHome.releases").exists, host != .az, "Releases")
        if host != .az {
            XCTAssertTrue(app.scrollTo(app.element("codeRepositoryHome.contributors")), "Contributors")
        } else {
            XCTAssertFalse(app.element("codeRepositoryHome.contributors").exists, "No Contributors on Azure DevOps")
        }
        XCTAssertTrue(app.scrollTo(app.element("codeRepositoryHome.readFullReadme")), "The README")
        app.scrollBackTo(app.element("codeRepositoryHome.branch"))
        app.swipeUp()
        shot("Main-\(host.rawValue)-2")
        app.swipeUp()
        shot("Main-\(host.rawValue)-3")
        app.swipeUp()
        shot("Main-\(host.rawValue)-4")
    }

    private func tourPullRequests(_ host: Host) {
        launch(host)
        app.openCodeRepository(repository(host))
        app.openPullRequests()
        XCTAssertTrue(app.navigationBars[host == .gl ? "Merge Requests" : "Pull Requests"].exists, "The host's name")
        for chip in ["All", "To Review", "Mine", "Closed"] {
            XCTAssertTrue(app.pullRequestsFilter(chip).waitForExistence(timeout: 10), "The \(chip) chip")
        }
        let row = app.pullRequestRow(CodePullRequestUITest.tagsPullRequest)
        XCTAssertTrue(row.label.contains(host == .gh ? "#48" : "!48"), "The host's number form: \(row.label)")
        XCTAssertTrue(row.label.contains("Your Review Pending"), row.label)
        shot("PullRequests-\(host.rawValue)")
        app.pullRequestsFilter("Closed").tap()
        XCTAssertTrue(app.element("codePullRequests.empty").waitForExistence(timeout: 5), "Nothing closed recently (fake data)")
        XCTAssertFalse(row.exists, "No open pull request under Closed")
        shot("PullRequests-\(host.rawValue)-closed")
    }

    private func tourPullRequestDetail(_ host: Host) {
        launch(host)
        app.openCodeRepository(repository(host))
        app.openPullRequests()
        app.openPullRequest(CodePullRequestUITest.tagsPullRequest)
        let reference = host == .gh ? "#48" : "!48"
        XCTAssertTrue(app.navigationBars[reference].exists, "\(reference) in the navigation bar")
        let merge = app.buttons["codePullRequestDetail.merge"].firstMatch
        XCTAssertTrue(merge.waitForExistence(timeout: 10), "Merge / Complete")
        XCTAssertTrue(merge.label.contains(host == .az ? "Complete" : "Merge"), merge.label)
        shot("PullRequestDetail-\(host.rawValue)")
        app.swipeUp()
        shot("PullRequestDetail-\(host.rawValue)-2")
        app.swipeDown()
        app.swipeDown()
        app.buttons["codePullRequestDetail.review"].firstMatch.tap()
        XCTAssertTrue(app.element("codeReview.sheet").waitForExistence(timeout: 10), "The review sheet")
        XCTAssertTrue(app.verdict("comment").exists)
        XCTAssertTrue(app.verdict("approve").exists)
        XCTAssertTrue(app.verdict("requestChanges").label.hasPrefix(host == .az ? "Reject" : "Request Changes"),
                      app.verdict("requestChanges").label)
        // Azure DevOps votes: Approve with Suggestions (5), Wait for Author (−5).
        XCTAssertEqual(app.verdict("approveWithSuggestions").exists, host == .az, "Approve with Suggestions")
        XCTAssertEqual(app.verdict("waitForAuthor").exists, host == .az, "Wait for Author")
        shot("PullRequestDetail-\(host.rawValue)-review")
        if host == .az {
            app.verdict("waitForAuthor").tap()
            let submit = app.buttons["codeReview.sheet.submit"].firstMatch
            XCTAssertTrue(waitForLabel(of: submit, containing: "Wait for Author", timeout: 5), submit.label)
            submit.tap()
            XCTAssertTrue(app.element("codeReview.sheet.sent").waitForExistence(timeout: 15), "Vote sent")
            app.buttons["codeReview.sheet.sentButton"].firstMatch.tap()
            let you = app.reviewerRow("You")
            XCTAssertTrue(app.scrollTo(you), "You among the reviewers")
            XCTAssertTrue(waitForLabel(of: you, containing: "Waiting for Author", timeout: 15), you.label)
            shot("PullRequestDetail-az-voted")
        }
    }

    private func tourIssues(_ host: Host) {
        launch(host)
        app.openCodeRepository(repository(host))
        openIssues()
        XCTAssertTrue(app.navigationBars[host == .az ? "Work Items" : "Issues"].exists)
        XCTAssertTrue(app.buttons["codeIssues.new"].firstMatch.exists, "+ New")
        let chips = host == .az ? ["assignedToMe", "active", "new", "resolved"] : ["open", "assignedToMe", "mine", "closed"]
        for chip in chips {
            XCTAssertTrue(app.buttons["codeIssues.filter.\(chip)"].firstMatch.waitForExistence(timeout: 10), "The \(chip) chip")
        }
        if host == .az {
            XCTAssertFalse(app.buttons["codeIssues.filter.open"].firstMatch.exists, "No GitHub chips on Azure DevOps")
            XCTAssertTrue(app.buttons["codeIssues.filter.assignedToMe"].firstMatch.label.hasPrefix("Assigned to Me · 2"),
                          app.buttons["codeIssues.filter.assignedToMe"].firstMatch.label)
            XCTAssertTrue(app.buttons["codeIssues.issue.4821"].firstMatch.waitForExistence(timeout: 10), "Bug 4821")
            shot("Issues-az")
            app.buttons["codeIssues.filter.resolved"].firstMatch.tap()
            XCTAssertTrue(app.buttons["codeIssues.issue.4655"].firstMatch.waitForExistence(timeout: 5), "The resolved bug")
            XCTAssertFalse(app.buttons["codeIssues.issue.4821"].firstMatch.exists)
            shot("Issues-az-resolved")
        } else {
            XCTAssertTrue(app.buttons["codeIssues.filter.open"].firstMatch.label.contains("Open · 4"))
            XCTAssertTrue(app.buttons["codeIssues.issue.117"].firstMatch.exists)
            shot("Issues-\(host.rawValue)")
        }
    }

    private func tourFeed(_ host: Host) {
        launch(host)
        openAccount(host)
        shot("Feed-\(host.rawValue)-bell")
        let bell = app.buttons["codeRepositoryList.feedBell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 10), "The bell")
        bell.tap()
        if host == .az {
            // Pending only: no Activity, no read state.
            XCTAssertTrue(app.element("codeFeed.inbox.header").waitForExistence(timeout: 15), "Pending")
            XCTAssertTrue(waitForLabel(of: app.element("codeFeed.inbox.header"), containing: "Pending · 4", timeout: 5))
            XCTAssertFalse(app.element("codeFeed.tabs").exists)
            XCTAssertFalse(app.buttons["codeFeed.readAll"].exists)
            for chip in ["all", "review", "myPullRequests", "workItems", "builds"] {
                XCTAssertTrue(app.buttons["codeFeed.inboxFilter.\(chip)"].exists, "The \(chip) chip")
            }
            shot("Feed-az")
            return
        }
        XCTAssertTrue(app.element("codeFeed.tabs").waitForExistence(timeout: 15), "The Feed")
        for chip in ["all", "pullRequests", "releases"] {
            XCTAssertTrue(app.buttons["codeFeed.filter.\(chip)"].waitForExistence(timeout: 10), "The \(chip) chip")
        }
        XCTAssertEqual(app.buttons["codeFeed.filter.starsAndForks"].exists, host == .gh, "Stars and forks (GitHub)")
        let prefix = host == .gh ? "github" : "gitlab"
        XCTAssertTrue(app.buttons["codeFeed.event.\(prefix).feed.merged"].waitForExistence(timeout: 10), "A merged pull request")
        shot("Feed-\(host.rawValue)")
        openInbox(host == .gl ? "To-Do" : "Notifications")
        let readAll = app.buttons["codeFeed.readAll"]
        XCTAssertTrue(readAll.waitForExistence(timeout: 10))
        XCTAssertEqual(readAll.label, host == .gl ? "Mark All Done" : "Read All")
        XCTAssertTrue(app.buttons["codeFeed.inbox.\(prefix).inbox.review"].waitForExistence(timeout: 10), "Review requested")
        XCTAssertEqual(app.buttons["codeFeed.inboxFilter.participating"].exists, host == .gh, "Participating (GitHub)")
        shot("Feed-\(host.rawValue)-inbox")
    }

    // MARK: - Helpers

    private func launch(_ host: Host) {
        app = CodeNavigationUITest.launch(codeBrowsing: true, ciWrites: true, discovery: true, issues: true, feed: true,
                                          gitlab: host == .gl, azureDevOps: host == .az)
    }

    private func repository(_ host: Host) -> String {
        switch host {
        case .gh: return CodeNavigationUITest.githubRepository
        case .gl: return CodeNavigationUITest.gitlabRepository
        case .az: return CodePullRequestUITest.azureRepository
        }
    }

    private func openAccount(_ host: Host, file: StaticString = #filePath, line: UInt = #line) {
        let accounts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row of Home", file: file, line: line)
        accounts.tap()
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Northwind Labs, Personal Access Token")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "The fake code host account", file: file, line: line)
        account.tap()
        XCTAssertTrue(app.buttons["codeRepository.\(repository(host))"].waitForExistence(timeout: 15), "The repository list",
                      file: file, line: line)
    }

    /// The scope chips, in order, with their counts ("Mine · 3").
    private func assertScopes(_ titles: [String], file: StaticString = #filePath, line: UInt = #line) {
        let ids = ["mine", "watching", "starred"]
        var previousX: CGFloat = -1
        for (id, title) in zip(ids, titles) {
            let chip = app.buttons["codeRepositoryList.scope.\(id)"]
            XCTAssertTrue(chip.waitForExistence(timeout: 15), "The \(title) chip", file: file, line: line)
            XCTAssertTrue(chip.label.hasPrefix("\(title) · "), chip.label, file: file, line: line)
            XCTAssertGreaterThan(chip.frame.minX, previousX, "\(title) in order", file: file, line: line)
            previousX = chip.frame.minX
        }
    }

    private func assertBell(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons["codeRepositoryList.feedBell"].waitForExistence(timeout: 10), "The bell", file: file, line: line)
        // The system toolbar badge on iOS 26 has no identifier: the bell's
        // VoiceOver value carries the unread count on every version.
        let unread = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "unread"),
                                               object: app.buttons["codeRepositoryList.feedBell"])
        XCTAssertEqual(XCTWaiter().wait(for: [unread], timeout: 10), .completed, "The unread badge", file: file, line: line)
    }

    private func openFeed(_ host: Host, file: StaticString = #filePath, line: UInt = #line) {
        openAccount(host, file: file, line: line)
        let bell = app.buttons["codeRepositoryList.feedBell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 10), "The bell", file: file, line: line)
        bell.tap()
    }

    private func openInbox(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let segment = app.segmentedControls["codeFeed.tabs"].buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(segment.waitForExistence(timeout: 10), "The \(title) segment", file: file, line: line)
        segment.tap()
        XCTAssertTrue(app.element("codeFeed.inbox.header").waitForExistence(timeout: 15), "The inbox", file: file, line: line)
    }

    private func openIssues(file: StaticString = #filePath, line: UInt = #line) {
        let row = app.element("codeRepositoryHome.issues")
        XCTAssertTrue(app.scrollTo(row), "The Issues row", file: file, line: line)
        row.tap()
        XCTAssertTrue(app.element("codeIssues.filters").waitForExistence(timeout: 15), "The Issues list", file: file, line: line)
    }

    /// Attaches a screenshot; also writes it to `STACK_SHOTS_DIR` when set.
    private func shot(_ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["STACK_SHOTS_DIR"], !directory.isEmpty {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try? screenshot.pngRepresentation.write(to: url)
        }
    }
}
