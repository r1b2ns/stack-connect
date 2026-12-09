import XCTest
@testable import StackConnect

/// GitHub browsing (plan `code-navigation.md`, phase 1): branches with tip
/// commits, commits paged by `Link`, a commit's detail with its files and
/// patches, Actions runs with filters and the CI status of a page of commits.
final class GitHubCodeBrowsingTests: XCTestCase {

    private var transport: StubCodeHostTransport!
    private var sut: GitHubCodeHostProvider!
    private let repository = CodeHostFixtures.repository(path: "octocat/hello")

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

    // MARK: - Branches

    func testBranchesReadTheTipCommitsAndPutTheDefaultBranchFirst() async throws {
        transport.on("/repos/octocat/hello/commits", query: "sha=sha-feature", body: """
        [{"sha":"sha-feature","html_url":"https://github.com/octocat/hello/commit/sha-feature","author":{"login":"mona"},
          "commit":{"message":"feat: new thing\\n\\nBody","author":{"name":"Mona Lisa","date":"2026-12-07T10:00:00Z"}}}]
        """)
        transport.on("/repos/octocat/hello/commits", query: "sha=sha-main", body: """
        [{"sha":"sha-main","author":{"login":"octocat"},"commit":{"message":"chore: release","author":{"name":"The Octocat","date":"2026-12-01T10:00:00Z"}}}]
        """)
        transport.on("/repos/octocat/hello/branches", body: """
        [{"name":"feature/new","commit":{"sha":"sha-feature"},"protected":false},
         {"name":"main","commit":{"sha":"sha-main"},"protected":true},
         {"name":"zzz-old","commit":{"sha":"sha-old"},"protected":false}]
        """)

        let branches = try await sut.branches(in: repository)

        XCTAssertEqual(branches.map(\.name), ["main", "feature/new", "zzz-old"])
        let main = branches[0]
        XCTAssertTrue(main.isDefault)
        XCTAssertTrue(main.isProtected)
        XCTAssertEqual(main.commitSHA, "sha-main")
        XCTAssertEqual(main.lastCommitAuthor, "The Octocat")
        let feature = branches[1]
        XCTAssertFalse(feature.isDefault)
        XCTAssertEqual(feature.lastCommitAuthorLogin, "mona")
        XCTAssertEqual(feature.lastCommitTitle, "feat: new thing")
        XCTAssertEqual(feature.lastCommitDate, ISO8601DateFormatter().date(from: "2026-12-07T10:00:00Z"))
        XCTAssertEqual(feature.webURL?.absoluteString, "https://example.com/octocat/hello/tree/feature/new")
        XCTAssertTrue(feature.isAuthored(by: CodeHostUser(login: "Mona", displayName: nil)))
        XCTAssertNil(branches[2].lastCommitDate, "A tip commit that can't be read leaves the branch without details")
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/branches").first?.queryValue("per_page"), "100")
    }

    func testOnlyTheFirstBranchesGetTheirTipCommitDefaultAndProtectedFirst() {
        let branches = (0..<30).map { CodeBranch(name: "b\($0)", commitSHA: "s\($0)", isDefault: $0 == 29, isProtected: $0 == 28) }

        let picked = GitHubCodeHostProvider.branchesNeedingDetails(branches)

        XCTAssertEqual(picked.count, CodeHostBrowsingLimits.branchDetails)
        XCTAssertEqual(picked.prefix(3).map(\.name), ["b29", "b28", "b0"])
    }

    // MARK: - Commits

    func testCommitsAskForTheBranchPageAndHandTheNextCursor() async throws {
        transport.on("/repos/octocat/hello/commits", headers: ["Link": #"<https://api.github.com/repositories/1/commits?sha=dev&page=3>; rel="next""#], body: """
        [{"sha":"c1","html_url":"https://github.com/octocat/hello/commit/c1","commit":{"message":"First line\\nmore","author":{"name":"Octo","date":"2026-12-01T10:00:00Z"}}}]
        """)

        let page = try await sut.commits(in: repository, branch: "dev", cursor: "2")

        XCTAssertEqual(page.items.map(\.sha), ["c1"])
        XCTAssertEqual(page.items.first?.title, "First line")
        XCTAssertEqual(page.nextCursor, "3")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("sha"), "dev")
        XCTAssertEqual(request.queryValue("page"), "2")
        XCTAssertEqual(request.queryValue("per_page"), String(CodeBrowsingPaging.pageSize))
    }

    func testTheLastCommitPageHasNoCursor() async throws {
        transport.on("/repos/octocat/hello/commits", body: "[]")

        let page = try await sut.commits(in: repository, branch: "main", cursor: nil)

        XCTAssertTrue(page.items.isEmpty)
        XCTAssertNil(page.nextCursor)
        XCTAssertEqual(transport.requests.first?.queryValue("page"), "1")
    }

    // MARK: - Commit detail

    func testCommitDetailMapsMessageParentsAndEveryKindOfFile() async throws {
        transport.on("/repos/octocat/hello/commits/abc123", headers: ["Link": #"<https://api.github.com/repositories/1/commits/abc123?page=2>; rel="next""#], body: """
        {"sha":"abc123","html_url":"https://github.com/octocat/hello/commit/abc123","author":{"login":"octocat"},
         "commit":{"message":"fix(app): crash\\n\\nThe app crashed on launch.","author":{"name":"The Octocat","email":"octo@example.com","date":"2026-12-01T10:00:00Z"}},
         "parents":[{"sha":"p1"},{"sha":"p2"}],
         "files":[
          {"filename":"App/App.swift","status":"modified","additions":1,"deletions":1,"patch":"@@ -1,3 +1,3 @@\\n a\\n-b\\n+c\\n d"},
          {"filename":"App/New.swift","status":"added","additions":2,"deletions":0,"patch":"@@ -0,0 +1,2 @@\\n+x\\n+y"},
          {"filename":"App/Moved.swift","previous_filename":"App/Old.swift","status":"renamed","additions":0,"deletions":0},
          {"filename":"Assets/icon.png","status":"modified","additions":0,"deletions":0},
          {"filename":"Data/huge.json","status":"modified","additions":4000,"deletions":10},
          {"filename":"App/Gone.swift","status":"removed","additions":0,"deletions":3,"patch":"@@ -1,3 +0,0 @@\\n-a\\n-b\\n-c"}
         ]}
        """)

        let detail = try await sut.commitDetail(sha: "abc123", in: repository)

        XCTAssertEqual(detail.sha, "abc123")
        XCTAssertEqual(detail.commit.title, "fix(app): crash")
        XCTAssertEqual(detail.body, "The app crashed on launch.")
        XCTAssertEqual(detail.authorLogin, "octocat")
        XCTAssertEqual(detail.authorEmail, "octo@example.com")
        XCTAssertEqual(detail.parentSHAs, ["p1", "p2"])
        XCTAssertTrue(detail.filesTruncated)
        XCTAssertEqual(detail.files.map(\.kind), [.modified, .added, .renamed, .modified, .modified, .deleted])
        XCTAssertEqual(detail.files[0].fileName, "App.swift")
        XCTAssertEqual(detail.files[0].directory, "App")
        XCTAssertNotNil(detail.files[0].patch)
        XCTAssertEqual(detail.files[2].previousPath, "App/Old.swift")
        XCTAssertFalse(detail.files[2].isBinary, "A pure rename has no patch but isn't binary")
        XCTAssertTrue(detail.files[3].isBinary)
        XCTAssertTrue(detail.files[4].isTooLarge)
        XCTAssertFalse(detail.files[4].isBinary)
        XCTAssertEqual(detail.additions, 4003)
        XCTAssertEqual(detail.deletions, 14)
    }

    func testFileDiffParsesThePatchAndHonorsTheHostsMarks() async throws {
        let commit = CodeCommitDetail(commit: CodeCommit(sha: "s", title: "t"), message: "t", parentSHAs: [], files: [])
        let text = CodeFileChange(path: "a.swift", kind: .modified, additions: 1, deletions: 1, patch: "@@ -1,3 +1,3 @@\n a\n-b\n+c\n d")
        let binary = CodeFileChange(path: "a.png", kind: .modified, isBinary: true)
        let large = CodeFileChange(path: "a.json", kind: .modified, additions: 9000, deletions: 0, isTooLarge: true)

        let diff = try await sut.fileDiff(of: text, in: commit, repository: repository)
        XCTAssertEqual(diff.hunks.count, 1)
        XCTAssertEqual(diff.additions, 1)
        XCTAssertEqual(diff.deletions, 1)
        let binaryDiff = try await sut.fileDiff(of: binary, in: commit, repository: repository)
        XCTAssertTrue(binaryDiff.isBinary)
        let largeDiff = try await sut.fileDiff(of: large, in: commit, repository: repository)
        XCTAssertTrue(largeDiff.isTooLarge)
        XCTAssertTrue(transport.requests.isEmpty, "GitHub diffs come from the patch: no request")
    }

    func testAnUnknownCommitIsNotFound() async {
        transport.on("/repos/octocat/hello/commits/nope", status: 404, body: #"{"message":"No commit found"}"#)

        await XCTAssertThrowsCodeHostError(try await sut.commitDetail(sha: "nope", in: repository), .notFound)
    }

    // MARK: - Runs

    func testRunsSendTheFiltersAndPageByTotalCount() async throws {
        transport.on("/repos/octocat/hello/actions/runs", body: """
        {"total_count":65,"workflow_runs":[{"id":7,"name":"UI Tests","head_branch":"main","head_sha":"abc","status":"completed","conclusion":"failure",
          "run_number":811,"event":"workflow_dispatch","actor":{"login":"octocat"},"created_at":"2026-12-01T10:00:00Z","updated_at":"2026-12-01T10:10:00Z"}]}
        """)
        let filter = CodeRunFilter(branch: "main", status: .failed, requestedBy: CodeHostUser(login: "octocat"))

        let page = try await sut.pipelineRuns(in: repository, filter: filter, cursor: nil)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("branch"), "main")
        XCTAssertEqual(request.queryValue("actor"), "octocat")
        XCTAssertEqual(request.queryValue("status"), "failure")
        XCTAssertEqual(request.queryValue("page"), "1")
        XCTAssertEqual(page.nextCursor, "2", "30 of 65 read")
        let run = try XCTUnwrap(page.items.first)
        XCTAssertEqual(run.status, .failed)
        XCTAssertEqual(run.runNumber, "811")
        XCTAssertEqual(run.trigger, .manual)
    }

    func testTheRunningFilterAsksForInProgressAndQueuedAndTheLastPageEnds() async throws {
        transport.on("/repos/octocat/hello/actions/runs", body: #"{"total_count":3,"workflow_runs":[]}"#)

        let page = try await sut.pipelineRuns(in: repository, filter: CodeRunFilter(status: .inProgress), cursor: nil)

        // Both listings are read concurrently, so their order isn't fixed.
        XCTAssertEqual(Set(transport.requests.compactMap { $0.queryValue("status") }), ["in_progress", "queued"])
        XCTAssertTrue(transport.requests.allSatisfy { $0.queryValue("actor") == nil })
        XCTAssertNil(page.nextCursor)
    }

    func testEventsMapToTriggers() {
        XCTAssertEqual(GitHubCodeHostProvider.trigger("push"), .push)
        XCTAssertEqual(GitHubCodeHostProvider.trigger("pull_request"), .pullRequest)
        XCTAssertEqual(GitHubCodeHostProvider.trigger("schedule"), .schedule)
        XCTAssertEqual(GitHubCodeHostProvider.trigger("release"), .other)
    }

    // MARK: - Commit statuses

    func testCommitStatusesComeFromOneListingOfTheBranch() async throws {
        transport.on("/repos/octocat/hello/actions/runs", body: """
        {"workflow_runs":[
          {"id":1,"name":"CI","workflow_id":10,"head_sha":"sha1","status":"completed","conclusion":"success","created_at":"2026-12-01T10:00:00Z"},
          {"id":2,"name":"Lint","workflow_id":11,"head_sha":"sha1","status":"completed","conclusion":"failure","created_at":"2026-12-01T10:00:00Z"},
          {"id":3,"name":"CI","workflow_id":10,"head_sha":"sha2","status":"in_progress","conclusion":null,"created_at":"2026-12-01T11:00:00Z"},
          {"id":4,"name":"CI","workflow_id":10,"head_sha":"other","status":"completed","conclusion":"success","created_at":"2026-12-01T09:00:00Z"}
        ]}
        """)

        let statuses = try await sut.commitStatuses(for: ["sha1", "sha2", "sha3"], branch: "main", in: repository)

        XCTAssertEqual(statuses, ["sha1": .failed, "sha2": .running])
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests.first?.queryValue("branch"), "main")
    }

    func testWithoutABranchEachCommitIsLookedUpUpToTheCap() async throws {
        transport.on("/repos/octocat/hello/actions/runs", body: #"{"workflow_runs":[]}"#)
        let shas = (0..<15).map { "sha\($0)" }

        let statuses = try await sut.commitStatuses(for: shas, branch: nil, in: repository)

        XCTAssertTrue(statuses.isEmpty)
        XCTAssertEqual(transport.requests.count, CodeHostBrowsingLimits.commitStatusLookups)
        XCTAssertEqual(transport.requests.first?.queryValue("head_sha"), "sha0")
    }

    func testNoCommitsMeansNoRequest() async throws {
        let statuses = try await sut.commitStatuses(for: [], branch: "main", in: repository)

        XCTAssertTrue(statuses.isEmpty)
        XCTAssertTrue(transport.requests.isEmpty)
    }
}
