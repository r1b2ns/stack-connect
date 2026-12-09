import XCTest

/// Shared navigation and lookups of the pull request reviews UI tests (plan
/// `pull-request-reviews.md`, phase 6), on the fake data mode's story
/// (`FakeCodePullRequestCatalog`): #48 "select tags" awaiting your review
/// with a failing check, #47 yours approved and green, #46 changes
/// requested, #45 yours with conflicts.
enum CodePullRequestUITest {

    static let azureRepository = "northwind/Mobile/Trailhead"
    static let tagsPullRequest = 48
    static let ownApprovedPullRequest = 47
    static let changesRequestedPullRequest = 46
    static let conflictsPullRequest = 45
    static let tagsTitle = "feat(code): select tags like branches"
    static let tagsFile = "CodeTagsView.swift"
    /// marina-k's thread on `CodeTagsView.swift` line 42.
    static let tagsThread = "thread-48-1"
    /// The runs of #48's head ("UI Tests" failed, "Lint" passed) on the
    /// GitHub repository (`<externalId>-run-<number>`).
    static let tagsFailedCheckRun = "810001-run-481"
}

extension XCUIApplication {

    /// The repository home › Pull Requests (Merge Requests on GitLab).
    func openPullRequests(file: StaticString = #filePath, line: UInt = #line) {
        let row = element("codeRepositoryHome.pullRequests")
        XCTAssertTrue(scrollTo(row), "The Pull Requests row of the repository home", file: file, line: line)
        row.tap()
        XCTAssertTrue(pullRequestRow(CodePullRequestUITest.tagsPullRequest).waitForExistence(timeout: 20), "The pull request list",
                      file: file, line: line)
    }

    /// The row of pull request `number` in the pull request list.
    func pullRequestRow(_ number: Int) -> XCUIElement {
        buttons["codePullRequest.\(number)"].firstMatch
    }

    /// Opens pull request `number` from the list and waits for its detail
    /// (title, then the bottom bar once the detail is read).
    func openPullRequest(_ number: Int, file: StaticString = #filePath, line: UInt = #line) {
        let row = pullRequestRow(number)
        XCTAssertTrue(scrollTo(row), "Pull request \(number) in the list", file: file, line: line)
        row.tap()
        XCTAssertTrue(element("codePullRequestDetail.title").waitForExistence(timeout: 15), "The detail of \(number)", file: file, line: line)
        XCTAssertTrue(element("codePullRequestDetail.files").waitForExistence(timeout: 20), "The detail is read", file: file, line: line)
    }

    /// A filter chip of the pull request list ("All", "To Review · 2", "Mine").
    func pullRequestsFilter(_ title: String) -> XCUIElement {
        element("codePullRequests.filters").buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// The detail's tab ("Overview", "Conversation · 3").
    func pullRequestTab(_ title: String) -> XCUIElement {
        element("codePullRequestDetail.tabs").buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// The detail's reviewer row whose label starts with `name` ("You",
    /// "diego-s").
    func reviewerRow(_ name: String) -> XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "codePullRequestDetail.reviewer.", name))
            .firstMatch
    }

    /// Detail › Files Changed › `fileName`'s diff.
    func openChangedFile(_ fileName: String, file: StaticString = #filePath, line: UInt = #line) {
        let files = element("codePullRequestDetail.files")
        XCTAssertTrue(scrollBackTo(files), "Files Changed", file: file, line: line)
        files.tap()
        let row = buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "codePullRequestFiles.file", fileName))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "\(fileName) among the changed files", file: file, line: line)
        row.tap()
        XCTAssertTrue(element("codeReview.tapLineHint").waitForExistence(timeout: 15), "The diff of \(fileName)", file: file, line: line)
    }

    /// The diff's line button of new (or context) line `number`.
    func diffLine(_ number: Int) -> XCUIElement {
        buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
                                     "codeFileDiff.line.", "line \(number):")).firstMatch
    }

    /// Taps diff line `number` and types `text` in the composer.
    func comment(onLine number: Int, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = diffLine(number)
        XCTAssertTrue(scrollTo(row), "Line \(number) of the diff", file: file, line: line)
        row.tap()
        typeInComposer(text, file: file, line: line)
    }

    /// Types `text` in the open comment composer.
    func typeInComposer(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = textViews["codeReview.composer.text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "The comment composer", file: file, line: line)
        field.tap()
        field.typeText(text)
    }

    /// The first element whose identifier starts with `prefix` and whose
    /// label contains `text`.
    func element(prefix: String, containing text: String) -> XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", prefix, text))
            .firstMatch
    }

    /// A container (`.contain`: a thread or a pending comment under a diff
    /// line) whose identifier starts with `prefix` and that holds a label
    /// containing `text`.
    func container(prefix: String, containing text: String) -> XCUIElement {
        descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
            .containing(NSPredicate(format: "label CONTAINS %@", text))
            .firstMatch
    }

    /// The review sheet's verdict row (`comment`, `approve`,
    /// `requestChanges`).
    func verdict(_ rawValue: String) -> XCUIElement {
        buttons["codeReview.sheet.verdict.\(rawValue)"].firstMatch
    }

    /// The Merge button of the detail's bar, once shown.
    func openMergeSheet(file: StaticString = #filePath, line: UInt = #line) {
        let merge = buttons["codePullRequestDetail.merge"].firstMatch
        XCTAssertTrue(merge.waitForExistence(timeout: 15), "Merge in the detail's bar", file: file, line: line)
        merge.tap()
        XCTAssertTrue(element("codeMerge.sheet.merge").waitForExistence(timeout: 10), "The merge sheet", file: file, line: line)
    }
}

extension XCTestCase {

    /// Waits until `element` no longer exists.
    func waitForDisappearance(of element: XCUIElement, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Waits until `app` is no longer in the foreground (it opened a link
    /// in Safari).
    func waitForLeavingTheForeground(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let left = NSPredicate { _, _ in app.state != .runningForeground }
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: left, object: nil)], timeout: timeout) == .completed
    }
}
