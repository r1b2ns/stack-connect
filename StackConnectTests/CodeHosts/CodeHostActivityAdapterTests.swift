import XCTest
@testable import StackConnect

/// The activity calls of Today's phase 3 (plan `today.md` §6.3), per host,
/// from fixtures: pull / merge request comments (GitHub's conversation
/// comments told from issues', GitLab's system notes skipped, Azure DevOps'
/// threads capped and system ones skipped) and repository events (GitHub's
/// trimmed payloads, GitLab's date-only `after`, Azure DevOps' pushes and
/// completed pull requests).
final class CodeHostActivityAdapterTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    /// 2026-12-07T10:00:00Z
    private let since = Date(timeIntervalSince1970: 1_796_637_600)

    private func date(_ raw: String) -> Date {
        CodeHostDate.parse(raw)!
    }

    // MARK: - GitHub

    private var github: GitHubCodeHostProvider {
        GitHubCodeHostProvider(token: "ghp_secret", transport: transport)
    }

    private var githubRepository: CodeRepository {
        var repository = CodeHostFixtures.repository(.github, path: "octo/hello")
        repository.webURL = URL(string: "https://github.com/octo/hello")
        return repository
    }

    func testGitHubCommentsKeepPullRequestsOnlyAndReadReviewCommentsWithTheirLine() async throws {
        transport.on("/repos/octo/hello/issues/comments", body: #"""
        [{"id":1,"html_url":"https://github.com/octo/hello/pull/42#issuecomment-1","issue_url":"https://api.github.com/repos/octo/hello/issues/42",
          "body":"  LGTM  ","user":{"login":"ana"},"created_at":"2026-12-07T11:00:00Z","updated_at":"2026-12-07T11:00:00Z"},
         {"id":2,"html_url":"https://github.com/octo/hello/issues/7#issuecomment-2","issue_url":"https://api.github.com/repos/octo/hello/issues/7",
          "body":"An issue's comment","user":{"login":"bo"},"created_at":"2026-12-07T11:30:00Z"},
         {"id":3,"html_url":"https://example.com/somewhere","issue_url":"https://api.github.com/repos/octo/hello/issues/43",
          "body":"Known PR by number","user":{"login":"cy"},"created_at":"2026-12-07T12:00:00Z"},
         {"id":4,"html_url":"https://github.com/octo/hello/pull/42#issuecomment-4","issue_url":"https://api.github.com/repos/octo/hello/issues/42",
          "body":"Edited today, written last week","user":{"login":"ana"},"created_at":"2026-11-30T09:00:00Z","updated_at":"2026-12-07T10:30:00Z"},
         {"id":"not-a-number"}]
        """#)
        transport.on("/repos/octo/hello/pulls/comments", body: #"""
        [{"id":10,"pull_request_review_id":5,"path":"Sources/App.swift","line":12,"body":"Nit: rename",
          "user":{"login":"dee"},"created_at":"2026-12-07T13:00:00Z","html_url":"https://github.com/octo/hello/pull/42#discussion_r10",
          "pull_request_url":"https://api.github.com/repos/octo/hello/pulls/42"},
         {"id":11,"path":"README.md","line":null,"original_line":3,"body":"Outdated","user":{"login":"dee"},
          "created_at":"2026-12-07T12:30:00Z","html_url":"https://github.com/octo/hello/pull/44#discussion_r11",
          "pull_request_url":"https://api.github.com/repos/octo/hello/pulls/44"}]
        """#)

        let comments = try await github.pullRequestComments(in: githubRepository, since: since, pullRequests: [CodeHostFixtures.pull(43)])

        let issues = try XCTUnwrap(transport.requests(to: "/repos/octo/hello/issues/comments").first)
        XCTAssertEqual(issues.queryValue("since"), "2026-12-07T10:00:00Z")
        XCTAssertEqual(issues.queryValue("sort"), "updated")
        XCTAssertEqual(comments.map(\.id), ["review.10", "review.11", "issue.3", "issue.1"],
                       "newest first; the issue's comment, the old edited one and the unreadable one left out")
        let review = comments[0]
        XCTAssertEqual(review.pullRequestNumber, 42)
        XCTAssertEqual(review.location, "Sources/App.swift:12")
        XCTAssertTrue(review.isReviewComment)
        XCTAssertEqual(comments[1].line, 3, "the original line of an outdated review comment")
        XCTAssertEqual(comments[1].pullRequestNumber, 44)
        XCTAssertEqual(comments[2].pullRequestNumber, 43, "a known pull request by number")
        XCTAssertEqual(comments[3].body, "LGTM", "trimmed")
        XCTAssertEqual(comments[3].author, "ana")
        XCTAssertFalse(comments[3].isReviewComment)
        XCTAssertEqual(comments[3].webURL?.absoluteString, "https://github.com/octo/hello/pull/42#issuecomment-1")
    }

    func testGitHubCommentsWithoutIssuesPermissionStillReadReviewComments() async throws {
        transport.on("/repos/octo/hello/issues/comments", status: 403, body: #"{"message":"Resource not accessible"}"#)
        transport.on("/repos/octo/hello/pulls/comments", body: #"""
        [{"id":10,"path":"a.swift","line":1,"body":"x","user":{"login":"dee"},"created_at":"2026-12-07T13:00:00Z",
          "pull_request_url":"https://api.github.com/repos/octo/hello/pulls/42"}]
        """#)

        let comments = try await github.pullRequestComments(in: githubRepository, since: since, pullRequests: [])

        XCTAssertEqual(comments.map(\.id), ["review.10"])
    }

    func testGitHubLongCommentsAreCut() {
        let long = String(repeating: "a", count: CodeComment.excerptLimit + 50)

        let excerpt = CodeComment.excerpt(long)

        XCTAssertEqual(excerpt.count, CodeComment.excerptLimit + 1)
        XCTAssertTrue(excerpt.hasSuffix("…"))
    }

    func testGitHubEventsReadTrimmedPayloads() async throws {
        transport.on("/repos/octo/hello/events", body: #"""
        [{"id":"9","type":"PushEvent","actor":{"login":"ana"},"repo":{"name":"octo/hello"},
          "payload":{"repository_id":1,"push_id":99,"ref":"refs/heads/main","head":"9f1","before":"a2c"},"created_at":"2026-12-07T15:00:00Z"},
         {"id":"8","type":"PullRequestEvent","actor":{"login":"bo"},
          "payload":{"action":"merged","number":42,"pull_request":{"id":7,"number":42}},"created_at":"2026-12-07T14:00:00Z"},
         {"id":"7","type":"PullRequestEvent","actor":{"login":"cy"},
          "payload":{"action":"closed","number":41,"pull_request":{"number":41,"title":"Old flow","merged_at":"2026-12-07T13:00:00Z",
           "html_url":"https://github.com/octo/hello/pull/41","base":{"ref":"main"}}},"created_at":"2026-12-07T13:00:00Z"},
         {"id":"6","type":"PullRequestEvent","actor":{"login":"cy"},
          "payload":{"action":"closed","number":40,"pull_request":{"number":40,"merged":false}},"created_at":"2026-12-07T12:50:00Z"},
         {"id":"5","type":"PullRequestEvent","actor":{"login":"dee"},"payload":{"action":"opened","number":43},"created_at":"2026-12-07T12:00:00Z"},
         {"id":"4","type":"CreateEvent","actor":{"login":"ana"},"payload":{"ref":"v2.0.0","ref_type":"tag"},"created_at":"2026-12-07T11:30:00Z"},
         {"id":"3","type":"CreateEvent","actor":{"login":"ana"},"payload":{"ref":"feature/x","ref_type":"branch"},"created_at":"2026-12-07T11:20:00Z"},
         {"id":"2","type":"ReleaseEvent","actor":{"login":"ana"},
          "payload":{"action":"published","release":{"tag_name":"v2.0.0","name":"Two","html_url":"https://github.com/octo/hello/releases/tag/v2.0.0"}},
          "created_at":"2026-12-07T11:31:00Z"},
         {"id":"1","type":"IssueCommentEvent","actor":{"login":"bo"},
          "payload":{"action":"created","issue":{"number":43,"title":"New screen","pull_request":{}},"comment":{"html_url":"https://github.com/octo/hello/pull/43#issuecomment-5"}},
          "created_at":"2026-12-07T11:10:00Z"},
         {"id":"0","type":"WatchEvent","actor":{"login":"zed"},"payload":{"action":"started"},"created_at":"2026-12-07T11:00:00Z"},
         {"id":"-1","type":"PushEvent","actor":{"login":"ana"},"payload":{"ref":"refs/heads/main"},"created_at":"2026-12-06T08:00:00Z"},
         {"type":"PushEvent"}]
        """#)

        let events = try await github.activity(in: githubRepository, since: since)

        XCTAssertEqual(events.map(\.id), ["9", "8", "7", "5", "2", "4", "1"],
                       "newest first; branch creation, unmerged close, stars, older and unreadable events left out")
        let push = events[0]
        XCTAssertEqual(push.kind, .push)
        XCTAssertEqual(push.ref, "main")
        XCTAssertEqual(push.actor, "ana")
        XCTAssertNil(push.commitCount, "trimmed payloads carry no count")
        XCTAssertEqual(push.webURL?.absoluteString, "https://github.com/octo/hello/compare/a2c...9f1")
        let merged = events[1]
        XCTAssertEqual(merged.kind, .merge)
        XCTAssertEqual(merged.number, 42)
        XCTAssertNil(merged.title, "trimmed: the sync fills it from the stored pull requests")
        XCTAssertEqual(merged.webURL?.absoluteString, "https://github.com/octo/hello/pull/42")
        XCTAssertEqual(events[2].kind, .merge, "closed with merged_at")
        XCTAssertEqual(events[2].title, "Old flow")
        XCTAssertEqual(events[2].ref, "main")
        XCTAssertEqual(events[3].kind, .pullRequestOpened)
        XCTAssertEqual(events[4].kind, .release)
        XCTAssertEqual(events[4].ref, "v2.0.0")
        XCTAssertEqual(events[4].title, "Two")
        XCTAssertEqual(events[5].kind, .tag)
        XCTAssertEqual(events[5].ref, "v2.0.0")
        XCTAssertEqual(events[6].kind, .comment)
        XCTAssertEqual(events[6].number, 43)
        XCTAssertEqual(events[6].title, "New screen")
    }

    // MARK: - GitLab

    private var gitlab: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)
    }

    private var gitlabRepository: CodeRepository {
        var repository = CodeHostFixtures.repository(.gitlab, path: "group/app", id: "42")
        repository.webURL = URL(string: "https://gitlab.com/group/app")
        return repository
    }

    func testGitLabCommentsReadTheNotesOfUpdatedMergeRequestsWithoutSystemNotes() async throws {
        transport.on("/api/v4/projects/42/merge_requests", body: #"""
        [{"iid":7,"title":"Add widget","web_url":"https://gitlab.com/group/app/-/merge_requests/7","user_notes_count":3},
         {"iid":6,"title":"No comments","web_url":"https://gitlab.com/group/app/-/merge_requests/6","user_notes_count":0}]
        """#)
        transport.on("/api/v4/projects/42/merge_requests/7/notes", body: #"""
        [{"id":301,"body":"added 1 commit","author":{"username":"ana"},"created_at":"2026-12-07T12:00:00Z","system":true},
         {"id":302,"body":"Can we cache this?","author":{"username":"bo"},"created_at":"2026-12-07T11:00:00Z","system":false,
          "type":"DiffNote","position":{"new_path":"app/Cache.kt","old_path":"app/Cache.kt","new_line":20,"old_line":null}},
         {"id":303,"body":"Sure","author":{"username":"ana"},"created_at":"2026-12-07T11:30:00Z","system":false},
         {"id":300,"body":"Old","author":{"username":"ana"},"created_at":"2026-12-06T11:30:00Z","system":false}]
        """#)

        let comments = try await gitlab.pullRequestComments(in: gitlabRepository, since: since, pullRequests: [])

        let list = try XCTUnwrap(transport.requests(to: "/api/v4/projects/42/merge_requests").first)
        XCTAssertEqual(list.queryValue("updated_after"), "2026-12-07T10:00:00Z")
        XCTAssertEqual(list.queryValue("state"), "all")
        XCTAssertTrue(transport.requests(to: "/api/v4/projects/42/merge_requests/6/notes").isEmpty, "no notes, not asked")
        XCTAssertEqual(comments.map(\.id), ["note.303", "note.302"], "system and old notes left out")
        XCTAssertEqual(comments[1].location, "app/Cache.kt:20")
        XCTAssertEqual(comments[1].pullRequestNumber, 7)
        XCTAssertEqual(comments[1].webURL?.absoluteString, "https://gitlab.com/group/app/-/merge_requests/7#note_302")
    }

    func testGitLabCommentsAreCappedAndSkipAMergeRequestThatFails() async throws {
        let requests = (1...14).map { #"{"iid":\#($0),"title":"MR \#($0)","user_notes_count":1}"# }.joined(separator: ",")
        transport.on("/api/v4/projects/42/merge_requests", body: "[\(requests)]")
        transport.on("/api/v4/projects/42/merge_requests/1/notes", status: 404, body: "{}")
        for iid in 2...14 {
            transport.on("/api/v4/projects/42/merge_requests/\(iid)/notes", body: #"""
            [{"id":\#(iid),"body":"Hi","author":{"username":"ana"},"created_at":"2026-12-07T11:00:00Z","system":false}]
            """#)
        }

        let comments = try await gitlab.pullRequestComments(in: gitlabRepository, since: since, pullRequests: [])

        let asked = transport.requests.filter { $0.url?.path.hasSuffix("/notes") == true }.count
        XCTAssertEqual(asked, GitLabCodeHostProvider.mergeRequestNotesLimit)
        XCTAssertEqual(comments.count, GitLabCodeHostProvider.mergeRequestNotesLimit - 1, "the failing one skipped")
    }

    func testGitLabCommentsStopAtARateLimit() async throws {
        transport.on("/api/v4/projects/42/merge_requests", body: #"[{"iid":1,"title":"A","user_notes_count":1}]"#)
        transport.on("/api/v4/projects/42/merge_requests/1/notes", status: 429, headers: ["Retry-After": "30"], body: "{}")

        do {
            _ = try await gitlab.pullRequestComments(in: gitlabRepository, since: since, pullRequests: [])
            XCTFail("A rate limit ends the listing")
        } catch let error as CodeHostError {
            XCTAssertEqual(error, .rateLimited(retryAfter: 30))
        }
    }

    func testGitLabEventsAskTheDayBeforeAndFilterByTime() async throws {
        transport.on("/api/v4/projects/42/events", body: #"""
        [{"id":9,"action_name":"pushed to","target_type":null,"author":{"username":"ana"},"created_at":"2026-12-07T15:00:00Z",
          "push_data":{"commit_count":3,"action":"pushed","ref_type":"branch","ref":"main","commit_title":"Fix crash"}},
         {"id":8,"action_name":"accepted","target_type":"MergeRequest","target_iid":42,"target_title":"Add widget",
          "author_username":"bo","created_at":"2026-12-07T14:00:00Z"},
         {"id":7,"action_name":"pushed new","author":{"username":"ana"},"created_at":"2026-12-07T13:00:00Z",
          "push_data":{"commit_count":0,"action":"created","ref_type":"tag","ref":"v3.0.0"}},
         {"id":6,"action_name":"deleted","author":{"username":"ana"},"created_at":"2026-12-07T12:30:00Z",
          "push_data":{"commit_count":0,"action":"removed","ref_type":"branch","ref":"old"}},
         {"id":5,"action_name":"opened","target_type":"MergeRequest","target_iid":43,"target_title":"New screen",
          "author":{"username":"cy"},"created_at":"2026-12-07T12:00:00Z"},
         {"id":4,"action_name":"commented on","target_type":"DiffNote","target_title":"New screen","author":{"username":"bo"},
          "created_at":"2026-12-07T11:00:00Z","note":{"body":"Nice","noteable_type":"MergeRequest","noteable_iid":43,"system":false}},
         {"id":3,"action_name":"opened","target_type":"Issue","target_iid":5,"target_title":"Bug","author":{"username":"cy"},
          "created_at":"2026-12-07T10:30:00Z"},
         {"id":2,"action_name":"pushed to","author":{"username":"ana"},"created_at":"2026-12-07T09:00:00Z",
          "push_data":{"commit_count":1,"action":"pushed","ref_type":"branch","ref":"main"}}]
        """#)

        let events = try await gitlab.activity(in: gitlabRepository, since: since)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("after"), "2026-12-06", "a date only, the day before (exclusive)")
        XCTAssertEqual(events.map(\.id), ["9", "8", "7", "5", "4"],
                       "a removed branch, an issue and the event before 10:00 on the same day left out")
        XCTAssertEqual(events[0].kind, .push)
        XCTAssertEqual(events[0].commitCount, 3)
        XCTAssertEqual(events[0].title, "Fix crash")
        XCTAssertEqual(events[0].webURL?.absoluteString, "https://gitlab.com/group/app/-/commits/main")
        XCTAssertEqual(events[1].kind, .merge)
        XCTAssertEqual(events[1].number, 42)
        XCTAssertEqual(events[1].actor, "bo")
        XCTAssertEqual(events[1].webURL?.absoluteString, "https://gitlab.com/group/app/-/merge_requests/42")
        XCTAssertEqual(events[2].kind, .tag)
        XCTAssertEqual(events[2].ref, "v3.0.0")
        XCTAssertEqual(events[3].kind, .pullRequestOpened)
        XCTAssertEqual(events[4].kind, .comment)
        XCTAssertEqual(events[4].number, 43)
    }

    func testGitLabDayBeforeIsInUTC() {
        XCTAssertEqual(GitLabCodeHostProvider.dayBefore(date("2026-12-07T00:30:00Z")), "2026-12-06")
        XCTAssertEqual(GitLabCodeHostProvider.dayBefore(date("2026-01-01T23:59:00Z")), "2025-12-31")
    }

    // MARK: - Azure DevOps

    private var azure: AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }

    private var azureRepository: CodeRepository {
        CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead", name: "Trailhead",
                       defaultBranch: "main", webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead"),
                       visibility: .private, lastActivityAt: nil, summary: nil)
    }

    private func azurePull(_ number: Int, hoursAgo: Double) -> CodePullRequest {
        CodePullRequest(number: number, title: "PR \(number)", author: "Ana", createdAt: since.addingTimeInterval(-hoursAgo * 3600),
                        webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead/pullrequest/\(number)"),
                        isDraft: false, sourceBranch: "feature", targetBranch: "main")
    }

    func testAzureCommentsReadTheThreadsOfActivePullRequestsWithoutSystemOnes() async throws {
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/pullRequests/147/threads", body: #"""
        {"count":4,"value":[
          {"id":1,"publishedDate":"2026-12-07T11:00:00Z","status":"active","threadContext":null,"isDeleted":false,
           "comments":[{"id":1,"parentCommentId":0,"author":{"displayName":"Ana","uniqueName":"ana@x.com"},"content":"Looks good!",
                        "publishedDate":"2026-12-07T11:00:00Z","commentType":"text"},
                       {"id":2,"parentCommentId":1,"author":{"displayName":"Bo"},"content":"Thanks","publishedDate":"2026-12-07T11:20:00Z",
                        "commentType":"text","isDeleted":true}]},
          {"id":2,"publishedDate":"2026-12-07T12:00:00Z","isDeleted":false,
           "threadContext":{"filePath":"/src/App.swift","rightFileStart":{"line":42,"offset":1}},
           "comments":[{"id":1,"author":{"displayName":"Cy"},"content":"Typo here","publishedDate":"2026-12-07T12:00:00Z","commentType":"text"}]},
          {"id":3,"publishedDate":"2026-12-07T12:30:00Z","isDeleted":false,
           "properties":{"CodeReviewThreadType":{"$type":"System.String","$value":"VoteUpdate"}},
           "comments":[{"id":1,"author":{"displayName":"Ana"},"content":"Ana voted 10","publishedDate":"2026-12-07T12:30:00Z","commentType":"system"}]},
          {"id":4,"publishedDate":"2026-12-06T12:00:00Z","isDeleted":false,
           "comments":[{"id":1,"author":{"displayName":"Ana"},"content":"Old","publishedDate":"2026-12-06T12:00:00Z","commentType":"text"}]}]}
        """#)

        let comments = try await azure.pullRequestComments(in: azureRepository, since: since, pullRequests: [azurePull(147, hoursAgo: 2)])

        XCTAssertEqual(comments.map(\.id), ["thread.147.2.1", "thread.147.1.1"],
                       "deleted, system and old comments left out")
        XCTAssertEqual(comments[0].location, "src/App.swift:42")
        XCTAssertEqual(comments[0].author, "Cy")
        XCTAssertEqual(comments[0].webURL?.absoluteString,
                       "https://dev.azure.com/northwind/Mobile/_git/Trailhead/pullrequest/147?discussionId=2")
        XCTAssertEqual(comments[1].body, "Looks good!")
        XCTAssertNil(comments[1].filePath)
    }

    func testAzureCommentsReadTheNewestActivePullRequestsUpToTheCap() async throws {
        let pulls = (1...14).map { azurePull($0, hoursAgo: Double(20 - $0)) }
        for pull in pulls {
            transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/pullRequests/\(pull.number)/threads", body: #"{"count":0,"value":[]}"#)
        }

        _ = try await azure.pullRequestComments(in: azureRepository, since: since, pullRequests: pulls)

        let asked = transport.requests.compactMap { $0.url?.path }.filter { $0.hasSuffix("/threads") }
        XCTAssertEqual(asked.count, AzureDevOpsCodeHostProvider.threadPullRequestLimit)
        XCTAssertTrue(asked.contains("/northwind/Mobile/_apis/git/repositories/repo-1/pullRequests/14/threads"), "the newest")
        XCTAssertFalse(asked.contains("/northwind/Mobile/_apis/git/repositories/repo-1/pullRequests/1/threads"), "the oldest left out")
    }

    func testAzureActivityReadsPushesAndCompletedPullRequests() async throws {
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/pushes", body: #"""
        {"count":3,"value":[
          {"pushId":21,"date":"2026-12-07T10:58:34Z","pushedBy":{"displayName":"Ana","uniqueName":"ana@x.com"},
           "refUpdates":[{"name":"refs/heads/develop","oldObjectId":"be67","newObjectId":"67ca"},
                         {"name":"refs/heads/gone","oldObjectId":"be67","newObjectId":"0000000000000000000000000000000000000000"}],
           "url":"https://dev.azure.com/northwind/_apis/git/repositories/repo-1/pushes/21"},
          {"pushId":22,"date":"2026-12-07T12:00:00Z","pushedBy":{"displayName":"Bo"},
           "refUpdates":[{"name":"refs/tags/v3.1.0","oldObjectId":"0000000000000000000000000000000000000000","newObjectId":"abcd"}]},
          {"pushId":23,"date":"2026-12-07T12:10:00Z","pushedBy":{"displayName":"Bo"}}]}
        """#)
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/pullrequests", body: #"""
        {"count":2,"value":[
          {"pullRequestId":38,"title":"Crash fix","status":"completed","createdBy":{"displayName":"Ana"},"closedBy":{"displayName":"Cy"},
           "closedDate":"2026-12-07T13:00:00Z","sourceRefName":"refs/heads/fix","targetRefName":"refs/heads/main"},
          {"pullRequestId":37,"title":"No date","status":"completed"}]}
        """#)

        let events = try await azure.activity(in: azureRepository, since: since)

        let pushes = try XCTUnwrap(transport.requests(to: "/northwind/Mobile/_apis/git/repositories/repo-1/pushes").first)
        XCTAssertEqual(pushes.queryValue("searchCriteria.fromDate"), "2026-12-07T10:00:00Z")
        XCTAssertEqual(pushes.queryValue("searchCriteria.includeRefUpdates"), "true")
        let pulls = try XCTUnwrap(transport.requests(to: "/northwind/Mobile/_apis/git/repositories/repo-1/pullrequests").first)
        XCTAssertEqual(pulls.queryValue("searchCriteria.status"), "completed")
        XCTAssertEqual(pulls.queryValue("searchCriteria.queryTimeRangeType"), "closed")
        XCTAssertEqual(pulls.queryValue("searchCriteria.minTime"), "2026-12-07T10:00:00Z")
        XCTAssertEqual(events.map(\.id), ["pr.38.completed", "push.22.refs/tags/v3.1.0", "push.21.refs/heads/develop"],
                       "a deleted branch and a push without ref updates left out")
        XCTAssertEqual(events[0].kind, .merge)
        XCTAssertEqual(events[0].actor, "Cy")
        XCTAssertEqual(events[0].ref, "main")
        XCTAssertEqual(events[0].number, 38)
        XCTAssertEqual(events[0].webURL?.absoluteString, "https://dev.azure.com/northwind/Mobile/_git/Trailhead/pullrequest/38")
        XCTAssertEqual(events[1].kind, .tag)
        XCTAssertEqual(events[1].ref, "v3.1.0")
        XCTAssertEqual(events[2].kind, .push)
        XCTAssertEqual(events[2].ref, "develop")
        XCTAssertEqual(events[2].actor, "Ana")
        XCTAssertEqual(events[2].webURL?.absoluteString, "https://dev.azure.com/northwind/Mobile/_git/Trailhead?version=GBdevelop")
    }

    func testAzureActivityFailsOnARefusedToken() async throws {
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/pushes", status: 401, body: "{}")

        do {
            _ = try await azure.activity(in: azureRepository, since: since)
            XCTFail("A refused token fails")
        } catch let error as CodeHostError {
            XCTAssertEqual(error, .invalidToken)
        }
    }
}
