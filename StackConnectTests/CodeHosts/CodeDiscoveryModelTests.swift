import XCTest
@testable import StackConnect

/// The models and capability table of plan `code-repositories-and-feed.md`
/// (phase 1): task progress, labels, HTML text, latest release, issue and
/// inbox filters, day grouping, and which host conforms to which
/// capability protocol.
final class CodeDiscoveryModelTests: XCTestCase {

    // MARK: - Task progress

    func testTaskProgressCountsChecklistItemsOutsideCodeFences() {
        let body = """
        - [x] one
        * [X] two
        + [ ] three
          - [ ] nested
        - plain
        ```
        - [ ] inside a fence
        ```
        [ ] not a list item
        """

        XCTAssertEqual(CodeTaskProgress.parse(body), CodeTaskProgress(completed: 2, total: 4))
        XCTAssertNil(CodeTaskProgress.parse("No tasks here"))
        XCTAssertNil(CodeTaskProgress.parse(nil))
        XCTAssertTrue(CodeTaskProgress(completed: 2, total: 2).isComplete)
        XCTAssertFalse(CodeTaskProgress(completed: 0, total: 0).isComplete)
    }

    // MARK: - Labels and HTML

    func testLabelColorsAreNormalized() {
        XCTAssertEqual(CodeLabel(name: "a", colorHex: "#30B0C7").colorHex, "30b0c7")
        XCTAssertEqual(CodeLabel(name: "a", colorHex: "34c759").colorHex, "34c759")
        XCTAssertNil(CodeLabel(name: "a", colorHex: "red").colorHex)
        XCTAssertNil(CodeLabel(name: "a", colorHex: nil).colorHex)
    }

    func testHTMLBecomesPlainText() {
        XCTAssertEqual(CodeHTMLText.plainText("<p>One&nbsp;&amp; two</p><p>Three<br/>four</p>"), "One & two\nThree\nfour")
        XCTAssertEqual(CodeHTMLText.plainText("<ul><li>a</li><li>b</li></ul>"), "- a\n- b")
        XCTAssertNil(CodeHTMLText.plainText("<div> </div>"))
        XCTAssertNil(CodeHTMLText.plainText(nil))
    }

    // MARK: - Releases

    func testTheLatestReleaseIsTheNewestPublishedNonPrerelease() {
        let releases = [
            CodeRelease(id: "1", tagName: "v2-beta", isPrerelease: true),
            CodeRelease(id: "2", tagName: "v1.9", isDraft: true),
            CodeRelease(id: "3", tagName: "v1.8"),
            CodeRelease(id: "4", tagName: "v1.7", isLatest: true)
        ]

        XCTAssertEqual(CodeRelease.markingLatest(releases).map(\.isLatest), [false, false, true, false])
        XCTAssertEqual(CodeRelease(id: "x", tagName: "v1", name: "").title, "v1")
        XCTAssertEqual(CodeRelease(id: "x", tagName: "v1", name: "Trails").title, "Trails")
    }

    func testAReadmeIsCapped() {
        let readme = CodeReadme(path: "README.md", text: String(repeating: "a", count: CodeReadme.maxCharacters + 10), webURL: nil)

        XCTAssertEqual(readme.text.count, CodeReadme.maxCharacters)
    }

    // MARK: - Issues

    func testIssueFiltersAsTheViewer() {
        let viewer = CodeHostUser(login: "octocat", displayName: "The Octocat")
        let mine = CodeIssue(number: 1, title: "a", state: .open, author: "OCTOCAT")
        let assigned = CodeIssue(number: 2, title: "b", state: .open, author: "mona", assignees: ["The Octocat"])
        let closed = CodeIssue(number: 3, title: "c", state: .closed, author: "octocat")
        let all = [mine, assigned, closed]

        XCTAssertEqual(all.filter { CodeIssueFilter.open.matches($0, viewer: viewer) }.map(\.number), [1, 2])
        XCTAssertEqual(all.filter { CodeIssueFilter.mine.matches($0, viewer: viewer) }.map(\.number), [1])
        XCTAssertEqual(all.filter { CodeIssueFilter.assignedToMe.matches($0, viewer: viewer) }.map(\.number), [2])
        XCTAssertEqual(all.filter { CodeIssueFilter.closed.matches($0, viewer: viewer) }.map(\.number), [3])
        XCTAssertFalse(CodeIssueFilter.mine.matches(mine, viewer: nil))
        XCTAssertEqual(CodeIssueFilter.closed.state, .closed)
        XCTAssertEqual(CodeIssueFilter.assignedToMe.state, .open)
    }

    func testTaskProgressPrefersTheHostsCount() {
        var issue = CodeIssue(number: 1, title: "a", state: .open, body: "- [x] a\n- [ ] b")
        XCTAssertEqual(issue.taskProgress, CodeTaskProgress(completed: 1, total: 2))

        issue.hostTaskProgress = CodeTaskProgress(completed: 3, total: 5)
        XCTAssertEqual(issue.taskProgress, CodeTaskProgress(completed: 3, total: 5))
    }

    // MARK: - Feed

    func testFeedCategoriesAndInboxFilters() {
        XCTAssertEqual(CodeFeedEventKind.pullRequestMerged.category, .pullRequests)
        XCTAssertEqual(CodeFeedEventKind.releasePublished.category, .releases)
        XCTAssertEqual(CodeFeedEventKind.fork.category, .starsAndForks)
        XCTAssertEqual(CodeFeedEventKind.push.category, .other)

        let read = CodeInboxItem(id: "1", repositoryPath: "a/b", title: "t", reason: .mention, subjectKind: .issue, isUnread: false,
                                 target: .issue(number: 1))
        let watching = CodeInboxItem(id: "2", repositoryPath: "a/b", title: "t", reason: .watching, subjectKind: .release, isUnread: true,
                                     target: .release(tag: "v1"))
        XCTAssertEqual([read, watching].filter(CodeInboxFilter.unread.matches).map(\.id), ["2"])
        XCTAssertEqual([read, watching].filter(CodeInboxFilter.participating.matches).map(\.id), ["1"])
        XCTAssertEqual([read, watching].filter(CodeInboxFilter.all.matches).count, 2)
    }

    func testActivityIsGroupedByDayNewestFirst() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let day = Date(timeIntervalSince1970: 1_796_000_000)
        func event(_ id: String, hoursAgo: Double) -> CodeFeedEvent {
            CodeFeedEvent(id: id, kind: .star, repositoryPath: "a/b", date: day.addingTimeInterval(-hoursAgo * 3600),
                          target: .repository(path: "a/b"))
        }
        let start = calendar.startOfDay(for: day)
        let hoursIntoDay = day.timeIntervalSince(start) / 3600

        let days = CodeFeedGrouping.byDay([event("old", hoursAgo: hoursIntoDay + 2), event("new", hoursAgo: 0),
                                           event("mid", hoursAgo: hoursIntoDay / 2)], calendar: calendar)

        XCTAssertEqual(days.map { $0.events.map(\.id) }, [["new", "mid"], ["old"]])
    }

    // MARK: - Capabilities

    func testAzureDevOpsSupportsOnlyItsShare() {
        for capability in [CodeHostDiscoveryCapability.star, .watch, .starredList, .watchedList, .globalSearch, .releases,
                           .contributors, .activityFeed, .repositoryExtras] {
            XCTAssertFalse(CodeHostKind.azureDevOps.supports(capability), capability.rawValue)
        }
        for capability in [CodeHostDiscoveryCapability.readme, .issues, .inbox, .pushDetail, .fork] {
            XCTAssertTrue(CodeHostKind.azureDevOps.supports(capability), capability.rawValue)
        }
        XCTAssertEqual(CodeHostKind.github.discoveryCapabilities, Set(CodeHostDiscoveryCapability.allCases))
        XCTAssertEqual(CodeHostKind.gitlab.discoveryCapabilities, Set(CodeHostDiscoveryCapability.allCases))
        XCTAssertTrue(CodeHostKind.gitlab.watchedListIsPartial)
        XCTAssertFalse(CodeHostKind.github.watchedListIsPartial)
    }

    /// The live adapters conform exactly to what the table says.
    func testTheLiveAdaptersConformAsTheTableSays() {
        let factory = LiveCodeHostProviderFactory(transport: FailingCodeHostTransport(error: URLError(.notConnectedToInternet)))
        for host in CodeHostKind.allCases {
            let credentials = CodeHostCredentials(host: host, token: "t", instanceURL: URL(string: "https://gitlab.example.com"), organization: "org")
            let checks: [(CodeHostDiscoveryCapability, Bool)] = [
                (.repositoryExtras, factory.makeCapability((any CodeRepositoryInsightsReading).self, credentials: credentials) != nil),
                (.readme, factory.makeCapability((any CodeReadmeReading).self, credentials: credentials) != nil),
                (.starredList, factory.makeCapability((any CodeRepositoryStarring).self, credentials: credentials) != nil),
                (.watchedList, factory.makeCapability((any CodeRepositoryWatching).self, credentials: credentials) != nil),
                (.globalSearch, factory.makeCapability((any CodeRepositorySearching).self, credentials: credentials) != nil),
                (.releases, factory.makeCapability((any CodeReleaseReading).self, credentials: credentials) != nil),
                (.contributors, factory.makeCapability((any CodeContributorReading).self, credentials: credentials) != nil),
                (.issues, factory.makeCapability((any CodeIssueReading).self, credentials: credentials) != nil),
                (.activityFeed, factory.makeCapability((any CodeActivityFeedReading).self, credentials: credentials) != nil),
                (.inbox, factory.makeCapability((any CodeInboxReading).self, credentials: credentials) != nil),
                (.pushDetail, factory.makeCapability((any CodePushReading).self, credentials: credentials) != nil)
            ]
            for (capability, conforms) in checks {
                XCTAssertEqual(conforms, host.supports(capability), "\(host) \(capability)")
            }
        }
    }
}
