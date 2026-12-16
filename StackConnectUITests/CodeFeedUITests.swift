import XCTest

/// The Feed (plan `code-repositories-and-feed.md`, phase 6) on fake data:
/// the bell with its unread count on the account repository list, GitHub's
/// Activity chips and taps (pull request, push), Notifications taps (review
/// requested → the review sheet, CI failed → the failing job, release →
/// Release), Read All clearing the badge, GitLab's To-Do (its fake token only
/// reads: Mark All Done asks for a new token), Azure DevOps' Pending without
/// Activity, and no bell with `codeFeed` OFF.
final class CodeFeedUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Flag

    func testNoBellWithTheFlagOff() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, feed: false)
        openAccount(waitingFor: CodeNavigationUITest.githubRepository)
        XCTAssertFalse(app.element("codeRepositoryList.feedBell").exists, "No bell without codeFeed")
    }

    // MARK: - GitHub

    func testGitHubActivityChipsAndPullRequestTap() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, feed: true)
        openAccount(waitingFor: CodeNavigationUITest.githubRepository)
        let bell = app.buttons["codeRepositoryList.feedBell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 10), "The bell")
        // The badge is the system toolbar badge on iOS 26 (no identifier):
        // the bell's VoiceOver value carries the count on every version.
        XCTAssertTrue(waitForValue(of: bell, containing: "4 unread", timeout: 10), "Four unread notifications")
        saveShot("github-repositories-bell")
        bell.tap()

        let merged = app.buttons["codeFeed.event.github.feed.merged"]
        XCTAssertTrue(merged.waitForExistence(timeout: 15), "The Activity")
        XCTAssertTrue(app.buttons["codeFeed.event.github.feed.release"].exists)
        saveShot("github-activity")

        app.buttons["codeFeed.filter.releases"].tap()
        XCTAssertTrue(app.buttons["codeFeed.event.github.feed.release"].waitForExistence(timeout: 5), "A release")
        XCTAssertFalse(merged.exists, "No pull request under Releases")

        app.buttons["codeFeed.filter.starsAndForks"].tap()
        XCTAssertTrue(app.buttons["codeFeed.event.github.feed.star"].waitForExistence(timeout: 5), "A star")
        XCTAssertFalse(app.buttons["codeFeed.event.github.feed.release"].exists)

        app.buttons["codeFeed.filter.pullRequests"].tap()
        XCTAssertTrue(merged.waitForExistence(timeout: 5), "A merged pull request")
        XCTAssertTrue(app.buttons["codeFeed.event.github.feed.push"].exists, "Pushes ride with pull requests")
        XCTAssertFalse(app.buttons["codeFeed.event.github.feed.star"].exists)

        app.buttons["codeFeed.filter.all"].tap()
        // The fake catalog has the open #42 in full (the merged #40 isn't).
        let opened = app.buttons["codeFeed.event.github.feed.opened"]
        XCTAssertTrue(opened.waitForExistence(timeout: 5))
        opened.tap()
        XCTAssertTrue(app.element("codePullRequestDetail.title").waitForExistence(timeout: 15), "The pull request detail")
        XCTAssertTrue(waitForLabel(of: app.element("codePullRequestDetail.title"), containing: "Bump version", timeout: 10))
        app.goBack()

        // A comment: the conversation scrolled to it.
        let comment = app.buttons["codeFeed.event.github.feed.comment"]
        XCTAssertTrue(comment.waitForExistence(timeout: 5))
        comment.tap()
        XCTAssertTrue(app.element("codePullRequestDetail.comment.issue.9002").waitForExistence(timeout: 15), "The comment")
        saveShot("github-pr-comment")
    }

    func testGitHubPushOpensThePushScreen() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, feed: true)
        openFeed()
        let push = app.buttons["codeFeed.event.github.feed.push"]
        XCTAssertTrue(app.scrollTo(push), "The push event")
        push.tap()
        XCTAssertTrue(app.element("codePush.headline").waitForExistence(timeout: 15), "The Push screen")
        XCTAssertTrue(waitForLabel(of: app.element("codePush.headline"), containing: "pushed 3 commits to", timeout: 10))
        XCTAssertTrue(app.element("codePush.compare").waitForExistence(timeout: 10), "Compare")
        saveShot("github-push")
    }

    func testGitHubNotificationsRouteAndMarkRead() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, ciWrites: true, feed: true)
        openFeed()
        openInbox()
        XCTAssertTrue(waitForLabel(of: app.element("codeFeed.inbox.header"), containing: "4", timeout: 10), "Unread · 4")
        saveShot("github-notifications")

        // Review requested: the pull request with the review sheet open.
        app.buttons["codeFeed.inbox.github.inbox.review"].tap()
        XCTAssertTrue(app.element("codeReview.sheet").waitForExistence(timeout: 20), "The review sheet")
        saveShot("github-review-requested")
        app.element("codeReview.sheet.cancel").tap()
        app.goBack()
        // Read on tap: one unread less.
        XCTAssertTrue(waitForLabel(of: app.element("codeFeed.inbox.header"), containing: "3", timeout: 10), "Unread · 3")

        // CI failed: the run with the failing job open.
        let ci = app.buttons["codeFeed.inbox.github.inbox.ci"]
        XCTAssertTrue(ci.waitForExistence(timeout: 5))
        ci.tap()
        XCTAssertTrue(app.element("pipelineRunDetail.status").waitForExistence(timeout: 15), "The run detail")
        let job = app.element("pipelineRunDetail.job.810002-job-tests")
        XCTAssertTrue(job.waitForExistence(timeout: 10), "The failing job")
        XCTAssertTrue(app.element("pipelineRunDetail.restartFailed").exists, "Restart Failed")
        XCTAssertTrue(job.isSelected, "Open")
        saveShot("github-ci-failed")
        XCTAssertTrue(app.scrollTo(app.element("pipelineRunDetail.excerpt")), "Its failing step's last lines")
        app.goBack()

        // Release.
        let release = app.buttons["codeFeed.inbox.github.inbox.release"]
        XCTAssertTrue(release.waitForExistence(timeout: 5))
        release.tap()
        XCTAssertTrue(app.element("codeReleaseDetail.header").waitForExistence(timeout: 15), "The release")
    }

    func testGitHubReadAllClearsTheBadge() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, feed: true)
        openFeed()
        openInbox()
        let readAll = app.buttons["codeFeed.readAll"]
        XCTAssertTrue(readAll.waitForExistence(timeout: 10))
        readAll.tap()
        XCTAssertTrue(app.element("codeFeed.inbox.empty").waitForExistence(timeout: 10), "All caught up")
        XCTAssertFalse(readAll.isEnabled, "Nothing left to read")
        saveShot("github-read-all")
        app.goBack()
        XCTAssertTrue(app.buttons["codeRepositoryList.feedBell"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.element("codeRepositoryList.feedBadge").exists, "No badge once all is read")
        XCTAssertFalse((app.buttons["codeRepositoryList.feedBell"].value as? String ?? "").contains("unread"), "No unread count once all is read")
    }

    // MARK: - GitLab

    func testGitLabToDoOnlyReads() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, feed: true, gitlab: true)
        openAccount(waitingFor: CodeNavigationUITest.gitlabRepository)
        let bell = app.buttons["codeRepositoryList.feedBell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        bell.tap()
        XCTAssertTrue(app.buttons["codeFeed.event.gitlab.feed.merged"].waitForExistence(timeout: 15), "The starred projects' activity")
        saveShot("gitlab-activity")
        openInbox(title: "To-Do")
        XCTAssertTrue(app.buttons["codeFeed.inbox.gitlab.inbox.review"].waitForExistence(timeout: 10), "A To-Do")
        XCTAssertTrue(app.buttons["codeFeed.inboxFilter.unread"].label.contains("Pending"), "GitLab's chips")
        XCTAssertFalse(app.buttons["codeFeed.inboxFilter.participating"].exists, "No Participating on GitLab")
        saveShot("gitlab-todo")
        let markAll = app.buttons["codeFeed.readAll"]
        XCTAssertEqual(markAll.label, "Mark All Done")
        markAll.tap()
        XCTAssertTrue(app.element("permissionNeeded.permission").waitForExistence(timeout: 10), "This token only reads")
        saveShot("gitlab-read-only")
    }

    // MARK: - Azure DevOps

    func testAzureDevOpsPendingWithoutActivity() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, feed: true, azureDevOps: true)
        openAccount(waitingFor: "northwind/Mobile/Trailhead")
        let bell = app.buttons["codeRepositoryList.feedBell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        bell.tap()
        XCTAssertTrue(app.buttons["codeFeed.inbox.azureDevOps.inbox.review"].waitForExistence(timeout: 15), "Pending")
        XCTAssertFalse(app.element("codeFeed.tabs").exists, "No Activity on Azure DevOps")
        XCTAssertFalse(app.buttons["codeFeed.readAll"].exists, "No read state")
        XCTAssertTrue(waitForLabel(of: app.element("codeFeed.inbox.header"), containing: "Pending · 4", timeout: 5))
        app.buttons["codeFeed.inboxFilter.builds"].tap()
        XCTAssertTrue(app.buttons["codeFeed.inbox.azureDevOps.inbox.build"].waitForExistence(timeout: 5), "A failed build")
        XCTAssertFalse(app.buttons["codeFeed.inbox.azureDevOps.inbox.review"].exists)
        app.buttons["codeFeed.inboxFilter.all"].tap()
        saveShot("azure-pending")
    }

    /// Regression: on iOS 26 the badge was an overlay offset past the bell's
    /// bounds, and the glass capsule the bell shares with the gear cut its
    /// top off. The red badge must show whole (a full capsule's height and
    /// width), next to the bell and below the status bar.
    func testBellBadgeIsNotClipped() {
        // Animations ON: the iOS 26 bar button badge is drawn through a Core
        // Animation transition, and this test reads its pixels.
        app = CodeNavigationUITest.launch(codeBrowsing: true, feed: true, azureDevOps: true, animations: true)
        openAccount(waitingFor: "northwind/Mobile/Trailhead")
        let bell = app.buttons["codeRepositoryList.feedBell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 10), "The bell")
        XCTAssertTrue(waitForValue(of: bell, containing: "4 unread", timeout: 10), "VoiceOver reads the count")
        saveShot("azure-repositories-bell")

        let badge = redBadgeBounds(near: bell.frame)
        XCTAssertNotNil(badge, "A red badge next to the bell")
        guard let badge else { return }
        XCTAssertGreaterThanOrEqual(badge.height, 14, "The whole badge shows, not its lower part (\(badge))")
        XCTAssertGreaterThanOrEqual(badge.width, 14, "The whole badge shows (\(badge))")
        let statusBar = app.statusBars.firstMatch
        let topLimit = statusBar.exists ? statusBar.frame.maxY : 0
        XCTAssertGreaterThanOrEqual(badge.minY, topLimit, "Below the status bar")

        if #available(iOS 26, *) {
            // The system badge rides above the glass: a cut one ends flat on
            // the bell's container top.
            XCTAssertLessThan(badge.minY, bell.frame.minY - 1, "Not cut at the glass capsule's top (\(badge) vs \(bell.frame))")
        } else {
            // Before iOS 26 the badge is the app's own view: inside the bell.
            let element = app.element("codeRepositoryList.feedBadge")
            XCTAssertTrue(element.exists, "The badge view")
            XCTAssertTrue(bell.frame.contains(element.frame), "Inside the bell's bounds: \(element.frame) in \(bell.frame)")
        }
    }

    // MARK: - Helpers

    private func openAccount(waitingFor path: String, file: StaticString = #filePath, line: UInt = #line) {
        let accounts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "The Accounts row of Home", file: file, line: line)
        accounts.tap()
        let account = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Northwind Labs, Personal Access Token")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "The fake code host account", file: file, line: line)
        account.tap()
        XCTAssertTrue(app.buttons["codeRepository.\(path)"].waitForExistence(timeout: 15), "The repository \(path)", file: file, line: line)
    }

    /// The GitHub account's list › the bell.
    private func openFeed(file: StaticString = #filePath, line: UInt = #line) {
        openAccount(waitingFor: CodeNavigationUITest.githubRepository, file: file, line: line)
        let bell = app.buttons["codeRepositoryList.feedBell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 10), "The bell", file: file, line: line)
        bell.tap()
        XCTAssertTrue(app.element("codeFeed.tabs").waitForExistence(timeout: 15), "The Feed", file: file, line: line)
    }

    /// The second segment (Notifications / To-Do).
    private func openInbox(title: String = "Notifications", file: StaticString = #filePath, line: UInt = #line) {
        let segment = app.segmentedControls["codeFeed.tabs"].buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(segment.waitForExistence(timeout: 10), "The \(title) segment", file: file, line: line)
        segment.tap()
        XCTAssertTrue(app.element("codeFeed.inbox.header").waitForExistence(timeout: 15), "The inbox", file: file, line: line)
    }

    /// The bounds (points) of the red badge pixels around `frame` (the
    /// bell), from the top of the screen down to the bell's bottom; `nil`
    /// with none. A badge cut by its container shows only part of its height.
    private func redBadgeBounds(near frame: CGRect) -> CGRect? {
        guard let image = app.screenshot().image.cgImage else { return nil }
        let scale = CGFloat(image.width) / app.frame.width
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let search = CGRect(x: frame.minX - 4, y: 0, width: frame.width + 28, height: frame.maxY)
            .intersection(app.frame)
        let minX = Int(search.minX * scale), maxX = Int(search.maxX * scale) - 1
        let maxY = Int(search.maxY * scale) - 1
        var bounds: (minX: Int, minY: Int, maxX: Int, maxY: Int)?
        for y in 0...maxY {
            for x in minX...maxX {
                let i = (y * width + x) * 4
                let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                guard r > 200, g < 90, b < 90 else { continue }
                if let current = bounds {
                    bounds = (min(current.minX, x), min(current.minY, y), max(current.maxX, x), max(current.maxY, y))
                } else {
                    bounds = (x, y, x, y)
                }
            }
        }
        guard let bounds else { return nil }
        return CGRect(x: CGFloat(bounds.minX) / scale, y: CGFloat(bounds.minY) / scale,
                      width: CGFloat(bounds.maxX - bounds.minX + 1) / scale, height: CGFloat(bounds.maxY - bounds.minY + 1) / scale)
    }

    private func waitForValue(of element: XCUIElement, containing text: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "value CONTAINS %@", text)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: timeout) == .completed
    }

    /// Attaches a screenshot; also writes it to `STACK_SHOTS_DIR` when set
    /// (`TEST_RUNNER_STACK_SHOTS_DIR` on the xcodebuild command line).
    private func saveShot(_ name: String) {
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
