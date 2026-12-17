import XCTest
@testable import StackConnect

/// Issue / work item writes of the three live adapters (plan
/// `code-repositories-and-feed.md`, phase 5): method, path, content type and
/// body of each write (GitHub `state_reason`, GitLab `state_event` and
/// `assignee_ids`, Azure DevOps JSON Patch and the process's closed state),
/// the labels a new issue can take and the error mapping (403 / 401 →
/// `.missingScope`), over a stubbed transport. Plus the task list editing
/// and the HTML a work item gets.
final class CodeIssueWritingAdapterTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    private func object(of request: URLRequest?) throws -> [String: Any] {
        let data = try XCTUnwrap(request?.httpBody, "no body")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func patch(of request: URLRequest?) throws -> [[String: String]] {
        let data = try XCTUnwrap(request?.httpBody, "no body")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: String]])
    }

    func testTheLiveFactoryServesAnIssueWriterForEveryHost() {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let credentials = CodeHostCredentials(host: host, token: "t", instanceURL: URL(string: "https://gitlab.example.com"), organization: "org")
            XCTAssertNotNil(LiveCodeHostProviderFactory().makeCapability((any CodeIssueWriting).self, credentials: credentials), "\(host)")
        }
    }

    // MARK: - GitHub

    private var github: GitHubCodeHostProvider { GitHubCodeHostProvider(token: "ghp_secret", transport: transport) }
    private let githubRepository = CodeHostFixtures.repository(.github, path: "octocat/hello", id: "1")
    private let githubIssue = """
    {"number":118,"title":"Kyoto sync crashes","state":"open","user":{"login":"octocat"},"labels":[{"name":"bug","color":"d73a4a"}],
     "assignees":[{"login":"octocat"}],"comments":0,"body":"- [ ] One","html_url":"https://github.com/octocat/hello/issues/118"}
    """

    func testGitHubCreatePostsTitleBodyLabelsAndAssignees() async throws {
        transport.on("/repos/octocat/hello/issues", method: "POST", status: 201, body: githubIssue)

        let issue = try await github.createIssue(CodeIssueDraft(title: "Kyoto sync crashes", body: "- [ ] One", labels: ["bug"],
                                                                assignees: ["octocat"]), in: githubRepository)

        XCTAssertEqual(issue.number, 118)
        XCTAssertEqual(issue.labels, [CodeLabel(name: "bug", colorHex: "d73a4a")])
        let request = transport.requests(to: "/repos/octocat/hello/issues").first
        XCTAssertEqual(request?.httpMethod, "POST")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let sent = try object(of: request)
        XCTAssertEqual(sent["title"] as? String, "Kyoto sync crashes")
        XCTAssertEqual(sent["body"] as? String, "- [ ] One")
        XCTAssertEqual(sent["labels"] as? [String], ["bug"])
        XCTAssertEqual(sent["assignees"] as? [String], ["octocat"])
        XCTAssertNil(sent["state"], "Only what is set is sent")
    }

    func testGitHubCreateWithoutBodyOrLabelsSendsOnlyTheTitle() async throws {
        transport.on("/repos/octocat/hello/issues", method: "POST", status: 201, body: githubIssue)

        _ = try await github.createIssue(CodeIssueDraft(title: "Only a title", body: ""), in: githubRepository)

        let sent = try object(of: transport.requests(to: "/repos/octocat/hello/issues").first)
        XCTAssertEqual(Set(sent.keys), ["title"])
    }

    func testGitHubEditBodyIsAPatchOfTheBodyOnly() async throws {
        transport.on("/repos/octocat/hello/issues/117", method: "PATCH", body: githubIssue)

        _ = try await github.editIssue(number: 117, CodeIssueEdit(body: "- [x] One"), in: githubRepository)

        let request = transport.requests(to: "/repos/octocat/hello/issues/117").first
        XCTAssertEqual(request?.httpMethod, "PATCH")
        XCTAssertEqual(try object(of: request) as NSDictionary, ["body": "- [x] One"] as NSDictionary)
    }

    func testGitHubCloseSendsTheStateReason() async throws {
        let path = "/repos/octocat/hello/issues/117"
        transport.on(path, method: "PATCH", body: githubIssue)

        _ = try await github.editIssue(number: 117, CodeIssueEdit(state: .closed, closeReason: .completed), in: githubRepository)
        _ = try await github.editIssue(number: 117, CodeIssueEdit(state: .closed, closeReason: .notPlanned), in: githubRepository)
        _ = try await github.editIssue(number: 117, CodeIssueEdit(state: .open), in: githubRepository)

        let bodies = try transport.requests(to: path).map { try object(of: $0) }
        XCTAssertEqual(bodies.map { $0["state"] as? String }, ["closed", "closed", "open"])
        XCTAssertEqual(bodies.map { $0["state_reason"] as? String }, ["completed", "not_planned", "reopened"])
    }

    func testGitHubCommentPostsTheBody() async throws {
        let path = "/repos/octocat/hello/issues/117/comments"
        transport.on(path, method: "POST", status: 201, body: """
        {"id":9,"body":"Looks good","user":{"login":"octocat"},"created_at":"2026-12-15T10:00:00Z","html_url":"https://github.com/c/9"}
        """)

        let comment = try await github.addIssueComment("Looks good", number: 117, in: githubRepository)

        XCTAssertEqual(comment.id, "9")
        XCTAssertEqual(comment.author, "octocat")
        XCTAssertEqual(try object(of: transport.requests(to: path).first)["body"] as? String, "Looks good")
    }

    func testGitHubLabelsAreReadWithTheirColors() async throws {
        transport.on("/repos/octocat/hello/labels", body: #"[{"name":"bug","color":"d73a4a"},{"name":"docs","color":"0075ca"}]"#)

        let labels = try await github.issueLabels(in: githubRepository)

        XCTAssertEqual(labels.map(\.name), ["bug", "docs"])
        XCTAssertEqual(labels.first?.colorHex, "d73a4a")
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/labels").first?.queryValue("per_page"), "100")
    }

    func testGitHubAReadOnlyTokenIsAMissingScope() async {
        transport.on("/repos/octocat/hello/issues", method: "POST", status: 403, body: #"{"message":"Resource not accessible by personal access token"}"#)

        do {
            _ = try await github.createIssue(CodeIssueDraft(title: "T", body: ""), in: githubRepository)
            XCTFail("Expected a missing scope")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    // MARK: - GitLab

    private var gitlab: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.example.com")!, transport: transport)
    }
    private let gitlabRepository = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/app", id: "42")
    private let gitlabIssue = """
    {"iid":12,"title":"Crash","state":"opened","author":{"username":"northwind"},"labels":["bug"],"description":"- [ ] A",
     "task_completion_status":{"count":1,"completed_count":0},"web_url":"https://gitlab.example.com/x/-/issues/12"}
    """

    func testGitLabCreateSendsCommaLabelsAndAssigneeIds() async throws {
        transport.on("/api/v4/users", body: #"[{"id":77,"username":"lukas","name":"Lukas"}]"#)
        transport.on("/api/v4/projects/42/issues", method: "POST", status: 201, body: gitlabIssue)

        let issue = try await gitlab.createIssue(CodeIssueDraft(title: "Crash", body: "- [ ] A", labels: ["bug", "ios"],
                                                                assignees: ["lukas"]), in: gitlabRepository)

        XCTAssertEqual(issue.number, 12)
        XCTAssertEqual(transport.requests(to: "/api/v4/users").first?.queryValue("username"), "lukas")
        let sent = try object(of: transport.requests(to: "/api/v4/projects/42/issues").first)
        XCTAssertEqual(sent["title"] as? String, "Crash")
        XCTAssertEqual(sent["description"] as? String, "- [ ] A")
        XCTAssertEqual(sent["labels"] as? String, "bug,ios")
        XCTAssertEqual(sent["assignee_ids"] as? [Int], [77])
    }

    func testGitLabCloseAndReopenAreStateEventsOnAPut() async throws {
        let path = "/api/v4/projects/42/issues/12"
        transport.on(path, method: "PUT", body: gitlabIssue)

        _ = try await gitlab.editIssue(number: 12, CodeIssueEdit(state: .closed, closeReason: .completed), in: gitlabRepository)
        _ = try await gitlab.editIssue(number: 12, CodeIssueEdit(state: .open), in: gitlabRepository)
        _ = try await gitlab.editIssue(number: 12, CodeIssueEdit(body: "- [x] A"), in: gitlabRepository)

        let requests = transport.requests(to: path)
        XCTAssertEqual(requests.map(\.httpMethod), ["PUT", "PUT", "PUT"])
        let bodies = try requests.map { try object(of: $0) }
        XCTAssertEqual(bodies[0] as NSDictionary, ["state_event": "close"] as NSDictionary, "GitLab has no close reason")
        XCTAssertEqual(bodies[1] as NSDictionary, ["state_event": "reopen"] as NSDictionary)
        XCTAssertEqual(bodies[2] as NSDictionary, ["description": "- [x] A"] as NSDictionary)
    }

    func testGitLabCommentIsANote() async throws {
        let path = "/api/v4/projects/42/issues/12/notes"
        transport.on(path, method: "POST", status: 201, body: #"{"id":5,"body":"On it","author":{"username":"northwind"},"system":false}"#)

        let comment = try await gitlab.addIssueComment("On it", number: 12, in: gitlabRepository)

        XCTAssertEqual(comment.id, "5")
        XCTAssertEqual(try object(of: transport.requests(to: path).first)["body"] as? String, "On it")
    }

    func testGitLabReadApiTokenIsAMissingScope() async {
        transport.on("/api/v4/projects/42/issues/12/notes", method: "POST", status: 403, body: #"{"message":"403 Forbidden"}"#)

        do {
            _ = try await gitlab.addIssueComment("x", number: 12, in: gitlabRepository)
            XCTFail("Expected a missing scope")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    // MARK: - Azure DevOps

    private var azure: AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }
    private let azureRepository = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead",
                                                 name: "Trailhead", defaultBranch: "main",
                                                 webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead"),
                                                 visibility: .private, lastActivityAt: nil, summary: nil)
    private let workItem = """
    {"id":4822,"fields":{"System.Title":"Banner","System.State":"New","System.WorkItemType":"User Story",
     "System.CreatedBy":{"displayName":"Jordan Avery"}}}
    """

    func testAzureCreateIsAJSONPatchToTheTypesPath() async throws {
        transport.on("/northwind/Mobile/_apis/wit/workitems/$User Story", method: "POST", body: workItem)

        let issue = try await azure.createIssue(CodeIssueDraft(title: "Banner", body: "Line <1>\nLine 2", labels: ["ios", "map"],
                                                               assignees: ["Jordan Avery"], workItemType: "User Story"), in: azureRepository)

        XCTAssertEqual(issue.number, 4822)
        XCTAssertEqual(issue.workItem?.type, "User Story")
        let request = try XCTUnwrap(transport.requests.first { $0.httpMethod == "POST" })
        XCTAssertEqual(request.url?.absoluteString.contains("/_apis/wit/workitems/$User%20Story"), true, request.url?.absoluteString ?? "")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json-patch+json")
        XCTAssertEqual(request.queryValue("api-version"), "7.1")
        XCTAssertEqual(try patch(of: request), [
            ["op": "add", "path": "/fields/System.Title", "value": "Banner"],
            ["op": "add", "path": "/fields/System.Description", "value": "Line &lt;1&gt;<br>Line 2"],
            ["op": "add", "path": "/fields/System.Tags", "value": "ios; map"],
            ["op": "add", "path": "/fields/System.AssignedTo", "value": "Jordan Avery"]
        ])
    }

    func testAzureCreateWithoutATypeIsABug() async throws {
        transport.on("/northwind/Mobile/_apis/wit/workitems/$Bug", method: "POST", body: workItem)

        _ = try await azure.createIssue(CodeIssueDraft(title: "Crash", body: ""), in: azureRepository)

        let request = transport.requests.first { $0.httpMethod == "POST" }
        XCTAssertEqual(try patch(of: request).map { $0["path"] }, ["/fields/System.Title"])
    }

    func testAzureCloseMovesToTheTypesCompletedState() async throws {
        let itemPath = "/northwind/Mobile/_apis/wit/workitems/4790"
        transport.on(itemPath, method: "GET", body: #"{"id":4790,"fields":{"System.WorkItemType":"Product Backlog Item"}}"#)
        transport.on("/northwind/Mobile/_apis/wit/workitemtypes/Product Backlog Item/states", body: """
        {"value":[{"name":"New","category":"Proposed"},{"name":"Approved","category":"Proposed"},
                  {"name":"Committed","category":"InProgress"},{"name":"Done","category":"Completed"},{"name":"Removed","category":"Removed"}]}
        """)
        transport.on(itemPath, method: "PATCH", body: """
        {"id":4790,"fields":{"System.Title":"Banner","System.State":"Done","System.WorkItemType":"Product Backlog Item"}}
        """)

        let closed = try await azure.editIssue(number: 4790, CodeIssueEdit(state: .closed, closeReason: .completed), in: azureRepository)
        XCTAssertEqual(closed.state, .closed, "Done is closed")
        XCTAssertEqual(closed.workItem?.processState, "Done")

        let request = transport.requests.first { $0.httpMethod == "PATCH" }
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Content-Type"), "application/json-patch+json")
        XCTAssertEqual(try patch(of: request), [["op": "add", "path": "/fields/System.State", "value": "Done"]])
    }

    func testAzureReopenMovesToTheFirstProposedState() {
        let states = [AzureWorkItemState(name: "New", category: "Proposed"), AzureWorkItemState(name: "Active", category: "InProgress"),
                      AzureWorkItemState(name: "Closed", category: "Completed")]
        XCTAssertEqual(AzureDevOpsCodeHostProvider.state(.open, among: states), "New")
        XCTAssertEqual(AzureDevOpsCodeHostProvider.state(.closed, among: states), "Closed")
        XCTAssertNil(AzureDevOpsCodeHostProvider.state(.closed, among: []))
    }

    func testAzureCloseFallsBackToClosedWhenTheStatesCantBeRead() async throws {
        let itemPath = "/northwind/Mobile/_apis/wit/workitems/4790"
        transport.on(itemPath, method: "GET", body: #"{"id":4790,"fields":{"System.WorkItemType":"Bug"}}"#)
        transport.on("/northwind/Mobile/_apis/wit/workitemtypes/Bug/states", status: 500, body: "{}")
        transport.on(itemPath, method: "PATCH", body: #"{"id":4790,"fields":{"System.State":"Closed","System.WorkItemType":"Bug"}}"#)

        _ = try await azure.editIssue(number: 4790, CodeIssueEdit(state: .closed), in: azureRepository)

        XCTAssertEqual(try patch(of: transport.requests.first { $0.httpMethod == "PATCH" }).first?["value"], "Closed")
    }

    func testAzureCommentPostsHTMLToThePreviewAPI() async throws {
        let path = "/northwind/Mobile/_apis/wit/workItems/4790/comments"
        transport.on(path, method: "POST", body: #"{"id":31,"text":"On it<br>today","createdBy":{"displayName":"Jordan Avery"}}"#)

        let comment = try await azure.addIssueComment("On it\ntoday", number: 4790, in: azureRepository)

        XCTAssertEqual(comment.body, "On it\ntoday")
        XCTAssertEqual(comment.author, "Jordan Avery")
        let request = transport.requests(to: path).first
        XCTAssertEqual(request?.queryValue("api-version"), "7.1-preview.4")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(try object(of: request)["text"] as? String, "On it<br>today")
    }

    func testAzureWriteWithoutTheWorkItemsScopeIsAMissingScope() async {
        transport.on("/northwind/Mobile/_apis/wit/workitems/$Bug", method: "POST", status: 401, body: "")

        do {
            _ = try await azure.createIssue(CodeIssueDraft(title: "T", body: ""), in: azureRepository)
            XCTFail("Expected a missing scope")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    func testAzureOffersNoLabels() async throws {
        let labels = try await azure.issueLabels(in: azureRepository)
        XCTAssertTrue(labels.isEmpty)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - Task list

    func testTaskListSegmentsSplitTheBodyAtItsTasks() {
        let body = "## Scope\n\n- [ ] One\n- [x] Two\n\n```\n- [ ] not a task\n```\n  - [ ] Nested"
        let segments = CodeTaskList.segments(of: body)

        XCTAssertEqual(segments, [
            .markdown("## Scope\n"),
            .task(index: 0, text: "One", isDone: false, depth: 0),
            .task(index: 1, text: "Two", isDone: true, depth: 0),
            .markdown("\n```\n- [ ] not a task\n```"),
            .task(index: 2, text: "Nested", isDone: false, depth: 1)
        ])
        XCTAssertEqual(CodeTaskProgress.parse(body), CodeTaskProgress(completed: 1, total: 3), "Same tasks as the count")
    }

    func testTaskListTogglingRewritesOnlyThatLine() {
        let body = "Intro\n- [ ] One\n* [X] Two\n```\n- [ ] fenced\n```\n- [ ] Three"

        XCTAssertEqual(CodeTaskList.toggling(0, in: body), "Intro\n- [x] One\n* [X] Two\n```\n- [ ] fenced\n```\n- [ ] Three")
        XCTAssertEqual(CodeTaskList.toggling(1, in: body), "Intro\n- [ ] One\n* [ ] Two\n```\n- [ ] fenced\n```\n- [ ] Three")
        XCTAssertEqual(CodeTaskList.toggling(2, in: body), "Intro\n- [ ] One\n* [X] Two\n```\n- [ ] fenced\n```\n- [x] Three",
                       "The fenced item isn't a task")
        XCTAssertNil(CodeTaskList.toggling(3, in: body))
    }

    func testPlainTextBecomesEscapedHTML() {
        XCTAssertEqual(CodeHTMLText.html(fromPlainText: "a & b\r\n<c> \"d\""), "a &amp; b<br>&lt;c&gt; &quot;d&quot;")
        XCTAssertEqual(CodeHTMLText.plainText(CodeHTMLText.html(fromPlainText: "x < y\nz")), "x < y\nz")
    }
}
