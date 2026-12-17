import XCTest
@testable import StackConnect

/// GitLab discovery, issues and feed reads (plan
/// `code-repositories-and-feed.md`, phase 1): request paths and decoding
/// over a stubbed transport.
final class GitLabCodeDiscoveryTests: XCTestCase {

    private var transport: StubCodeHostTransport!
    private var sut: GitLabCodeHostProvider!
    private let repository = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/app", id: "42")
    private let base = "/api/v4/projects/42"
    private let viewer = CodeHostUser(login: "northwind", displayName: "Northwind Labs")

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
        sut = GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.example.com")!, transport: transport)
    }

    override func tearDown() {
        transport = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Extras and README

    func testExtrasReadCountsLicenseAndTheWatchLevel() async throws {
        transport.on("\(base)/notification_settings", body: #"{"level":"watch"}"#)
        transport.on(base, body: """
        {"id":42,"star_count":42,"forks_count":5,"open_issues_count":4,"license":{"key":"apache-2.0","name":"Apache License 2.0","nickname":null},
         "forked_from_project":{"path_with_namespace":"upstream/app"}}
        """)

        let extras = try await sut.repositoryExtras(of: repository)

        XCTAssertEqual(extras.stars, 42)
        XCTAssertEqual(extras.forks, 5)
        XCTAssertEqual(extras.license, "Apache License 2.0")
        XCTAssertEqual(extras.forkedFrom, "upstream/app")
        XCTAssertEqual(extras.isWatching, true)
        XCTAssertNil(extras.isStarred, "GitLab can't tell from the project")
        XCTAssertEqual(transport.requests(to: base).first?.queryValue("license"), "true")
    }

    func testAForkCarriesItsParentProjectWhenGitLabDescribesIt() async throws {
        transport.on("\(base)/notification_settings", body: #"{"level":"global"}"#)
        transport.on(base, body: """
        {"id":42,"forked_from_project":{"id":7,"name":"App","path_with_namespace":"upstream/app","default_branch":"main",
         "web_url":"https://gitlab.com/upstream/app","visibility":"public","last_activity_at":"2026-12-01T10:00:00Z"}}
        """)

        let extras = try await sut.repositoryExtras(of: repository)

        XCTAssertEqual(extras.forkedFrom, "upstream/app")
        let parent = try XCTUnwrap(extras.parent)
        XCTAssertEqual(parent.host, .gitlab)
        XCTAssertEqual(parent.externalId, "7", "GitLab calls take the project id")
        XCTAssertEqual(parent.fullPath, "upstream/app")
        XCTAssertEqual(parent.defaultBranch, "main")
        XCTAssertEqual(parent.visibility, .public)
    }

    func testAParentWithOnlyItsPathIsNamedButNotDescribed() async throws {
        transport.on("\(base)/notification_settings", body: #"{"level":"global"}"#)
        transport.on(base, body: #"{"id":42,"forked_from_project":{"path_with_namespace":"upstream/app"}}"#)

        let extras = try await sut.repositoryExtras(of: repository)

        XCTAssertEqual(extras.forkedFrom, "upstream/app")
        XCTAssertNil(extras.parent)
    }

    func testReadmeIsTheRawFileAtTheDefaultBranch() async throws {
        transport.on("\(base)/repository/files/README.md/raw", body: "# App")

        let readme = try await sut.readme(of: repository, ref: nil)

        XCTAssertEqual(readme?.text, "# App")
        XCTAssertEqual(readme?.webURL?.absoluteString, "https://example.com/northwind/mobile/app/-/blob/main/README.md")
        XCTAssertEqual(transport.requests(to: "\(base)/repository/files/README.md/raw").first?.queryValue("ref"), "main")
    }

    func testNoReadmeIsNil() async throws {
        transport.on("\(base)/repository/files/README.md/raw", status: 404, body: "{}")

        let readme = try await sut.readme(of: repository, ref: "dev")

        XCTAssertNil(readme)
    }

    // MARK: - Lists and search

    func testStarredProjectsAreMarkedStarred() async throws {
        transport.on("/api/v4/projects", query: "starred=true", body: """
        [{"id":7,"name":"tile-server","path_with_namespace":"open-maps/tile-server","visibility":"public","star_count":640,"forks_count":88}]
        """)

        let starred = try await sut.starredRepositories()

        XCTAssertEqual(starred.map(\.repository.fullPath), ["open-maps/tile-server"])
        XCTAssertEqual(starred.first?.extras.stars, 640)
        XCTAssertEqual(starred.first?.extras.isStarred, true)
    }

    func testWatchedKeepsTheKnownProjectsAtTheWatchLevel() async throws {
        let other = CodeHostFixtures.repository(.gitlab, path: "northwind/platform/api", id: "43")
        transport.on("\(base)/notification_settings", body: #"{"level":"watch"}"#)
        transport.on("/api/v4/projects/43/notification_settings", body: #"{"level":"global"}"#)

        let watched = try await sut.watchedRepositories(among: [repository, other, CodeHostFixtures.repository(.github)])

        XCTAssertEqual(watched.map(\.repository.id), [repository.id])
        XCTAssertEqual(watched.first?.extras.isWatching, true)
        XCTAssertEqual(transport.requests.count, 2, "Only GitLab projects are asked")
    }

    func testSearchOrdersBySimilarityOrStars() async throws {
        transport.on("/api/v4/projects", query: "search=", headers: ["X-Next-Page": "2"], body: """
        [{"id":9,"name":"trail","path_with_namespace":"open/trail","star_count":3}]
        """)

        let best = try await sut.searchRepositories("trail", sort: .bestMatch, cursor: nil)
        _ = try await sut.searchRepositories("trail", sort: .mostStars, cursor: "2")

        XCTAssertEqual(best.items.map(\.repository.name), ["trail"])
        XCTAssertEqual(best.nextCursor, "2")
        let requests = transport.requests(to: "/api/v4/projects")
        XCTAssertEqual(requests.first?.queryValue("order_by"), "similarity")
        XCTAssertEqual(requests.first?.queryValue("search"), "trail")
        XCTAssertEqual(requests.last?.queryValue("order_by"), "star_count")
        XCTAssertEqual(requests.last?.queryValue("page"), "2")
    }

    // MARK: - Releases and contributors

    func testReleasesMapLinksAndSources() async throws {
        transport.on("\(base)/releases", body: """
        [{"tag_name":"v3.1.0","name":"v3.1.0","description":"Notes","released_at":"2026-12-01T10:00:00Z","author":{"username":"mateus"},
          "commit":{"id":"abc"},"_links":{"self":"https://gitlab.example.com/northwind/mobile/app/-/releases/v3.1.0"},
          "assets":{"links":[{"id":1,"name":"app.apk","url":"https://example.com/app.apk"}],
                    "sources":[{"format":"zip","url":"https://example.com/app.zip"},{"format":"tar.gz","url":"https://example.com/app.tar.gz"}]}},
         {"tag_name":"v3.2.0","upcoming_release":true,"released_at":"2027-01-01T10:00:00Z"}]
        """)

        let page = try await sut.releases(in: repository, cursor: nil)

        XCTAssertEqual(page.items.map(\.tagName), ["v3.1.0", "v3.2.0"])
        let release = page.items[0]
        XCTAssertNil(release.name, "A name equal to the tag is no title")
        XCTAssertTrue(release.isLatest)
        XCTAssertEqual(release.commitSHA, "abc")
        XCTAssertEqual(release.assets.map(\.name), ["app.apk", "zip", "tar.gz"])
        XCTAssertEqual(release.assets.filter(\.isSourceArchive).count, 2)
        XCTAssertEqual(release.webURL?.absoluteString, "https://gitlab.example.com/northwind/mobile/app/-/releases/v3.1.0")
        XCTAssertTrue(page.items[1].isPrerelease, "An upcoming release is a prerelease")
    }

    func testContributorsSortedByCommits() async throws {
        transport.on("\(base)/repository/contributors", body: """
        [{"name":"Lukas","email":"l@example.com","commits":3},{"name":"Mateus","email":"m@example.com","commits":30}]
        """)

        let contributors = try await sut.contributors(in: repository)

        XCTAssertEqual(contributors.map(\.login), ["Mateus", "Lukas"])
    }

    // MARK: - Issues

    func testIssuesAskWithLabelDetailsAndAsTheViewer() async throws {
        transport.on("\(base)/issues", body: """
        [{"iid":117,"title":"Investigate","state":"opened","author":{"username":"northwind"},"assignees":[{"username":"northwind"}],
          "labels":[{"name":"bug","color":"#FF3B30"}],"description":"- [ ] a","user_notes_count":1,
          "task_completion_status":{"count":5,"completed_count":2},"web_url":"https://gitlab.example.com/northwind/mobile/app/-/issues/117"}]
        """)

        let page = try await sut.issues(in: repository, filter: .mine, viewer: viewer, cursor: nil)

        let issue = try XCTUnwrap(page.items.first)
        XCTAssertEqual(issue.number, 117)
        XCTAssertEqual(issue.labels, [CodeLabel(name: "bug", colorHex: "ff3b30")])
        XCTAssertEqual(issue.taskProgress, CodeTaskProgress(completed: 2, total: 5), "The host's count wins over the body's")
        XCTAssertTrue(issue.isAuthored(by: viewer))
        let request = try XCTUnwrap(transport.requests(to: "\(base)/issues").first)
        XCTAssertEqual(request.queryValue("author_username"), "northwind")
        XCTAssertEqual(request.queryValue("state"), "opened")
        XCTAssertEqual(request.queryValue("with_labels_details"), "true")
    }

    func testLabelsAsPlainNamesStillDecode() async throws {
        transport.on("\(base)/issues/5", body: #"{"iid":5,"title":"Old","state":"closed","labels":["bug","ui"]}"#)

        let issue = try await sut.issueDetail(number: 5, in: repository)

        XCTAssertEqual(issue.labels.map(\.name), ["bug", "ui"])
        XCTAssertNil(issue.labels.first?.colorHex)
        XCTAssertEqual(issue.state, .closed)
    }

    func testIssueCommentsLeaveOutSystemNotes() async throws {
        transport.on("\(base)/issues/5/notes", body: """
        [{"id":1,"body":"changed the description","system":true},{"id":2,"body":"Looks good","author":{"username":"mateus"},"system":false}]
        """)

        let comments = try await sut.issueComments(number: 5, in: repository)

        XCTAssertEqual(comments.map(\.id), ["2"])
        XCTAssertEqual(comments.first?.webURL?.absoluteString, "https://example.com/northwind/mobile/app/-/issues/5#note_2")
    }

    // MARK: - Activity

    func testActivityReadsEachProjectsEvents() async throws {
        transport.on("\(base)/events", body: """
        [{"id":1,"action_name":"pushed to","author":{"username":"mateus"},"created_at":"2026-12-10T10:00:00Z",
          "push_data":{"commit_count":3,"action":"pushed","ref_type":"branch","ref":"main","commit_title":"feat: x","commit_from":"aaa","commit_to":"bbb"}},
         {"id":2,"action_name":"accepted","target_type":"MergeRequest","target_iid":39,"target_title":"Map","created_at":"2026-12-10T09:00:00Z"},
         {"id":3,"action_name":"commented on","created_at":"2026-12-10T08:00:00Z","note":{"id":77,"body":"Nice","noteable_type":"Issue","noteable_iid":5,"system":false}},
         {"id":4,"action_name":"joined","created_at":"2026-12-10T07:00:00Z"}]
        """)

        let events = try await sut.activityFeed(viewer: viewer, repositories: [repository])

        XCTAssertEqual(events.map(\.kind), [.push, .pullRequestMerged, .issueComment])
        XCTAssertEqual(events[0].target, .push(CodePushReference(branch: "main", beforeSHA: "aaa", headSHA: "bbb", actor: "mateus",
                                                                  date: events[0].date, commitCount: 3)))
        XCTAssertEqual(events[1].subject, "!39")
        XCTAssertEqual(events[2].target, .issue(number: 5, commentId: "77"))
        XCTAssertEqual(events[0].repositoryPath, "northwind/mobile/app")
    }

    func testActivityThrowsWhenEveryProjectFails() async {
        transport.on("\(base)/events", status: 401, body: "{}")

        do {
            _ = try await sut.activityFeed(viewer: viewer, repositories: [repository])
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .invalidToken)
        }
    }

    // MARK: - Inbox

    func testTodosMapReasonsTargetsAndState() async throws {
        transport.on("/api/v4/todos", body: """
        [{"id":1,"action_name":"review_requested","target_type":"MergeRequest","target":{"id":900,"iid":12,"title":"Map"},
          "target_url":"https://gitlab.example.com/n/app/-/merge_requests/12","state":"pending","project":{"path_with_namespace":"n/app"},
          "updated_at":"2026-12-10T10:00:00Z"},
         {"id":2,"action_name":"build_failed","target_type":"Commit","target":{"id":"abc123","title":"fix"},"state":"pending","project":{"path_with_namespace":"n/app"}},
         {"id":3,"action_name":"mentioned","target_type":"Issue","target":{"id":5,"iid":5,"title":"Bug"},"state":"done","project":{"path_with_namespace":"n/app"}},
         {"id":4,"action_name":"marked","target_type":"Issue","target":{"iid":6,"title":"Todo"},"state":"pending","project":{"path_with_namespace":"n/app"}}]
        """)

        let items = try await sut.inbox(filter: .all, viewer: viewer, repositories: [])

        XCTAssertEqual(items.map(\.reason), [.reviewRequested, .ciFailed, .mention, .other])
        XCTAssertEqual(items[0].target, .pullRequest(number: 12, opensReview: true))
        XCTAssertEqual(items[1].target, .run(runId: nil))
        XCTAssertEqual(items[1].subjectKind, .run)
        XCTAssertEqual(items[2].target, .issue(number: 5))
        XCTAssertFalse(items[2].isUnread, "A done To-Do is read")
        XCTAssertNil(transport.requests(to: "/api/v4/todos").first?.queryValue("state"))
    }

    func testParticipatingKeepsPendingInvolvingReasons() async throws {
        transport.on("/api/v4/todos", body: """
        [{"id":1,"action_name":"assigned","target_type":"Issue","target":{"iid":1,"title":"A"},"state":"pending","project":{"path_with_namespace":"n/app"}},
         {"id":2,"action_name":"marked","target_type":"Issue","target":{"iid":2,"title":"B"},"state":"pending","project":{"path_with_namespace":"n/app"}}]
        """)

        let items = try await sut.inbox(filter: .participating, viewer: viewer, repositories: [])

        XCTAssertEqual(items.map(\.id), ["1"])
        XCTAssertEqual(transport.requests(to: "/api/v4/todos").first?.queryValue("state"), "pending")
    }

    // MARK: - Push

    func testPushDetailCompares() async throws {
        transport.on("\(base)/repository/compare", body: """
        {"web_url":"https://gitlab.example.com/n/app/-/compare/aaa...bbb","diffs":[{"new_path":"a"},{"new_path":"b"}],
         "commits":[{"id":"c1","title":"older","committed_date":"2026-12-01T10:00:00Z"},{"id":"c2","title":"newer","committed_date":"2026-12-02T10:00:00Z"}]}
        """)

        let detail = try await sut.pushDetail(CodePushReference(branch: "main", beforeSHA: "aaa", headSHA: "bbb"), in: repository)

        XCTAssertEqual(detail.commits.map(\.sha), ["c2", "c1"])
        XCTAssertEqual(detail.changedFiles, 2)
        XCTAssertEqual(detail.compareURL?.absoluteString, "https://gitlab.example.com/n/app/-/compare/aaa...bbb")
        let request = try XCTUnwrap(transport.requests(to: "\(base)/repository/compare").first)
        XCTAssertEqual(request.queryValue("from"), "aaa")
        XCTAssertEqual(request.queryValue("to"), "bbb")
    }
}
