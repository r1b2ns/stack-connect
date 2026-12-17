import XCTest
@testable import StackConnect

/// GitHub discovery, issues and feed reads (plan
/// `code-repositories-and-feed.md`, phase 1): request paths and decoding
/// over a stubbed transport.
final class GitHubCodeDiscoveryTests: XCTestCase {

    private var transport: StubCodeHostTransport!
    private var sut: GitHubCodeHostProvider!
    private let repository = CodeHostFixtures.repository(path: "octocat/hello")
    private let viewer = CodeHostUser(login: "octocat", displayName: "The Octocat")

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
        sut = GitHubCodeHostProvider(token: "ghp_secret", transport: transport)
    }

    override func tearDown() {
        transport = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Extras and README

    func testExtrasReadTheCountsLicenseAndViewerState() async throws {
        transport.on("/repos/octocat/hello", body: """
        {"id":1,"stargazers_count":128,"forks_count":14,"subscribers_count":9,"open_issues_count":4,"language":"Swift",
         "homepage":"https://hello.example.com","license":{"spdx_id":"MIT","name":"MIT License"},"parent":{"full_name":"upstream/hello"}}
        """)
        transport.on("/user/starred/octocat/hello", status: 204, body: "")
        transport.on("/repos/octocat/hello/subscription", status: 404, body: #"{"message":"Not Found"}"#)

        let extras = try await sut.repositoryExtras(of: repository)

        XCTAssertEqual(extras.stars, 128)
        XCTAssertEqual(extras.forks, 14)
        XCTAssertEqual(extras.watchers, 9)
        XCTAssertEqual(extras.openIssues, 4)
        XCTAssertEqual(extras.license, "MIT")
        XCTAssertEqual(extras.language, "Swift")
        XCTAssertEqual(extras.website?.absoluteString, "https://hello.example.com")
        XCTAssertEqual(extras.forkedFrom, "upstream/hello")
        XCTAssertEqual(extras.isStarred, true)
        XCTAssertEqual(extras.isWatching, false)
    }

    func testAForkCarriesItsParentRepositoryWhenGitHubDescribesIt() async throws {
        transport.on("/repos/octocat/hello", body: """
        {"id":1,"parent":{"id":77,"name":"hello","full_name":"upstream/hello","private":false,"visibility":"public",
         "default_branch":"develop","html_url":"https://github.com/upstream/hello","description":"The original"}}
        """)
        transport.on("/user/starred/octocat/hello", status: 404, body: "")
        transport.on("/repos/octocat/hello/subscription", status: 404, body: "")

        let extras = try await sut.repositoryExtras(of: repository)

        XCTAssertEqual(extras.forkedFrom, "upstream/hello")
        let parent = try XCTUnwrap(extras.parent)
        XCTAssertEqual(parent.host, .github)
        XCTAssertEqual(parent.externalId, "77")
        XCTAssertEqual(parent.fullPath, "upstream/hello")
        XCTAssertEqual(parent.defaultBranch, "develop")
        XCTAssertEqual(parent.visibility, .public)
        XCTAssertEqual(parent.summary, "The original")
    }

    func testAParentWithOnlyItsNameIsNamedButNotDescribed() async throws {
        transport.on("/repos/octocat/hello", body: #"{"id":1,"parent":{"full_name":"upstream/hello"}}"#)
        transport.on("/user/starred/octocat/hello", status: 404, body: "")
        transport.on("/repos/octocat/hello/subscription", status: 404, body: "")

        let extras = try await sut.repositoryExtras(of: repository)

        XCTAssertEqual(extras.forkedFrom, "upstream/hello")
        XCTAssertNil(extras.parent, "Not enough to open it: the home looks it up by path")
    }

    func testAnUnnamedLicenseFallsBackToItsNameAndAnEmptyHomepageIsNoWebsite() async throws {
        transport.on("/repos/octocat/hello", body: """
        {"homepage":"","license":{"spdx_id":"NOASSERTION","name":"Other"}}
        """)
        transport.on("/user/starred/octocat/hello", status: 500, body: "")
        transport.on("/repos/octocat/hello/subscription", body: #"{"subscribed":true,"ignored":false}"#)

        let extras = try await sut.repositoryExtras(of: repository)

        XCTAssertEqual(extras.license, "Other")
        XCTAssertNil(extras.website)
        XCTAssertNil(extras.isStarred, "An unreadable star state is unknown")
        XCTAssertEqual(extras.isWatching, true)
    }

    func testReadmeDecodesBase64AtTheRef() async throws {
        let content = Data("# Hello\n\nWorld".utf8).base64EncodedString()
        transport.on("/repos/octocat/hello/readme", body: """
        {"path":"README.md","encoding":"base64","content":"\(content)","html_url":"https://github.com/octocat/hello/blob/dev/README.md"}
        """)

        let readme = try await sut.readme(of: repository, ref: "dev")

        XCTAssertEqual(readme?.text, "# Hello\n\nWorld")
        XCTAssertEqual(readme?.path, "README.md")
        XCTAssertEqual(readme?.webURL?.absoluteString, "https://github.com/octocat/hello/blob/dev/README.md")
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/readme").first?.queryValue("ref"), "dev")
    }

    func testNoReadmeIsNil() async throws {
        transport.on("/repos/octocat/hello/readme", status: 404, body: #"{"message":"Not Found"}"#)

        let readme = try await sut.readme(of: repository, ref: nil)

        XCTAssertNil(readme)
    }

    // MARK: - Lists and search

    func testStarredAndWatchedListsCarryTheirCounts() async throws {
        let list = """
        [{"id":7,"name":"orbit","full_name":"orbitkit/orbit","private":false,"visibility":"public","default_branch":"main",
          "html_url":"https://github.com/orbitkit/orbit","stargazers_count":1240,"language":"Rust"}]
        """
        transport.on("/user/starred", body: list)
        transport.on("/user/subscriptions", body: list)

        let starred = try await sut.starredRepositories()
        let watched = try await sut.watchedRepositories(among: [])

        XCTAssertEqual(starred.map(\.repository.fullPath), ["orbitkit/orbit"])
        XCTAssertEqual(starred.first?.extras.stars, 1240)
        XCTAssertEqual(starred.first?.extras.language, "Rust")
        XCTAssertEqual(starred.first?.owner, "orbitkit")
        XCTAssertEqual(watched.map(\.repository.visibility), [.public])
        XCTAssertEqual(transport.requests(to: "/user/starred").first?.queryValue("per_page"), "100")
    }

    func testSearchSendsTheQuerySortAndPage() async throws {
        transport.on("/search/repositories", headers: ["Link": #"<https://api.github.com/search/repositories?q=swift&page=3>; rel="next""#], body: """
        {"total_count":1,"items":[{"id":9,"name":"swift-bitcoin","full_name":"someone/swift-bitcoin","stargazers_count":50}]}
        """)

        let page = try await sut.searchRepositories("swift bitcoin", sort: .mostStars, cursor: "2")

        XCTAssertEqual(page.items.map(\.repository.name), ["swift-bitcoin"])
        XCTAssertEqual(page.nextCursor, "3")
        let request = try XCTUnwrap(transport.requests(to: "/search/repositories").first)
        XCTAssertEqual(request.queryValue("q"), "swift bitcoin")
        XCTAssertEqual(request.queryValue("sort"), "stars")
        XCTAssertEqual(request.queryValue("order"), "desc")
        XCTAssertEqual(request.queryValue("page"), "2")
    }

    func testBestMatchSendsNoSort() async throws {
        transport.on("/search/repositories", body: #"{"total_count":0,"items":[]}"#)

        let page = try await sut.searchRepositories("x", sort: .bestMatch, cursor: nil)

        XCTAssertTrue(page.items.isEmpty)
        XCTAssertNil(page.nextCursor)
        XCTAssertNil(transport.requests(to: "/search/repositories").first?.queryValue("sort"))
    }

    // MARK: - Releases and contributors

    func testReleasesMarkTheLatestAndListAssetsAndSources() async throws {
        transport.on("/repos/octocat/hello/releases", body: """
        [{"id":3,"tag_name":"v2.0.0-beta.1","name":"","prerelease":true,"draft":false,"published_at":"2026-12-10T10:00:00Z"},
         {"id":2,"tag_name":"v1.1.0","name":"Trails","body":"## Notes","prerelease":false,"draft":false,
          "published_at":"2026-12-01T10:00:00Z","author":{"login":"mona"},"html_url":"https://github.com/octocat/hello/releases/tag/v1.1.0",
          "zipball_url":"https://api.github.com/repos/octocat/hello/zipball/v1.1.0",
          "assets":[{"id":11,"name":"Hello.xcframework.zip","size":50331648,"download_count":12,
                     "browser_download_url":"https://github.com/octocat/hello/releases/download/v1.1.0/Hello.xcframework.zip"}]},
         {"id":1,"tag_name":"v1.0.0","prerelease":false,"draft":false}]
        """)

        let page = try await sut.releases(in: repository, cursor: nil)

        XCTAssertEqual(page.items.map(\.tagName), ["v2.0.0-beta.1", "v1.1.0", "v1.0.0"])
        XCTAssertEqual(page.items.map(\.isLatest), [false, true, false])
        let latest = page.items[1]
        XCTAssertEqual(latest.title, "Trails")
        XCTAssertEqual(page.items[0].title, "v2.0.0-beta.1", "An empty name falls back to the tag")
        XCTAssertEqual(latest.author, "mona")
        XCTAssertEqual(latest.assets.map(\.name), ["Hello.xcframework.zip", "zip"])
        XCTAssertEqual(latest.assets.first?.size, 50_331_648)
        XCTAssertEqual(latest.assets.last?.isSourceArchive, true)
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/releases").first?.queryValue("page"), "1")
    }

    func testReleaseByTagAndAMissingOne() async throws {
        transport.on("/repos/octocat/hello/releases/tags/v1.1.0", body: #"{"id":2,"tag_name":"v1.1.0"}"#)
        transport.on("/repos/octocat/hello/releases/tags/v9", status: 404, body: "{}")

        let found = try await sut.release(tag: "v1.1.0", in: repository)
        let missing = try await sut.release(tag: "v9", in: repository)

        XCTAssertEqual(found?.id, "2")
        XCTAssertNil(missing)
    }

    func testContributors() async throws {
        transport.on("/repos/octocat/hello/contributors", body: """
        [{"login":"mona","contributions":42,"avatar_url":"https://avatars.example.com/mona","html_url":"https://github.com/mona"},
         {"contributions":3}]
        """)

        let contributors = try await sut.contributors(in: repository)

        XCTAssertEqual(contributors.map(\.login), ["mona"], "An anonymous contributor is left out")
        XCTAssertEqual(contributors.first?.contributions, 42)
    }

    // MARK: - Issues

    func testIssuesLeaveOutPullRequestsAndAskAsTheViewer() async throws {
        transport.on("/repos/octocat/hello/issues", body: """
        [{"number":117,"title":"Investigate","state":"open","user":{"login":"octocat"},
          "labels":[{"name":"help wanted","color":"34C759"}],"assignees":[{"login":"octocat"}],"comments":2,
          "body":"- [x] one\\n- [ ] two","created_at":"2026-12-01T10:00:00Z","updated_at":"2026-12-02T10:00:00Z",
          "html_url":"https://github.com/octocat/hello/issues/117","sub_issues_summary":{"total":2,"completed":1}},
         {"number":118,"title":"A PR","state":"open","pull_request":{}}]
        """)

        let page = try await sut.issues(in: repository, filter: .assignedToMe, viewer: viewer, cursor: nil)

        XCTAssertEqual(page.items.map(\.number), [117])
        let issue = try XCTUnwrap(page.items.first)
        XCTAssertEqual(issue.labels, [CodeLabel(name: "help wanted", colorHex: "34c759")])
        XCTAssertEqual(issue.taskProgress, CodeTaskProgress(completed: 1, total: 2))
        XCTAssertEqual(issue.subIssueProgress, CodeTaskProgress(completed: 1, total: 2))
        XCTAssertEqual(issue.commentCount, 2)
        let request = try XCTUnwrap(transport.requests(to: "/repos/octocat/hello/issues").first)
        XCTAssertEqual(request.queryValue("assignee"), "octocat")
        XCTAssertEqual(request.queryValue("state"), "open")
    }

    func testMineAsksForTheCreatorAndClosedForClosed() async throws {
        transport.on("/repos/octocat/hello/issues", body: "[]")

        _ = try await sut.issues(in: repository, filter: .mine, viewer: viewer, cursor: nil)
        _ = try await sut.issues(in: repository, filter: .closed, viewer: viewer, cursor: "3")

        let requests = transport.requests(to: "/repos/octocat/hello/issues")
        XCTAssertEqual(requests.first?.queryValue("creator"), "octocat")
        XCTAssertEqual(requests.last?.queryValue("state"), "closed")
        XCTAssertEqual(requests.last?.queryValue("page"), "3")
    }

    func testAssignedToMeWithoutViewerAsksNothing() async throws {
        let page = try await sut.issues(in: repository, filter: .assignedToMe, viewer: nil, cursor: nil)

        XCTAssertTrue(page.items.isEmpty)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testIssueDetailReadsTheSubIssuesAndCloseReason() async throws {
        transport.on("/repos/octocat/hello/issues/117/sub_issues", body: """
        [{"number":118,"title":"Spike","state":"closed"},{"number":119,"title":"Design","state":"open"}]
        """)
        transport.on("/repos/octocat/hello/issues/117", body: """
        {"number":117,"title":"Investigate","state":"closed","state_reason":"not_planned","sub_issues_summary":{"total":2,"completed":1}}
        """)

        let issue = try await sut.issueDetail(number: 117, in: repository)

        XCTAssertEqual(issue.state, .closed)
        XCTAssertEqual(issue.closeReason, .notPlanned)
        XCTAssertEqual(issue.subIssues.map(\.number), [118, 119])
        XCTAssertEqual(issue.subIssues.map(\.state), [.closed, .open])
    }

    func testIssueComments() async throws {
        transport.on("/repos/octocat/hello/issues/117/comments", body: """
        [{"id":5,"body":"Looks good","user":{"login":"mona"},"created_at":"2026-12-01T10:00:00Z","html_url":"https://github.com/octocat/hello/issues/117#issuecomment-5"}]
        """)

        let comments = try await sut.issueComments(number: 117, in: repository)

        XCTAssertEqual(comments.map(\.id), ["5"])
        XCTAssertEqual(comments.first?.author, "mona")
        XCTAssertEqual(comments.first?.body, "Looks good")
    }

    // MARK: - Activity

    func testActivityMapsEachEventKindAndItsTarget() async throws {
        transport.on("/users/octocat/received_events", body: """
        [{"id":"1","type":"PullRequestEvent","actor":{"login":"reez"},"repo":{"name":"org/lib"},"created_at":"2026-12-10T10:00:00Z",
          "payload":{"action":"closed","number":953,"pull_request":{"number":953,"title":"Fix panic","merged":true}}},
         {"id":"2","type":"ReleaseEvent","actor":{"login":"org"},"repo":{"name":"org/lib"},"created_at":"2026-12-10T09:00:00Z",
          "payload":{"action":"published","release":{"tag_name":"2.3.1","name":"2.3.1"}}},
         {"id":"3","type":"WatchEvent","actor":{"login":"fan"},"repo":{"name":"octocat/hello"},"created_at":"2026-12-10T08:00:00Z","payload":{"action":"started"}},
         {"id":"4","type":"ForkEvent","actor":{"login":"dev"},"repo":{"name":"octocat/hello"},"created_at":"2026-12-10T07:00:00Z",
          "payload":{"forkee":{"full_name":"dev/hello","html_url":"https://github.com/dev/hello"}}},
         {"id":"5","type":"PushEvent","actor":{"login":"octocat"},"repo":{"name":"octocat/hello"},"created_at":"2026-12-10T06:00:00Z",
          "payload":{"ref":"refs/heads/main","before":"aaa","head":"bbb","push_id":77,"commits":[{"sha":"x","message":"first"},{"sha":"bbb","message":"last\\nbody"}]}},
         {"id":"6","type":"IssueCommentEvent","actor":{"login":"mona"},"repo":{"name":"octocat/hello"},"created_at":"2026-12-10T05:00:00Z",
          "payload":{"issue":{"number":42,"title":"PR","pull_request":{}},"comment":{"id":900,"body":"Nice"}}},
         {"id":"7","type":"IssuesEvent","actor":{"login":"mona"},"repo":{"name":"octocat/hello"},"created_at":"2026-12-10T04:00:00Z",
          "payload":{"action":"opened","issue":{"number":117,"title":"Investigate"}}},
         {"id":"8","type":"GollumEvent","actor":{"login":"mona"},"repo":{"name":"octocat/hello"},"created_at":"2026-12-10T03:00:00Z","payload":{}}]
        """)

        let events = try await sut.activityFeed(viewer: viewer, repositories: [])

        XCTAssertEqual(events.map(\.kind), [.pullRequestMerged, .releasePublished, .star, .fork, .push, .pullRequestComment, .issueOpened])
        XCTAssertEqual(events[0].target, .pullRequest(number: 953))
        XCTAssertEqual(events[0].subject, "#953")
        XCTAssertEqual(events[0].excerpt, "Fix panic")
        XCTAssertEqual(events[0].category, .pullRequests)
        XCTAssertEqual(events[1].target, .release(tag: "2.3.1"))
        XCTAssertEqual(events[2].target, .repository(path: "octocat/hello"))
        XCTAssertEqual(events[3].target, .repository(path: "dev/hello"))
        XCTAssertEqual(events[3].category, .starsAndForks)
        XCTAssertEqual(events[4].target, .push(CodePushReference(branch: "main", beforeSHA: "aaa", headSHA: "bbb", pushId: "77", actor: "octocat",
                                                                  date: events[4].date, commitCount: 2)))
        XCTAssertEqual(events[4].excerpt, "last")
        XCTAssertEqual(events[5].target, .pullRequest(number: 42, commentId: "900"))
        XCTAssertEqual(events[6].target, .issue(number: 117))
        XCTAssertEqual(events[0].webURL?.absoluteString, "https://github.com/org/lib/pull/953")
    }

    func testWebBaseOfEnterpriseServer() {
        XCTAssertEqual(GitHubCodeHostProvider.webBase(for: URL(string: "https://api.github.com")!).absoluteString, "https://github.com")
        XCTAssertEqual(GitHubCodeHostProvider.webBase(for: URL(string: "https://git.corp.example/api/v3")!).absoluteString, "https://git.corp.example")
    }

    // MARK: - Inbox

    func testNotificationsMapReasonsAndTargets() async throws {
        transport.on("/notifications", body: """
        [{"id":"1","unread":true,"reason":"review_requested","updated_at":"2026-12-10T10:00:00Z",
          "subject":{"title":"Bump","url":"https://api.github.com/repos/octocat/hello/pulls/42","type":"PullRequest"},
          "repository":{"full_name":"octocat/hello","html_url":"https://github.com/octocat/hello"}},
         {"id":"2","unread":true,"reason":"ci_activity","subject":{"title":"CI workflow run failed for main branch","type":"CheckSuite"},
          "repository":{"full_name":"octocat/hello"}},
         {"id":"3","unread":false,"reason":"mention","subject":{"title":"Question","url":"https://api.github.com/repos/octocat/hello/issues/7",
          "latest_comment_url":"https://api.github.com/repos/octocat/hello/issues/comments/555","type":"Issue"},"repository":{"full_name":"octocat/hello"}},
         {"id":"4","unread":true,"reason":"subscribed","subject":{"title":"2.3.1","url":"https://api.github.com/repos/org/lib/releases/99","type":"Release"},
          "repository":{"full_name":"org/lib"}},
         {"id":"5","unread":true,"reason":"ci_activity","subject":{"title":"CI workflow run succeeded","type":"CheckSuite"},"repository":{"full_name":"octocat/hello"}}]
        """)

        let items = try await sut.inbox(filter: .all, viewer: viewer, repositories: [])

        XCTAssertEqual(items.map(\.reason), [.reviewRequested, .ciFailed, .mention, .watching, .watching])
        XCTAssertEqual(items[0].target, .pullRequest(number: 42, opensReview: true))
        XCTAssertEqual(items[0].webURL?.absoluteString, "https://github.com/octocat/hello/pull/42")
        XCTAssertEqual(items[1].target, .run(runId: nil))
        XCTAssertEqual(items[2].target, .issue(number: 7, commentId: "555"))
        XCTAssertFalse(items[2].isUnread)
        XCTAssertEqual(items[3].target, .release(tag: nil, id: "99"))
        XCTAssertEqual(transport.requests(to: "/notifications").first?.queryValue("all"), "true")
    }

    func testFilterQueries() async throws {
        transport.on("/notifications", body: "[]")

        _ = try await sut.inbox(filter: .unread, viewer: viewer, repositories: [])
        _ = try await sut.inbox(filter: .participating, viewer: viewer, repositories: [])

        let requests = transport.requests(to: "/notifications")
        XCTAssertEqual(requests.first?.queryValue("all"), "false")
        XCTAssertEqual(requests.last?.queryValue("participating"), "true")
    }

    func testAFineGrainedTokenGetsMissingScope() async {
        transport.on("/notifications", status: 403, body: #"{"message":"Resource not accessible by personal access token"}"#)

        do {
            _ = try await sut.inbox(filter: .unread, viewer: viewer, repositories: [])
            XCTFail("Expected missingScope")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    // MARK: - Push

    func testPushDetailComparesAndListsNewestFirst() async throws {
        transport.on("/repos/octocat/hello/compare/aaa...ccc", body: """
        {"total_commits":2,"html_url":"https://github.com/octocat/hello/compare/aaa...ccc",
         "commits":[{"sha":"bbb","commit":{"message":"older","author":{"name":"A","date":"2026-12-01T10:00:00Z"}}},
                    {"sha":"ccc","commit":{"message":"newer","author":{"name":"B","date":"2026-12-02T10:00:00Z"}}}],
         "files":[{"additions":10,"deletions":2},{"additions":5,"deletions":1}]}
        """)
        let reference = CodePushReference(branch: "main", beforeSHA: "aaa", headSHA: "ccc", commitCount: 2)

        let detail = try await sut.pushDetail(reference, in: repository)

        XCTAssertEqual(detail.commits.map(\.sha), ["ccc", "bbb"])
        XCTAssertEqual(detail.headCommit?.title, "newer")
        XCTAssertEqual(detail.totalCommits, 2)
        XCTAssertEqual(detail.changedFiles, 2)
        XCTAssertEqual(detail.additions, 15)
        XCTAssertEqual(detail.deletions, 3)
        XCTAssertEqual(detail.compareURL?.absoluteString, "https://github.com/octocat/hello/compare/aaa...ccc")
    }

    func testANewBranchPushListsTheHeadsCommits() async throws {
        transport.on("/repos/octocat/hello/commits", body: """
        [{"sha":"ccc","commit":{"message":"only","author":{"name":"B","date":"2026-12-02T10:00:00Z"}}}]
        """)
        let reference = CodePushReference(branch: "feature", beforeSHA: String(repeating: "0", count: 40), headSHA: "ccc", commitCount: 1)

        let detail = try await sut.pushDetail(reference, in: repository)

        XCTAssertEqual(detail.commits.map(\.sha), ["ccc"])
        let request = try XCTUnwrap(transport.requests(to: "/repos/octocat/hello/commits").first)
        XCTAssertEqual(request.queryValue("sha"), "ccc")
        XCTAssertEqual(request.queryValue("per_page"), "1")
    }
}
