import XCTest
@testable import StackConnect

/// GitLab browsing (plan `code-navigation.md`, phase 1): branches with their
/// commit, commits paged by `X-Next-Page`, a commit with its diffs, pipelines
/// with filters and the CI status of a page of commits.
final class GitLabCodeBrowsingTests: XCTestCase {

    private var transport: StubCodeHostTransport!
    private var sut: GitLabCodeHostProvider!
    private let repository = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/app", id: "42")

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

    func testBranchesMapTheirCommitAndFlags() async throws {
        transport.on("/api/v4/projects/42/repository/branches", body: """
        [{"name":"feature/x","protected":false,"default":false,"web_url":"https://gitlab.example.com/northwind/mobile/app/-/tree/feature/x",
          "commit":{"id":"c2","title":"feat: x","author_name":"Mateus","author_email":"mateus@example.com","authored_date":"2026-12-07T10:00:00Z","committed_date":"2026-12-07T11:00:00Z"}},
         {"name":"main","protected":true,"default":true,
          "commit":{"id":"c1","title":"chore: release","author_name":"Avery","committed_date":"2026-12-01T10:00:00Z"}}]
        """)

        let branches = try await sut.branches(in: repository)

        XCTAssertEqual(branches.map(\.name), ["main", "feature/x"])
        XCTAssertTrue(branches[0].isDefault)
        XCTAssertTrue(branches[0].isProtected)
        let feature = branches[1]
        XCTAssertEqual(feature.commitSHA, "c2")
        XCTAssertEqual(feature.lastCommitAuthor, "Mateus")
        XCTAssertEqual(feature.lastCommitAuthorLogin, "mateus@example.com")
        XCTAssertEqual(feature.lastCommitTitle, "feat: x")
        XCTAssertEqual(feature.lastCommitDate, ISO8601DateFormatter().date(from: "2026-12-07T11:00:00Z"))
        XCTAssertEqual(feature.webURL?.absoluteString, "https://gitlab.example.com/northwind/mobile/app/-/tree/feature/x")
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "glpat-secret")
    }

    func testCommitsPageWithXNextPage() async throws {
        transport.on("/api/v4/projects/42/repository/commits", headers: ["X-Next-Page": "3"], body: """
        [{"id":"c1","title":"feat: one","author_name":"Avery","committed_date":"2026-12-01T10:00:00Z","web_url":"https://gitlab.example.com/c1"}]
        """)

        let page = try await sut.commits(in: repository, branch: "develop", cursor: "2")

        XCTAssertEqual(page.items.map(\.title), ["feat: one"])
        XCTAssertEqual(page.nextCursor, "3")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("ref_name"), "develop")
        XCTAssertEqual(request.queryValue("page"), "2")
    }

    func testTheLastCommitPageHasNoCursor() async throws {
        transport.on("/api/v4/projects/42/repository/commits", headers: ["X-Next-Page": ""], body: "[]")

        let page = try await sut.commits(in: repository, branch: "main", cursor: nil)

        XCTAssertNil(page.nextCursor)
    }

    func testCommitDetailReadsTheCommitThenItsDiffs() async throws {
        transport.on("/api/v4/projects/42/repository/commits/abc/diff", body: """
        [{"old_path":"a.swift","new_path":"a.swift","new_file":false,"renamed_file":false,"deleted_file":false,"diff":"@@ -1,2 +1,3 @@\\n a\\n+b\\n+c\\n-d\\n"},
         {"old_path":"new.swift","new_path":"new.swift","new_file":true,"renamed_file":false,"deleted_file":false,"diff":"@@ -0,0 +1 @@\\n+x\\n"},
         {"old_path":"old.swift","new_path":"moved.swift","new_file":false,"renamed_file":true,"deleted_file":false,"diff":""},
         {"old_path":"gone.swift","new_path":"gone.swift","new_file":false,"renamed_file":false,"deleted_file":true,"diff":"@@ -1 +0,0 @@\\n-x\\n"},
         {"old_path":"icon.png","new_path":"icon.png","new_file":false,"renamed_file":false,"deleted_file":false,"diff":"Binary files a/icon.png and b/icon.png differ\\n"},
         {"old_path":"big.json","new_path":"big.json","new_file":false,"renamed_file":false,"deleted_file":false,"diff":"","too_large":true}]
        """)
        transport.on("/api/v4/projects/42/repository/commits/abc", body: """
        {"id":"abc","title":"fix: thing","message":"fix: thing\\n\\nBecause.\\n","author_name":"Avery","author_email":"avery@example.com",
         "authored_date":"2026-12-01T10:00:00Z","committed_date":"2026-12-01T11:00:00Z","parent_ids":["p1"],"web_url":"https://gitlab.example.com/-/commit/abc"}
        """)

        let detail = try await sut.commitDetail(sha: "abc", in: repository)

        XCTAssertEqual(detail.commit.title, "fix: thing")
        XCTAssertEqual(detail.message, "fix: thing\n\nBecause.")
        XCTAssertEqual(detail.body, "Because.")
        XCTAssertEqual(detail.parentSHAs, ["p1"])
        XCTAssertEqual(detail.authorEmail, "avery@example.com")
        XCTAssertEqual(detail.files.map(\.kind), [.modified, .added, .renamed, .deleted, .modified, .modified])
        XCTAssertEqual(detail.files[0].additions, 2)
        XCTAssertEqual(detail.files[0].deletions, 1)
        XCTAssertEqual(detail.files[2].previousPath, "old.swift")
        XCTAssertEqual(detail.files[2].path, "moved.swift")
        XCTAssertNil(detail.files[2].patch)
        XCTAssertTrue(detail.files[4].isBinary)
        XCTAssertTrue(detail.files[5].isTooLarge)
        XCTAssertNil(detail.files[5].additions)
        XCTAssertFalse(detail.hasLineCounts)
        XCTAssertEqual(transport.requests(to: "/api/v4/projects/42/repository/commits/abc/diff").first?.queryValue("per_page"), "100")

        let diff = try await sut.fileDiff(of: detail.files[0], in: detail, repository: repository)
        XCTAssertEqual(diff.hunks.first?.lines.map(\.kind), [.context, .added, .added, .removed])
    }

    func testPipelinesSendTheFiltersAndMapNumberAndSource() async throws {
        transport.on("/api/v4/projects/42/pipelines", headers: ["X-Next-Page": "2"], body: """
        [{"id":900,"iid":77,"ref":"deploy/qa","sha":"s1","status":"running","source":"web","created_at":"2026-12-01T10:00:00Z","web_url":"https://gitlab.example.com/-/pipelines/900"}]
        """)
        let filter = CodeRunFilter(branch: "deploy/qa", status: .failed, requestedBy: CodeHostUser(login: "mateus-r"))

        let page = try await sut.pipelineRuns(in: repository, filter: filter, cursor: nil)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("ref"), "deploy/qa")
        XCTAssertEqual(request.queryValue("username"), "mateus-r")
        XCTAssertEqual(request.queryValue("status"), "failed", "Running (running + pending): CodePipelineJobsAdapterTests")
        XCTAssertEqual(request.queryValue("order_by"), "id")
        XCTAssertEqual(page.nextCursor, "2")
        let run = try XCTUnwrap(page.items.first)
        XCTAssertEqual(run.runNumber, "77")
        XCTAssertEqual(run.trigger, .manual)
        XCTAssertEqual(run.status, .running)
    }

    func testTheFailedFilterAsksForFailed() async throws {
        transport.on("/api/v4/projects/42/pipelines", body: "[]")

        _ = try await sut.pipelineRuns(in: repository, filter: CodeRunFilter(status: .failed), cursor: nil)

        XCTAssertEqual(transport.requests.first?.queryValue("status"), "failed")
        XCTAssertNil(transport.requests.first?.queryValue("username"))
    }

    func testSourcesMapToTriggers() {
        XCTAssertEqual(GitLabCodeHostProvider.trigger("push"), .push)
        XCTAssertEqual(GitLabCodeHostProvider.trigger("merge_request_event"), .pullRequest)
        XCTAssertEqual(GitLabCodeHostProvider.trigger("schedule"), .schedule)
        XCTAssertEqual(GitLabCodeHostProvider.trigger("trigger"), .other)
    }

    func testCommitStatusesListTheBranchPipelines() async throws {
        transport.on("/api/v4/projects/42/pipelines", body: """
        [{"id":2,"ref":"main","sha":"s1","status":"failed","created_at":"2026-12-01T11:00:00Z"},
         {"id":1,"ref":"main","sha":"s2","status":"success","created_at":"2026-12-01T10:00:00Z"}]
        """)

        let statuses = try await sut.commitStatuses(for: ["s1", "s2"], branch: "main", in: repository)

        XCTAssertEqual(statuses, ["s1": .failed, "s2": .succeeded])
        XCTAssertEqual(transport.requests.first?.queryValue("ref"), "main")
    }

    func testWithoutABranchEachCommitIsLookedUpBySHA() async throws {
        transport.on("/api/v4/projects/42/pipelines", body: #"[{"id":1,"sha":"s1","status":"success"}]"#)

        let statuses = try await sut.commitStatuses(for: ["s1", "s2"], branch: nil, in: repository)

        XCTAssertEqual(statuses, ["s1": .succeeded])
        XCTAssertEqual(transport.requests.compactMap { $0.queryValue("sha") }, ["s1", "s2"])
    }
}
