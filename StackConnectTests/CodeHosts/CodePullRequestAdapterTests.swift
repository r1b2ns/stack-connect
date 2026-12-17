import XCTest
@testable import StackConnect

/// The pull request reads and writes of the three live adapters (plan
/// `pull-request-reviews.md`, phase 1) over stubbed HTTP: paths, methods,
/// bodies, the mapping of details, reviewers, threads and merge states, the
/// error mapping of a write, GitLab's Request changes fallback and Azure
/// DevOps' votes.
final class CodePullRequestAdapterTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    private func body(of request: URLRequest?) throws -> [String: Any] {
        let data = try XCTUnwrap(request?.httpBody, "no body")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func writes() -> [URLRequest] {
        transport.requests.filter { $0.httpMethod != "GET" }
    }

    // MARK: - Factory

    func testTheLiveFactoryServesAReaderAndAWriterForEveryHost() {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let credentials = CodeHostCredentials(host: host, token: "t", instanceURL: URL(string: "https://gitlab.example.com"), organization: "org")
            XCTAssertNotNil(LiveCodeHostProviderFactory().makePullRequestReader(credentials: credentials), "\(host)")
            XCTAssertNotNil(LiveCodeHostProviderFactory().makePullRequestWriter(credentials: credentials), "\(host)")
        }
    }

    // MARK: - GitHub

    private func github() -> GitHubCodeHostProvider {
        GitHubCodeHostProvider(token: "ghp_secret", transport: transport)
    }

    private let githubRepository = CodeHostFixtures.repository(path: "octocat/hello")
    private let me = CodeHostUser(login: "rubens", displayName: "Rubens")

    private func stubGitHubPull(state: String = "blocked", author: String = "ana-lima") {
        transport.on("/repos/octocat/hello/pulls/128", body: """
        {"number":128,"title":"feat(code): select tags like branches","body":"Lets you pick a tag.","user":{"login":"\(author)"},
         "state":"open","draft":false,"merged":false,"merged_at":null,
         "head":{"ref":"feature/tags","sha":"headsha","repo":{"full_name":"octocat/hello"}},
         "base":{"ref":"main","sha":"basesha","repo":{"full_name":"octocat/hello"}},
         "created_at":"2026-12-09T10:00:00Z","html_url":"https://github.com/octocat/hello/pull/128",
         "mergeable":true,"mergeable_state":"\(state)","additions":38,"deletions":6,"changed_files":4,
         "requested_reviewers":[{"login":"rubens"}],"requested_teams":[{"slug":"ios","name":"iOS"}]}
        """)
        transport.on("/repos/octocat/hello", body: """
        {"id":1,"name":"hello","full_name":"octocat/hello","allow_merge_commit":false,"allow_squash_merge":true,
         "allow_rebase_merge":true,"delete_branch_on_merge":false}
        """)
        transport.on("/repos/octocat/hello/pulls/128/reviews", body: """
        [{"id":1,"user":{"login":"diego-s"},"state":"APPROVED","body":"Looks good.","submitted_at":"2026-12-09T11:00:00Z"},
         {"id":2,"user":{"login":"marina-k"},"state":"COMMENTED","body":"","submitted_at":"2026-12-09T11:10:00Z"},
         {"id":3,"user":{"login":"marina-k"},"state":"CHANGES_REQUESTED","body":"Please page.","submitted_at":"2026-12-09T11:20:00Z"},
         {"id":4,"user":{"login":"diego-s"},"state":"COMMENTED","body":"","submitted_at":"2026-12-09T11:30:00Z"},
         {"id":5,"user":{"login":"ana-lima"},"state":"COMMENTED","body":"Thanks","submitted_at":"2026-12-09T11:40:00Z"},
         {"id":6,"user":{"login":"lukas-k"},"state":"DISMISSED","body":"","submitted_at":"2026-12-09T11:50:00Z"}]
        """)
        transport.on("/repos/octocat/hello/actions/runs", query: "head_sha=headsha", body: """
        {"total_count":2,"workflow_runs":[
          {"id":814,"name":"UI Tests","workflow_id":1,"head_branch":"feature/tags","head_sha":"headsha","status":"completed","conclusion":"failure","run_started_at":"2026-12-09T10:05:00Z"},
          {"id":815,"name":"Lint","workflow_id":2,"head_branch":"feature/tags","head_sha":"headsha","status":"completed","conclusion":"success","run_started_at":"2026-12-09T10:04:00Z"}]}
        """)
    }

    func testGitHubDetailMapsStateMethodsAndABlockedMerge() async throws {
        stubGitHubPull()

        let detail = try await github().pullRequestDetail(number: 128, in: githubRepository, viewer: me)

        XCTAssertEqual(detail.title, "feat(code): select tags like branches")
        XCTAssertEqual(detail.body, "Lets you pick a tag.")
        XCTAssertEqual(detail.state, .open)
        XCTAssertEqual(detail.sourceBranch, "feature/tags")
        XCTAssertEqual(detail.targetBranch, "main")
        XCTAssertEqual(detail.headSHA, "headsha")
        XCTAssertEqual(detail.baseSHA, "basesha")
        XCTAssertFalse(detail.isOwnedByTokenUser)
        XCTAssertEqual(detail.allowedMergeMethods, [.squash, .rebase])
        XCTAssertEqual(detail.preferredMergeMethod, .squash)
        XCTAssertFalse(detail.deletesSourceBranchByDefault)
        XCTAssertFalse(detail.isFromFork)
        XCTAssertEqual(detail.changedFilesCount, 4)
        XCTAssertEqual(detail.additions, 38)
        XCTAssertEqual(detail.deletions, 6)
        XCTAssertEqual(detail.mergeability, .blocked([.checksFailing, .changesRequested]),
                       "blocked is told apart from the head's runs and the reviews")
    }

    func testGitHubMergeableStates() {
        func pull(_ state: String?, mergeable: Bool? = true) -> GitHubPullRequestDetail {
            let json = """
            {"number":1,"title":"t","state":"open","mergeable":\(mergeable.map { "\($0)" } ?? "null"),
             "mergeable_state":\(state.map { "\"\($0)\"" } ?? "null")}
            """
            return try! JSONDecoder().decode(GitHubPullRequestDetail.self, from: Data(json.utf8))
        }
        func merge(_ state: String?, mergeable: Bool? = true, reviewers: [CodePullRequestReviewer] = [], runs: [CodePipelineRun] = []) -> CodePullRequestMergeability {
            GitHubCodeHostProvider.mergeability(of: pull(state, mergeable: mergeable), state: .open, reviewers: reviewers, runs: runs)
        }
        XCTAssertEqual(merge("clean"), .mergeable)
        XCTAssertEqual(merge("unstable"), .mergeable)
        XCTAssertEqual(merge("dirty"), .blocked([.conflicts]))
        XCTAssertEqual(merge("draft"), .blocked([.draft]))
        XCTAssertEqual(merge("behind"), .blocked([.behindTarget]))
        XCTAssertEqual(merge("unknown", mergeable: nil), .unknown)
        XCTAssertEqual(merge(nil, mergeable: false), .blocked([.conflicts]))
        XCTAssertEqual(merge("blocked"), .blocked([.approvalsMissing(nil)]), "no approval, no failing run")
        XCTAssertEqual(merge("blocked", reviewers: [CodePullRequestReviewer(id: "a", verdict: .approved)]), .blocked([.other("blocked")]))
        XCTAssertEqual(merge("blocked", reviewers: [CodePullRequestReviewer(id: "a", verdict: .approved)],
                             runs: [CodeCIFixtures.run("1", state: .running, conclusion: nil)]), .blocked([.checksPending]))
        XCTAssertEqual(GitHubCodeHostProvider.mergeability(of: pull("clean"), state: .merged, reviewers: [], runs: []), .blocked([.notOpen]))
    }

    func testGitHubReviewersKeepTheLatestVerdictPerUserAndTheViewerFirst() async throws {
        stubGitHubPull()

        let reviewers = try await github().reviewers(of: CodePullRequestReviewModelTests.detail(), in: githubRepository, viewer: me)

        XCTAssertEqual(reviewers.map(\.id), ["rubens", "diego-s", "marina-k", "lukas-k", "team:ios"])
        XCTAssertEqual(reviewers.map(\.verdict), [.pending, .approved, .changesRequested, .commented, .pending])
        XCTAssertTrue(reviewers[0].isViewer)
        XCTAssertTrue(reviewers[4].isTeam)
        XCTAssertFalse(reviewers.contains { $0.id == "ana-lima" }, "the author's own reviews are left out")
    }

    func testGitHubDetailOfYourOwnPullRequest() async throws {
        stubGitHubPull(state: "clean", author: "rubens")
        let detail = try await github().pullRequestDetail(number: 128, in: githubRepository, viewer: me)
        XCTAssertTrue(detail.isOwnedByTokenUser)
        XCTAssertEqual(detail.mergeability, .mergeable)
    }

    func testGitHubChangedFilesArePagedWithTheirPatches() async throws {
        transport.on("/repos/octocat/hello/pulls/128/files", query: "page=1",
                     headers: ["Link": #"<https://api.github.com/repos/octocat/hello/pulls/128/files?page=2>; rel="next""#], body: """
        [{"filename":"a.swift","status":"modified","additions":1,"deletions":1,"patch":"@@ -1,1 +1,1 @@\\n-a\\n+b"},
         {"filename":"new.swift","previous_filename":"old.swift","status":"renamed","additions":0,"deletions":0}]
        """)

        let page = try await github().changedFiles(of: CodePullRequestReviewModelTests.detail(), in: githubRepository, cursor: nil)

        XCTAssertEqual(page.items.map(\.path), ["a.swift", "new.swift"])
        XCTAssertEqual(page.items[1].previousPath, "old.swift")
        XCTAssertEqual(page.nextCursor, "2")
        XCTAssertEqual(transport.requests.first?.queryValue("per_page"), "100")
        let diff = try await github().fileDiff(of: page.items[0], in: CodePullRequestReviewModelTests.detail(), repository: githubRepository)
        XCTAssertEqual(diff.additions, 1)
        XCTAssertEqual(diff.deletions, 1)
    }

    func testGitHubConversationGroupsReviewCommentsIntoThreads() async throws {
        transport.on("/repos/octocat/hello/issues/128/comments", status: 403, body: #"{"message":"Resource not accessible"}"#)
        transport.on("/repos/octocat/hello/pulls/128/reviews", body: """
        [{"id":9,"user":{"login":"diego-s"},"state":"APPROVED","body":"Looks good.","submitted_at":"2026-12-09T09:00:00Z"}]
        """)
        transport.on("/repos/octocat/hello/pulls/128/comments", body: """
        [{"id":77,"user":{"login":"marina-k"},"body":"This list doesn't page.","path":"CodeTagsView.swift","line":42,"side":"RIGHT","created_at":"2026-12-09T10:00:00Z"},
         {"id":78,"user":{"login":"rubens"},"body":"Agreed.","path":"CodeTagsView.swift","line":42,"side":"RIGHT","in_reply_to_id":77,"created_at":"2026-12-09T10:05:00Z"},
         {"id":80,"user":{"login":"lukas-k"},"body":"Old line.","path":"a.swift","line":null,"original_line":7,"side":"LEFT","created_at":"2026-12-09T08:00:00Z"}]
        """)

        let threads = try await github().conversation(of: CodePullRequestReviewModelTests.detail(), in: githubRepository, viewer: me)

        XCTAssertEqual(threads.map(\.id), ["80", "review.9", "77"], "oldest first; Issues refused leaves the rest")
        let line = try XCTUnwrap(threads.last)
        XCTAssertEqual(line.kind, .line)
        XCTAssertEqual(line.position, CodeReviewLinePosition(path: "CodeTagsView.swift", oldLine: nil, newLine: 42, side: .new))
        XCTAssertEqual(line.comments.map(\.body), ["This list doesn't page.", "Agreed."])
        XCTAssertTrue(line.comments[1].isViewer)
        XCTAssertTrue(line.canReply)
        XCTAssertNil(line.isResolved)
        let outdated = threads[0]
        XCTAssertTrue(outdated.isOutdated)
        XCTAssertEqual(outdated.position?.side, .old)
        XCTAssertEqual(outdated.position?.oldLine, 7)
        XCTAssertEqual(threads[1].kind, .review)
        XCTAssertEqual(threads[1].root?.verdict, .approved)
        XCTAssertFalse(threads[1].canReply)
    }

    func testGitHubSubmitsOneReviewWithLineAndSide() async throws {
        transport.on("/repos/octocat/hello/pulls/128/reviews", method: "POST", body: #"{"id":10}"#)
        let comments = [
            CodeReviewDraftComment(id: "1", position: CodeReviewLinePosition(path: "CodeTagsView.swift", oldLine: nil, newLine: 42, side: .new), body: "Page it"),
            CodeReviewDraftComment(id: "2", position: CodeReviewLinePosition(path: "a.swift", oldLine: 7, newLine: nil, side: .old), body: "Why?")
        ]

        try await github().submitReview(CodeReviewSubmission(verdict: .requestChanges, summary: " Please page. ", comments: comments),
                                         on: CodePullRequestReviewModelTests.detail(), in: githubRepository)

        let request = try XCTUnwrap(transport.requests(to: "/repos/octocat/hello/pulls/128/reviews").first)
        XCTAssertEqual(request.httpMethod, "POST")
        let sent = try body(of: request)
        XCTAssertEqual(sent["event"] as? String, "REQUEST_CHANGES")
        XCTAssertEqual(sent["body"] as? String, "Please page.")
        XCTAssertEqual(sent["commit_id"] as? String, "head")
        let lines = try XCTUnwrap(sent["comments"] as? [[String: Any]])
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0]["path"] as? String, "CodeTagsView.swift")
        XCTAssertEqual(lines[0]["line"] as? Int, 42)
        XCTAssertEqual(lines[0]["side"] as? String, "RIGHT")
        XCTAssertEqual(lines[1]["line"] as? Int, 7)
        XCTAssertEqual(lines[1]["side"] as? String, "LEFT")
        XCTAssertEqual(GitHubCodeHostProvider.event(.approve), "APPROVE")
        XCTAssertEqual(GitHubCodeHostProvider.event(.comment), "COMMENT")
    }

    func testApprovingYourOwnPullRequestIsRefusedBeforeAnyCall() async {
        var own = CodePullRequestReviewModelTests.detail()
        own.isOwnedByTokenUser = true
        let writers: [any CodePullRequestWriting] = [github(), gitlab(), azure()]
        for sut in writers {
            for verdict in [CodeReviewSubmissionVerdict.approve, .requestChanges] {
                do {
                    try await sut.submitReview(CodeReviewSubmission(verdict: verdict, summary: "x"), on: own, in: githubRepository)
                    XCTFail("\(sut.host) \(verdict) should throw")
                } catch {
                    XCTAssertEqual(error as? CodePullRequestWriteError, .ownPullRequest)
                }
            }
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testGitHubSingleCommentReplyAndGeneralComment() async throws {
        transport.on("/repos/octocat/hello/pulls/128/comments", method: "POST", status: 201, body: """
        {"id":90,"user":{"login":"rubens"},"body":"Nit","path":"a.swift","line":3,"side":"RIGHT","created_at":"2026-12-09T12:00:00Z"}
        """)
        transport.on("/repos/octocat/hello/pulls/128/comments/77/replies", method: "POST", status: 201, body: """
        {"id":91,"user":{"login":"rubens"},"body":"Done","path":"a.swift","line":3,"side":"RIGHT","in_reply_to_id":77,"created_at":"2026-12-09T12:01:00Z"}
        """)
        transport.on("/repos/octocat/hello/issues/128/comments", method: "POST", status: 201, body: """
        {"id":92,"user":{"login":"rubens"},"body":"Thanks","created_at":"2026-12-09T12:02:00Z"}
        """)
        transport.on("/user", body: #"{"login":"rubens","name":"Rubens"}"#)
        let sut = github()
        let detail = CodePullRequestReviewModelTests.detail()

        let thread = try await sut.addComment("Nit", at: CodeReviewLinePosition(path: "a.swift", oldLine: nil, newLine: 3, side: .new),
                                              on: detail, in: githubRepository)
        let lineThread = CodeReviewThread(id: "77", kind: .line, position: nil, comments: [], isResolved: nil, canReply: true)
        let reply = try await sut.reply("Done", to: lineThread, on: detail, in: githubRepository)
        let generalThread = CodeReviewThread(id: "issue.5", kind: .general, position: nil, comments: [], isResolved: nil, canReply: false)
        let answer = try await sut.reply("Thanks", to: generalThread, on: detail, in: githubRepository)

        XCTAssertEqual(thread.id, "90")
        XCTAssertEqual(thread.position?.newLine, 3)
        XCTAssertTrue(thread.comments.first?.isViewer ?? false)
        let single = try body(of: transport.requests(to: "/repos/octocat/hello/pulls/128/comments").first { $0.httpMethod == "POST" })
        XCTAssertEqual(single["commit_id"] as? String, "head")
        XCTAssertEqual(single["side"] as? String, "RIGHT")
        XCTAssertEqual(single["line"] as? Int, 3)
        XCTAssertEqual(reply.id, "91")
        XCTAssertEqual(answer.id, "issue.92", "a general comment is answered with a new conversation comment")
    }

    func testGitHubMergeSendsTheMethodAndShaThenDeletesTheBranch() async throws {
        transport.on("/repos/octocat/hello/pulls/128/merge", method: "PUT", body: #"{"merged":true,"sha":"m"}"#)
        transport.on("/repos/octocat/hello/git/refs/heads/feature/tags", method: "DELETE", status: 204, body: "")
        var detail = CodePullRequestReviewModelTests.detail()
        detail.deletesSourceBranchByDefault = false

        try await github().merge(detail, options: CodeMergeOptions(method: .squash, title: "Tags (#128)", message: "Body",
                                                                   deleteSourceBranch: true, expectedHeadSHA: "head"), in: githubRepository)

        let sent = try body(of: transport.requests(to: "/repos/octocat/hello/pulls/128/merge").first)
        XCTAssertEqual(sent["merge_method"] as? String, "squash")
        XCTAssertEqual(sent["sha"] as? String, "head")
        XCTAssertEqual(sent["commit_title"] as? String, "Tags (#128)")
        XCTAssertEqual(sent["commit_message"] as? String, "Body")
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/git/refs/heads/feature/tags").first?.httpMethod, "DELETE")
    }

    func testGitHubMergeLeavesTheBranchToTheRepositorySetting() async throws {
        transport.on("/repos/octocat/hello/pulls/128/merge", method: "PUT", body: #"{"merged":true}"#)
        try await github().merge(CodePullRequestReviewModelTests.detail(),
                                 options: CodeMergeOptions(method: .rebase, title: "ignored", deleteSourceBranch: true, expectedHeadSHA: nil),
                                 in: githubRepository)
        let sent = try body(of: transport.requests.first)
        XCTAssertEqual(sent["merge_method"] as? String, "rebase")
        XCTAssertNil(sent["commit_title"], "a rebase writes no commit")
        XCTAssertNil(sent["sha"])
        XCTAssertEqual(writes().count, 1, "delete_branch_on_merge does it")
    }

    func testGitHubMergeRefusalsAndScopes() async {
        let detail = CodePullRequestReviewModelTests.detail()
        let options = CodeMergeOptions(method: .squash, deleteSourceBranch: false, expectedHeadSHA: "old")
        func merge(_ status: Int, _ body: String) async -> Error? {
            let transport = StubCodeHostTransport()
            transport.on("/repos/octocat/hello/pulls/128/merge", method: "PUT", status: status, body: body)
            do {
                try await GitHubCodeHostProvider(token: "t", transport: transport).merge(detail, options: options, in: githubRepository)
                return nil
            } catch {
                return error
            }
        }
        let headMoved = await merge(409, #"{"message":"Head branch was modified. Review and try the merge again."}"#)
        XCTAssertEqual(headMoved as? CodePullRequestWriteError, .headChanged)
        let notMergeable = await merge(405, #"{"message":"Pull Request is not mergeable"}"#)
        XCTAssertEqual(notMergeable as? CodePullRequestWriteError, .actionRejected(hostMessage: "Pull Request is not mergeable"))
        let readOnly = await merge(403, #"{"message":"Resource not accessible by personal access token"}"#)
        XCTAssertEqual(readOnly as? CodeHostError, .missingScope)
    }

    func testGitHubWriteAccessIsTheCIProbe() async {
        transport.on("/repos/octocat/hello", headers: ["X-OAuth-Scopes": "repo, read:org"],
                     body: #"{"id":1,"name":"hello","full_name":"octocat/hello","permissions":{"admin":false,"maintain":false,"push":true}}"#)
        let writer: any CodePullRequestWriting = github()
        let access = await writer.writeAccess(to: githubRepository)
        XCTAssertEqual(access, .canWrite)
    }

    func testGitHubReviewSummariesReadTheFirstPullRequestsReviews() async throws {
        transport.on("/repos/octocat/hello/pulls/1/reviews", body: #"[{"id":1,"user":{"login":"a"},"state":"APPROVED","submitted_at":"2026-12-09T09:00:00Z"}]"#)
        transport.on("/repos/octocat/hello/pulls/2/reviews", body: #"[{"id":2,"user":{"login":"a"},"state":"CHANGES_REQUESTED","submitted_at":"2026-12-09T09:00:00Z"}]"#)
        var first = CodeHostFixtures.pull(1)
        first.requestedReviewers = ["rubens"]
        let summaries = await github().reviewSummaries(for: [first, CodeHostFixtures.pull(2)], in: githubRepository, viewer: me)
        XCTAssertEqual(summaries[1]?.state, .reviewPending)
        XCTAssertEqual(summaries[1]?.approvals, 1)
        XCTAssertEqual(summaries[2]?.state, .changesRequested)
    }

    // MARK: - GitLab

    private func gitlab() -> GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)
    }

    private let gitlabRepository = CodeHostFixtures.repository(.gitlab, path: "group/app", id: "42")
    private let gitlabMe = CodeHostUser(login: "rubens", displayName: "Rubens")
    private let mr = "/api/v4/projects/42/merge_requests/7"

    private func gitlabDetail() -> CodePullRequestDetail {
        var detail = CodePullRequestReviewModelTests.detail()
        detail.headSHA = "head"
        detail.baseSHA = "base"
        detail.startSHA = "start"
        return CodePullRequestDetail(number: 7, title: detail.title, body: "", author: "ana", authorDisplayName: nil, state: .open,
                                     sourceBranch: "feature/tags", targetBranch: "main", headSHA: "head", baseSHA: "base", startSHA: "start",
                                     createdAt: nil, webURL: nil, isOwnedByTokenUser: false, mergeability: .unknown,
                                     allowedMergeMethods: [.merge, .squash], defaultMergeMethod: .merge, deletesSourceBranchByDefault: false,
                                     changedFilesCount: nil, additions: nil, deletions: nil)
    }

    func testGitLabDetailMapsDiffRefsMergeStatusAndProjectSettings() async throws {
        transport.on(mr, body: """
        {"iid":7,"title":"Tags","description":"Desc","author":{"id":3,"username":"ana","name":"Ana Lima"},"state":"opened","draft":false,
         "source_branch":"feature/tags","target_branch":"main","sha":"head",
         "diff_refs":{"base_sha":"base","head_sha":"head","start_sha":"start"},
         "created_at":"2026-12-09T10:00:00Z","web_url":"https://gitlab.com/group/app/-/merge_requests/7",
         "detailed_merge_status":"not_approved","has_conflicts":false,"force_remove_source_branch":true,"changes_count":"1000+"}
        """)
        transport.on("/api/v4/projects/42", body: #"{"id":42,"merge_method":"ff","squash_option":"default_on","remove_source_branch_after_merge":false}"#)
        transport.on("\(mr)/approvals", body: #"{"approved_by":[],"approvals_left":2,"user_has_approved":false}"#)

        let detail = try await gitlab().pullRequestDetail(number: 7, in: gitlabRepository, viewer: gitlabMe)

        XCTAssertEqual(detail.headSHA, "head")
        XCTAssertEqual(detail.baseSHA, "base")
        XCTAssertEqual(detail.startSHA, "start")
        XCTAssertEqual(detail.authorDisplayName, "Ana Lima")
        XCTAssertEqual(detail.mergeability, .blocked([.approvalsMissing(2)]))
        XCTAssertEqual(detail.allowedMergeMethods, [.squash, .fastForward])
        XCTAssertEqual(detail.preferredMergeMethod, .squash)
        XCTAssertTrue(detail.deletesSourceBranchByDefault)
        XCTAssertEqual(detail.changedFilesCount, 1000)
    }

    func testGitLabMergeStatusesAndMethods() throws {
        func request(_ status: String?, state: String = "opened", pipeline: String? = nil) throws -> GitLabMergeRequestDetail {
            let json = """
            {"iid":1,"title":"t","state":"\(state)","detailed_merge_status":\(status.map { "\"\($0)\"" } ?? "null"),
             "head_pipeline":\(pipeline.map { "{\"status\":\"\($0)\"}" } ?? "null")}
            """
            return try JSONDecoder().decode(GitLabMergeRequestDetail.self, from: Data(json.utf8))
        }
        func merge(_ status: String?, pipeline: String? = nil) throws -> CodePullRequestMergeability {
            GitLabCodeHostProvider.mergeability(of: try request(status, pipeline: pipeline), state: .open, approvals: nil)
        }
        XCTAssertEqual(try merge("mergeable"), .mergeable)
        XCTAssertEqual(try merge("conflict"), .blocked([.conflicts]))
        XCTAssertEqual(try merge("ci_must_pass", pipeline: "failed"), .blocked([.checksFailing]))
        XCTAssertEqual(try merge("ci_must_pass", pipeline: "running"), .blocked([.checksPending]))
        XCTAssertEqual(try merge("ci_still_running"), .blocked([.checksPending]))
        XCTAssertEqual(try merge("draft_status"), .blocked([.draft]))
        XCTAssertEqual(try merge("discussions_not_resolved"), .blocked([.unresolvedThreads]))
        XCTAssertEqual(try merge("need_rebase"), .blocked([.behindTarget]))
        XCTAssertEqual(try merge("requested_changes"), .blocked([.changesRequested]))
        XCTAssertEqual(try merge("checking"), .unknown)
        XCTAssertEqual(try merge("jira_association_missing"), .blocked([.other("jira_association_missing")]))
        XCTAssertEqual(try merge(nil), .unknown)

        func methods(_ json: String) throws -> ([CodeMergeMethod], CodeMergeMethod) {
            GitLabCodeHostProvider.mergeMethods(try JSONDecoder().decode(GitLabProjectMergeSettings.self, from: Data(json.utf8)))
        }
        XCTAssertEqual(try methods(#"{"merge_method":"merge","squash_option":"never"}"#).0, [.merge])
        XCTAssertEqual(try methods(#"{"merge_method":"rebase_merge","squash_option":"always"}"#).0, [.squash])
        XCTAssertEqual(try methods(#"{"merge_method":"rebase_merge","squash_option":"default_off"}"#).0, [.rebaseMerge, .squash])
        XCTAssertEqual(GitLabCodeHostProvider.mergeMethods(nil).0, [.merge, .squash])
    }

    func testGitLabReviewersCombineApprovalsAndReviewerStates() async throws {
        transport.on(mr, body: #"{"iid":7,"title":"t","reviewers":[{"username":"rubens"},{"username":"marina"},{"username":"diego"}]}"#)
        transport.on("\(mr)/approvals", body: #"{"approved_by":[{"user":{"username":"diego","name":"Diego"}},{"user":{"username":"lukas"}}],"approvals_left":0}"#)
        transport.on("\(mr)/reviewers", body: """
        [{"user":{"username":"rubens"},"state":"unreviewed"},{"user":{"username":"marina"},"state":"requested_changes"},
         {"user":{"username":"diego"},"state":"reviewed"}]
        """)

        let reviewers = try await gitlab().reviewers(of: gitlabDetail(), in: gitlabRepository, viewer: gitlabMe)

        XCTAssertEqual(reviewers.map(\.id), ["rubens", "marina", "diego", "lukas"])
        XCTAssertEqual(reviewers.map(\.verdict), [.pending, .changesRequested, .approved, .approved])
        XCTAssertTrue(reviewers[0].isViewer)
        XCTAssertEqual(reviewers[2].displayName, "Diego")
    }

    func testGitLabConversationLeavesSystemNotesOut() async throws {
        transport.on("\(mr)/discussions", body: """
        [{"id":"d1","notes":[{"id":1,"body":"approved this merge request","system":true,"created_at":"2026-12-09T09:00:00Z"}]},
         {"id":"d2","notes":[{"id":2,"type":"DiffNote","body":"Page it","author":{"username":"marina"},"created_at":"2026-12-09T10:00:00Z",
           "resolvable":true,"resolved":false,"position":{"old_path":"a.swift","new_path":"a.swift","old_line":null,"new_line":42}},
          {"id":3,"body":"OK","author":{"username":"rubens"},"created_at":"2026-12-09T10:05:00Z","resolvable":true,"resolved":false}]},
         {"id":"d3","notes":[{"id":4,"body":"Thanks","author":{"username":"ana"},"created_at":"2026-12-09T08:00:00Z"}]},
         {"id":"d4","notes":[{"id":5,"body":"Old","author":{"username":"ana"},"created_at":"2026-12-09T07:00:00Z","resolvable":true,"resolved":true,
           "position":{"old_path":"b.swift","new_path":"b.swift","old_line":3,"new_line":null}}]}]
        """)

        let threads = try await gitlab().conversation(of: gitlabDetail(), in: gitlabRepository, viewer: gitlabMe)

        XCTAssertEqual(threads.map(\.id), ["d4", "d3", "d2"])
        XCTAssertEqual(threads[0].position, CodeReviewLinePosition(path: "b.swift", oldLine: 3, newLine: nil, side: .old))
        XCTAssertEqual(threads[0].isResolved, true)
        XCTAssertEqual(threads[1].kind, .general)
        XCTAssertNil(threads[1].isResolved)
        XCTAssertEqual(threads[2].kind, .line)
        XCTAssertEqual(threads[2].position?.newLine, 42)
        XCTAssertEqual(threads[2].isResolved, false)
        XCTAssertTrue(threads[2].comments[1].isViewer)
    }

    func testGitLabRequestChangesRevokesTheApprovalAndPostsANote() async throws {
        transport.on("\(mr)/draft_notes", method: "POST", status: 201, body: #"{"id":1}"#)
        transport.on("\(mr)/draft_notes/bulk_publish", method: "POST", status: 204, body: "")
        transport.on("\(mr)/approvals", body: #"{"approved_by":[{"user":{"username":"rubens"}}],"user_has_approved":true}"#)
        transport.on("\(mr)/unapprove", method: "POST", status: 201, body: "{}")
        transport.on("\(mr)/notes", method: "POST", status: 201, body: #"{"id":9,"body":"x"}"#)
        let comment = CodeReviewDraftComment(id: "1", position: CodeReviewLinePosition(path: "a.swift", oldLine: 40, newLine: 42, side: .new), body: "Page it")

        try await gitlab().submitReview(CodeReviewSubmission(verdict: .requestChanges, summary: "Please page.", comments: [comment]),
                                         on: gitlabDetail(), in: gitlabRepository)

        XCTAssertEqual(writes().map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }, [
            "POST \(mr)/draft_notes", "POST \(mr)/draft_notes/bulk_publish", "POST \(mr)/unapprove", "POST \(mr)/notes"
        ])
        let draft = try body(of: writes()[0])
        XCTAssertEqual(draft["note"] as? String, "Page it")
        let position = try XCTUnwrap(draft["position"] as? [String: Any])
        XCTAssertEqual(position["position_type"] as? String, "text")
        XCTAssertEqual(position["base_sha"] as? String, "base")
        XCTAssertEqual(position["start_sha"] as? String, "start")
        XCTAssertEqual(position["head_sha"] as? String, "head")
        XCTAssertEqual(position["new_path"] as? String, "a.swift")
        XCTAssertEqual(position["new_line"] as? Int, 42)
        XCTAssertEqual(position["old_line"] as? Int, 40, "an unchanged line sends both numbers")
        XCTAssertEqual(try body(of: writes()[3])["body"] as? String, "**Changes requested**\n\nPlease page.")
    }

    func testGitLabRequestChangesWithoutAnApprovalOnlyPostsTheNote() async throws {
        transport.on("\(mr)/approvals", body: #"{"approved_by":[],"user_has_approved":false}"#)
        transport.on("\(mr)/notes", method: "POST", status: 201, body: #"{"id":9,"body":"x"}"#)

        try await gitlab().submitReview(CodeReviewSubmission(verdict: .requestChanges), on: gitlabDetail(), in: gitlabRepository)

        XCTAssertEqual(writes().map { $0.url?.path }, ["\(mr)/notes"])
        XCTAssertEqual(try body(of: writes()[0])["body"] as? String, "**Changes requested**")
    }

    func testGitLabApproveSendsTheHeadAndARemovedLineKeepsItsOldNumberOnly() async throws {
        transport.on("\(mr)/draft_notes", method: "POST", status: 201, body: #"{"id":1}"#)
        transport.on("\(mr)/draft_notes/bulk_publish", method: "POST", status: 204, body: "")
        transport.on("\(mr)/approve", method: "POST", status: 201, body: "{}")
        let removed = CodeReviewDraftComment(id: "1", position: CodeReviewLinePosition(path: "a.swift", oldLine: 7, newLine: nil, side: .old), body: "Why?")

        try await gitlab().submitReview(CodeReviewSubmission(verdict: .approve, comments: [removed]), on: gitlabDetail(), in: gitlabRepository)

        let position = try XCTUnwrap(try body(of: writes()[0])["position"] as? [String: Any])
        XCTAssertEqual(position["old_line"] as? Int, 7)
        XCTAssertNil(position["new_line"])
        XCTAssertEqual(writes().last?.url?.path, "\(mr)/approve")
        XCTAssertEqual(try body(of: writes().last)["sha"] as? String, "head")
    }

    func testGitLabWritesThatAreRefused() async {
        func approve(_ status: Int) async -> Error? {
            let transport = StubCodeHostTransport()
            transport.on("\(mr)/approve", method: "POST", status: status, body: #"{"message":"401 Unauthorized"}"#)
            let sut = GitLabCodeHostProvider(token: "t", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)
            do {
                try await sut.submitReview(CodeReviewSubmission(verdict: .approve), on: gitlabDetail(), in: gitlabRepository)
                return nil
            } catch {
                return error
            }
        }
        let notAllowed = await approve(401)
        XCTAssertEqual(notAllowed as? CodePullRequestWriteError, .actionRejected(hostMessage: "401 Unauthorized"),
                       "GitLab's 401 on approve is a user who can't approve, not a bad token")
        let readApi = await approve(403)
        XCTAssertEqual(readApi as? CodeHostError, .missingScope)
        let moved = await approve(409)
        XCTAssertEqual(moved as? CodePullRequestWriteError, .headChanged)
    }

    func testGitLabMergeAndComments() async throws {
        transport.on("\(mr)/merge", method: "PUT", body: #"{"iid":7,"state":"merged"}"#)
        transport.on("\(mr)/discussions", method: "POST", status: 201, body: """
        {"id":"d9","notes":[{"id":11,"body":"Nit","author":{"username":"rubens"},"created_at":"2026-12-09T12:00:00Z",
          "position":{"old_path":"a.swift","new_path":"a.swift","new_line":3}}]}
        """)
        transport.on("\(mr)/discussions/d9/notes", method: "POST", status: 201, body: #"{"id":12,"body":"Done","author":{"username":"rubens"}}"#)
        transport.on("/api/v4/user", body: #"{"username":"rubens","name":"Rubens"}"#)
        let sut = gitlab()

        try await sut.merge(gitlabDetail(), options: CodeMergeOptions(method: .squash, message: "Tags", deleteSourceBranch: true,
                                                                      expectedHeadSHA: "head"), in: gitlabRepository)
        let thread = try await sut.addComment("Nit", at: CodeReviewLinePosition(path: "a.swift", oldLine: nil, newLine: 3, side: .new),
                                              on: gitlabDetail(), in: gitlabRepository)
        let reply = try await sut.reply("Done", to: thread, on: gitlabDetail(), in: gitlabRepository)

        let merge = try body(of: transport.requests(to: "\(mr)/merge").first)
        XCTAssertEqual(merge["squash"] as? Bool, true)
        XCTAssertEqual(merge["should_remove_source_branch"] as? Bool, true)
        XCTAssertEqual(merge["sha"] as? String, "head")
        XCTAssertEqual(merge["squash_commit_message"] as? String, "Tags")
        XCTAssertNil(merge["merge_commit_message"])
        XCTAssertEqual(thread.id, "d9")
        XCTAssertEqual(thread.position?.newLine, 3)
        XCTAssertTrue(thread.comments[0].isViewer)
        XCTAssertEqual(reply.id, "12")
    }

    // MARK: - Azure DevOps

    private func azure() -> AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }

    private let azureRepository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/Trailhead", id: "r1")
    private let pr = "/northwind/Mobile/_apis/git/repositories/r1/pullrequests/12"

    private func azureDetail() -> CodePullRequestDetail {
        CodePullRequestDetail(number: 12, title: "Notes", body: "", author: "Jordan", authorDisplayName: nil, state: .open,
                              sourceBranch: "feature/notes", targetBranch: "main", headSHA: "head", baseSHA: "base", latestIterationId: 3,
                              createdAt: nil, webURL: nil, isOwnedByTokenUser: false, mergeability: .unknown,
                              allowedMergeMethods: [.merge, .squash], defaultMergeMethod: .squash, deletesSourceBranchByDefault: false,
                              changedFilesCount: nil, additions: nil, deletions: nil)
    }

    private func stubAzurePull() {
        transport.on(pr, body: """
        {"pullRequestId":12,"title":"Notes","description":"Desc","status":"active","isDraft":false,
         "createdBy":{"id":"author-id","displayName":"Jordan Avery"},"creationDate":"2026-12-09T10:00:00.1234567Z",
         "sourceRefName":"refs/heads/feature/notes","targetRefName":"refs/heads/main","mergeStatus":"succeeded",
         "lastMergeSourceCommit":{"commitId":"head"},"lastMergeTargetCommit":{"commitId":"target"},
         "reviewers":[{"id":"me-id","displayName":"Rubens","vote":0,"isRequired":true},
                      {"id":"rev-2","displayName":"Ana","uniqueName":"ana@x.com","vote":10},
                      {"id":"rev-3","displayName":"Diego","vote":-5},
                      {"id":"team","displayName":"[Mobile]\\\\Team","vote":0,"isContainer":true},
                      {"id":"gone","displayName":"Gone","vote":0,"hasDeclined":true}],
         "completionOptions":{"deleteSourceBranch":true,"mergeStrategy":"squash"},
         "repository":{"project":{"id":"project-id"}}}
        """)
        transport.on("\(pr)/iterations", body: #"{"value":[{"id":3,"sourceRefCommit":{"commitId":"head"},"commonRefCommit":{"commitId":"base"}},{"id":1}]}"#)
        transport.on("/northwind/Mobile/_apis/policy/evaluations", query: "artifactId=vstfs:///CodeReview/CodeReviewId/project-id/12", body: """
        {"value":[
          {"status":"rejected","configuration":{"isEnabled":true,"isBlocking":true,"type":{"id":"0609b952-1397-4640-95ec-e00a01b2c241","displayName":"Build"}}},
          {"status":"approved","configuration":{"isEnabled":true,"isBlocking":true,"type":{"id":"fa4e907d-c16b-4a4c-9dfa-4916e5d171ab","displayName":"Require a merge strategy"},
            "settings":{"allowNoFastForward":false,"allowSquash":true,"allowRebase":true}}},
          {"status":"running","configuration":{"isEnabled":true,"isBlocking":true,"type":{"id":"x","displayName":"Status check"}}},
          {"status":"rejected","configuration":{"isEnabled":true,"isBlocking":false,"type":{"id":"y","displayName":"Optional"}}}]}
        """)
        transport.on("/northwind/_apis/connectionData", body: #"{"authenticatedUser":{"id":"me-id"}}"#)
    }

    func testAzureDetailMapsIterationPoliciesAndVotes() async throws {
        stubAzurePull()

        let detail = try await azure().pullRequestDetail(number: 12, in: azureRepository, viewer: nil)

        XCTAssertEqual(detail.headSHA, "head")
        XCTAssertEqual(detail.baseSHA, "base", "the latest iteration's common commit")
        XCTAssertEqual(detail.latestIterationId, 3)
        XCTAssertEqual(detail.sourceBranch, "feature/notes")
        XCTAssertFalse(detail.isOwnedByTokenUser)
        XCTAssertEqual(detail.allowedMergeMethods, [.squash, .rebase])
        XCTAssertEqual(detail.preferredMergeMethod, .squash)
        XCTAssertTrue(detail.deletesSourceBranchByDefault)
        XCTAssertEqual(detail.mergeability, .blocked([.checksFailing, .policy("Status check"), .approvalsMissing(nil)]),
                       "a required reviewer without an approval")
        XCTAssertEqual(detail.webURL?.absoluteString, "https://example.com/northwind/Mobile/Trailhead/pullrequest/12")
    }

    func testAzureReviewersAreVotes() async throws {
        stubAzurePull()

        let reviewers = try await azure().reviewers(of: azureDetail(), in: azureRepository, viewer: CodeHostUser(login: "northwind", id: "me-id"))

        XCTAssertEqual(reviewers.map(\.id), ["me-id", "rev-2", "rev-3", "team"])
        XCTAssertEqual(reviewers.map(\.verdict), [.pending, .approved, .waitingForAuthor, .pending])
        XCTAssertTrue(reviewers[0].isViewer)
        XCTAssertTrue(reviewers[0].isRequired)
        XCTAssertTrue(reviewers[3].isTeam)
        XCTAssertEqual(reviewers[1].login, "ana@x.com")
    }

    func testAzureChangedFilesCarryTheirTrackingIdAndAFileIsDiffedOnDevice() async throws {
        transport.on("\(pr)/iterations/3/changes", body: """
        {"changeEntries":[{"changeTrackingId":5,"item":{"path":"/src/a.swift"},"changeType":"edit"},
                          {"changeTrackingId":6,"item":{"path":"/src","isFolder":true},"changeType":"edit"}],"nextSkip":100}
        """)
        transport.on("/northwind/Mobile/_apis/git/repositories/r1/items", query: "versionDescriptor.version=head", body: "one\ntwo\n")
        transport.on("/northwind/Mobile/_apis/git/repositories/r1/items", query: "versionDescriptor.version=base", body: "one\n")

        let page = try await azure().changedFiles(of: azureDetail(), in: azureRepository, cursor: nil)
        let diff = try await azure().fileDiff(of: page.items[0], in: azureDetail(), repository: azureRepository)

        XCTAssertEqual(page.items.map(\.path), ["src/a.swift"])
        XCTAssertEqual(page.items[0].changeTrackingId, 5)
        XCTAssertEqual(page.nextCursor, "100")
        XCTAssertEqual(transport.requests(to: "\(pr)/iterations/3/changes").first?.queryValue("$compareTo"), "0")
        XCTAssertEqual(diff.additions, 1)
        XCTAssertEqual(diff.deletions, 0)
    }

    func testAzureConversationMapsThreadContextAndStatus() async throws {
        transport.on("\(pr)/threads", body: """
        {"value":[
          {"id":1,"status":"active","threadContext":{"filePath":"/src/a.swift","rightFileStart":{"line":42}},
           "comments":[{"id":1,"author":{"id":"rev-2","displayName":"Ana"},"content":"Page it","publishedDate":"2026-12-09T10:00:00Z","commentType":"text"},
                       {"id":2,"parentCommentId":1,"author":{"id":"me-id","displayName":"Rubens"},"content":"OK","publishedDate":"2026-12-09T10:05:00Z","commentType":"text"}]},
          {"id":2,"status":"fixed","comments":[{"id":1,"author":{"displayName":"Ana"},"content":"General","publishedDate":"2026-12-09T09:00:00Z"}]},
          {"id":3,"properties":{"CodeReviewThreadType":{"$value":"VoteUpdate"}},"comments":[{"id":1,"content":"voted 10","commentType":"system"}]},
          {"id":4,"threadContext":{"filePath":"/src/b.swift","leftFileStart":{"line":7}},
           "comments":[{"id":1,"author":{"displayName":"Diego"},"content":"Removed?","publishedDate":"2026-12-09T08:00:00Z"}]}]}
        """)

        let threads = try await azure().conversation(of: azureDetail(), in: azureRepository, viewer: CodeHostUser(login: "northwind", id: "me-id"))

        XCTAssertEqual(threads.map(\.id), ["4", "2", "1"], "the vote thread is left out")
        XCTAssertEqual(threads[0].position, CodeReviewLinePosition(path: "src/b.swift", oldLine: 7, newLine: nil, side: .old))
        XCTAssertNil(threads[0].isResolved)
        XCTAssertEqual(threads[1].kind, .general)
        XCTAssertEqual(threads[1].isResolved, true)
        XCTAssertEqual(threads[2].position?.newLine, 42)
        XCTAssertEqual(threads[2].isResolved, false)
        XCTAssertEqual(threads[2].comments.map(\.id), ["1.1", "1.2"])
        XCTAssertTrue(threads[2].comments[1].isViewer)
    }

    func testAzureApproveSendsThreadsThenTheVote() async throws {
        transport.on("\(pr)/iterations/3/changes", body: #"{"changeEntries":[{"changeTrackingId":5,"item":{"path":"/src/a.swift"},"changeType":"edit"}]}"#)
        transport.on("\(pr)/threads", method: "POST", body: #"{"id":10,"comments":[{"id":1,"content":"x"}]}"#)
        transport.on("/northwind/_apis/connectionData", body: #"{"authenticatedUser":{"id":"me-id"}}"#)
        transport.on("\(pr)/reviewers/me-id", method: "PUT", body: #"{"vote":10}"#)
        let comment = CodeReviewDraftComment(id: "1", position: CodeReviewLinePosition(path: "src/a.swift", oldLine: nil, newLine: 42, side: .new), body: "Nice")

        try await azure().submitReview(CodeReviewSubmission(verdict: .approve, summary: "LGTM", comments: [comment]),
                                        on: azureDetail(), in: azureRepository)

        XCTAssertEqual(writes().map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }, [
            "POST \(pr)/threads", "POST \(pr)/threads", "PUT \(pr)/reviewers/me-id"
        ])
        let line = try body(of: writes()[0])
        let context = try XCTUnwrap(line["threadContext"] as? [String: Any])
        XCTAssertEqual(context["filePath"] as? String, "/src/a.swift")
        XCTAssertEqual((context["rightFileStart"] as? [String: Any])?["line"] as? Int, 42)
        XCTAssertNil(context["leftFileStart"])
        let prContext = try XCTUnwrap(line["pullRequestThreadContext"] as? [String: Any])
        XCTAssertEqual(prContext["changeTrackingId"] as? Int, 5)
        XCTAssertEqual((prContext["iterationContext"] as? [String: Any])?["secondComparingIteration"] as? Int, 3)
        let comments = try XCTUnwrap(line["comments"] as? [[String: Any]])
        XCTAssertEqual(comments.first?["content"] as? String, "Nice")
        XCTAssertEqual(comments.first?["parentCommentId"] as? Int, 0)
        let summary = try body(of: writes()[1])
        XCTAssertNil(summary["threadContext"])
        XCTAssertEqual((summary["comments"] as? [[String: Any]])?.first?["content"] as? String, "LGTM")
        XCTAssertEqual(try body(of: writes()[2])["vote"] as? Int, 10)
    }

    func testAzureRequestChangesVotesMinusTenAndCommentSendsNoVote() async throws {
        transport.on("/northwind/_apis/connectionData", body: #"{"authenticatedUser":{"id":"me-id"}}"#)
        transport.on("\(pr)/reviewers/me-id", method: "PUT", body: #"{"vote":-10}"#)
        transport.on("\(pr)/threads", method: "POST", body: #"{"id":10,"comments":[{"id":1,"content":"x"}]}"#)

        try await azure().submitReview(CodeReviewSubmission(verdict: .requestChanges), on: azureDetail(), in: azureRepository)
        try await azure().submitReview(CodeReviewSubmission(verdict: .comment, summary: "Just a note"), on: azureDetail(), in: azureRepository)

        XCTAssertEqual(writes().map { $0.httpMethod }, ["PUT", "POST"])
        XCTAssertEqual(try body(of: writes()[0])["vote"] as? Int, -10)
    }

    /// Prototype `PullRequestDetail.dc.html`: Azure DevOps' other votes.
    func testAzureApproveWithSuggestionsVotesFiveAndWaitForAuthorMinusFive() async throws {
        transport.on("/northwind/_apis/connectionData", body: #"{"authenticatedUser":{"id":"me-id"}}"#)
        transport.on("\(pr)/reviewers/me-id", method: "PUT", body: #"{"vote":5}"#)

        try await azure().submitReview(CodeReviewSubmission(verdict: .approveWithSuggestions), on: azureDetail(), in: azureRepository)
        try await azure().submitReview(CodeReviewSubmission(verdict: .waitForAuthor), on: azureDetail(), in: azureRepository)

        XCTAssertEqual(writes().map { $0.httpMethod }, ["PUT", "PUT"])
        XCTAssertEqual(try body(of: writes()[0])["vote"] as? Int, 5)
        XCTAssertEqual(try body(of: writes()[1])["vote"] as? Int, -5)
    }

    func testAzureMergeCompletesWithTheExpectedHead() async throws {
        transport.on(pr, method: "PATCH", body: #"{"pullRequestId":12,"status":"completed"}"#)

        try await azure().merge(azureDetail(), options: CodeMergeOptions(method: .rebaseMerge, message: "Merged PR 12", deleteSourceBranch: true,
                                                                         expectedHeadSHA: "seen"), in: azureRepository)

        let sent = try body(of: writes().first)
        XCTAssertEqual(sent["status"] as? String, "completed")
        XCTAssertEqual((sent["lastMergeSourceCommit"] as? [String: Any])?["commitId"] as? String, "seen")
        let options = try XCTUnwrap(sent["completionOptions"] as? [String: Any])
        XCTAssertEqual(options["mergeStrategy"] as? String, "rebaseMerge")
        XCTAssertEqual(options["deleteSourceBranch"] as? Bool, true)
        XCTAssertEqual(options["mergeCommitMessage"] as? String, "Merged PR 12")
        XCTAssertEqual(AzureDevOpsCodeHostProvider.mergeStrategy(.merge), "noFastForward")
    }

    func testAzureWritesWithoutTheScopeAreMissingScope() async {
        transport.on(pr, method: "PATCH", status: 401, body: "")
        do {
            try await azure().merge(azureDetail(), options: CodeMergeOptions(method: .squash, deleteSourceBranch: false, expectedHeadSHA: nil),
                                    in: azureRepository)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
        let access = await azure().writeAccess(to: azureRepository)
        XCTAssertEqual(access, .unknown)
    }

    func testAzureReviewSummariesComeFromOneListing() async {
        transport.on("/northwind/Mobile/_apis/git/repositories/r1/pullrequests", body: """
        {"value":[{"pullRequestId":12,"title":"a","mergeStatus":"conflicts","reviewers":[{"id":"rev","vote":10}]},
                  {"pullRequestId":13,"title":"b","reviewers":[{"id":"me-id","vote":0},{"id":"rev","vote":-10}]}]}
        """)
        let summaries = await azure().reviewSummaries(for: [CodeHostFixtures.pull(12), CodeHostFixtures.pull(13)], in: azureRepository,
                                                      viewer: CodeHostUser(login: "northwind", id: "me-id"))
        XCTAssertEqual(summaries[12]?.state, .conflicts)
        XCTAssertEqual(summaries[13]?.state, .reviewPending)
        XCTAssertEqual(summaries[13]?.changesRequested, true)
        XCTAssertEqual(transport.requests.count, 1)
    }
}
