import XCTest
@testable import StackConnect

/// The CI write calls of the three live adapters (plan `code-navigation.md`,
/// phase 5): method, path, body and API version of each write, the write
/// access probes, the error mapping of a write, GitHub's runnable workflows
/// and the lookup of a dispatched run.
final class CodeHostCIWritingAdapterTests: XCTestCase {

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

    // MARK: - Factory

    func testTheLiveFactoryNowServesACIWriterForEveryHost() {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let credentials = CodeHostCredentials(host: host, token: "t", instanceURL: URL(string: "https://gitlab.example.com"), organization: "org")
            XCTAssertNotNil(LiveCodeHostProviderFactory().makeCIWriter(credentials: credentials), "\(host)")
        }
    }

    // MARK: - HTTP client

    func testWriteErrorMapping() {
        func response(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: URL(string: "https://api.github.com/x")!, statusCode: status, httpVersion: nil, headerFields: headers)!
        }
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertNil(CodeHostHTTPClient.writeError(for: response(201), now: now))
        XCTAssertNil(CodeHostHTTPClient.writeError(for: response(204), now: now))
        XCTAssertEqual(CodeHostHTTPClient.writeError(for: response(403), now: now), .missingScope)
        XCTAssertEqual(CodeHostHTTPClient.writeError(for: response(403, ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1060"]), now: now),
                       .rateLimited(retryAfter: 60), "GitHub's rate limit stays a rate limit")
        XCTAssertEqual(CodeHostHTTPClient.writeError(for: response(404), now: now), .notFound)
        XCTAssertEqual(CodeHostHTTPClient.writeError(for: response(409), now: now), .actionRejected)
        XCTAssertEqual(CodeHostHTTPClient.writeError(for: response(422), now: now), .actionRejected)
        XCTAssertEqual(CodeHostHTTPClient.writeError(for: response(400), now: now), .actionRejected)
        XCTAssertEqual(CodeHostHTTPClient.writeError(for: response(401), now: now), .invalidToken)
        XCTAssertEqual(CodeHostHTTPClient.writeError(for: response(500), now: now), .server(statusCode: 500))
        XCTAssertEqual(CodeHostError.actionRejected.category, "action_rejected")
        XCTAssertFalse(CodeHostError.actionRejected.message(host: .github).isEmpty)
    }

    func testAWriteSendsTheMethodJSONAndTheAuthHeadersButNeverFollowsAsAGet() async throws {
        transport.on("/x", method: "PATCH", status: 204, body: "")
        let client = CodeHostHTTPClient(host: .azureDevOps, transport: transport, headers: ["Authorization": "Basic abc"])

        let (data, response) = try await client.write(.patch, URL(string: "https://dev.azure.com/x")!, body: AzureCancelBody())

        XCTAssertTrue(data.isEmpty)
        XCTAssertEqual(response.statusCode, 204)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic abc")
        XCTAssertEqual(try body(of: request)["status"] as? String, "cancelling")
    }

    // MARK: - GitHub

    private func github() -> GitHubCodeHostProvider {
        var provider = GitHubCodeHostProvider(token: "ghp_secret", transport: transport)
        provider.dispatchLookupDelays = [.zero, .zero]
        return provider
    }

    private let githubRepository = CodeHostFixtures.repository(path: "octocat/hello")

    func testGitHubRestartAndCancelCalls() async throws {
        transport.on("/repos/octocat/hello/actions/runs/811/rerun-failed-jobs", method: "POST", status: 201, body: "")
        transport.on("/repos/octocat/hello/actions/runs/811/rerun", method: "POST", status: 201, body: "")
        transport.on("/repos/octocat/hello/actions/runs/812/cancel", method: "POST", status: 202, body: "{}")
        let sut = github()

        try await sut.restartFailedJobs(of: CodeCIFixtures.run("811"), in: githubRepository)
        let rerun = try await sut.restartAllJobs(of: CodeCIFixtures.run("811"), in: githubRepository)
        try await sut.cancel(CodeCIFixtures.run("812", state: .running, conclusion: nil), in: githubRepository)

        XCTAssertNil(rerun, "GitHub re-runs the same run")
        XCTAssertEqual(transport.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }, [
            "POST /repos/octocat/hello/actions/runs/811/rerun-failed-jobs",
            "POST /repos/octocat/hello/actions/runs/811/rerun",
            "POST /repos/octocat/hello/actions/runs/812/cancel"
        ])
        XCTAssertNil(transport.requests.first?.httpBody)
    }

    func testGitHubWriteErrors() async {
        transport.on("/repos/octocat/hello/actions/runs/1/cancel", status: 409, body: #"{"message":"Cannot cancel a workflow run that is completed."}"#)
        transport.on("/repos/octocat/hello/actions/runs/2/rerun", status: 403, body: #"{"message":"Resource not accessible by personal access token"}"#)
        transport.on("/repos/octocat/hello/actions/runs/3/rerun-failed-jobs", status: 404, body: "{}")
        let sut = github()

        await XCTAssertThrowsCodeHostError(try await sut.cancel(CodeCIFixtures.run("1"), in: githubRepository), .actionRejected)
        await XCTAssertThrowsCodeHostError(try await sut.restartAllJobs(of: CodeCIFixtures.run("2"), in: githubRepository), .missingScope)
        await XCTAssertThrowsCodeHostError(try await sut.restartFailedJobs(of: CodeCIFixtures.run("3"), in: githubRepository), .notFound)
    }

    func testGitHubWriteAccessFromTheClassicScopesAndThePushPermission() {
        typealias Permissions = GitHubRepository.Permissions
        let push = Permissions(admin: false, maintain: false, push: true)
        XCTAssertEqual(GitHubCodeHostProvider.writeAccess(scopesHeader: "repo, read:org", permissions: push, isPublic: false), .canWrite)
        XCTAssertEqual(GitHubCodeHostProvider.writeAccess(scopesHeader: "read:org, workflow", permissions: push, isPublic: false), .readOnly)
        XCTAssertEqual(GitHubCodeHostProvider.writeAccess(scopesHeader: "", permissions: push, isPublic: false), .readOnly)
        XCTAssertEqual(GitHubCodeHostProvider.writeAccess(scopesHeader: "public_repo", permissions: push, isPublic: true), .canWrite)
        XCTAssertEqual(GitHubCodeHostProvider.writeAccess(scopesHeader: "public_repo", permissions: push, isPublic: false), .readOnly)
        XCTAssertEqual(GitHubCodeHostProvider.writeAccess(scopesHeader: nil, permissions: push, isPublic: false), .unknown,
                       "A fine-grained token says nothing up front")
        XCTAssertEqual(GitHubCodeHostProvider.writeAccess(scopesHeader: "repo", permissions: Permissions(admin: false, maintain: false, push: false),
                                                          isPublic: false), .readOnly, "A reader can't re-run whatever the token")
        XCTAssertEqual(GitHubCodeHostProvider.writeAccess(scopesHeader: nil, permissions: nil, isPublic: false), .unknown)
    }

    func testGitHubWriteAccessReadsTheRepositoryAnswer() async {
        transport.on("/repos/octocat/hello", headers: ["X-OAuth-Scopes": "repo, workflow"], body: """
        {"id":1,"name":"hello","full_name":"octocat/hello","permissions":{"admin":false,"maintain":false,"push":true,"pull":true}}
        """)
        let access = await github().writeAccess(to: githubRepository)
        XCTAssertEqual(access, .canWrite)
    }

    func testGitHubWriteAccessIsUnknownWhenTheProbeFails() async {
        transport.on("/repos/octocat/hello", status: 500, body: "{}")
        let access = await github().writeAccess(to: githubRepository)
        XCTAssertEqual(access, .unknown)
    }

    func testGitHubRunnableWorkflowsKeepOnlyActiveOnesWithWorkflowDispatch() async throws {
        let release = Data("""
        name: Release TestFlight
        on:
          workflow_dispatch:
            inputs:
              white_label:
                description: White label to build
                required: true
                type: choice
                options: [amperia, amperia-qa]
        jobs:
          build:
            runs-on: macos-15
        """.utf8).base64EncodedString()
        let ci = Data("on: [push, pull_request]\njobs:\n  test:\n    runs-on: ubuntu-latest\n".utf8).base64EncodedString()
        transport.on("/repos/octocat/hello/actions/workflows", body: """
        {"total_count":3,"workflows":[
          {"id":11,"name":"CI","path":".github/workflows/ci.yml","state":"active"},
          {"id":12,"name":"Release TestFlight","path":".github/workflows/release.yml","state":"active","html_url":"https://github.com/octocat/hello/actions/workflows/release.yml"},
          {"id":13,"name":"Old","path":".github/workflows/old.yml","state":"disabled_manually"}]}
        """)
        transport.on("/repos/octocat/hello/contents/.github/workflows/ci.yml", query: "ref=deploy/qa", body: #"{"content":"\#(ci)","encoding":"base64"}"#)
        transport.on("/repos/octocat/hello/contents/.github/workflows/release.yml", query: "ref=deploy/qa",
                     body: #"{"content":"\#(release)","encoding":"base64"}"#)

        let workflows = try await github().runnableWorkflows(in: githubRepository, ref: "deploy/qa")

        XCTAssertEqual(workflows.map(\.id), ["12"])
        XCTAssertEqual(workflows.first?.name, "Release TestFlight")
        XCTAssertEqual(workflows.first?.inputs.first?.kind, .choice)
        XCTAssertEqual(workflows.first?.inputs.first?.options, ["amperia", "amperia-qa"])
        XCTAssertTrue(transport.requests(to: "/repos/octocat/hello/contents/.github/workflows/old.yml").isEmpty, "Disabled workflows aren't read")
    }

    func testGitHubDispatchSendsRefAndInputsThenReadsTheRunGitHubReturns() async throws {
        transport.on("/repos/octocat/hello/actions/workflows/12/dispatches", method: "POST", status: 200,
                     body: #"{"workflow_run_id":78,"run_url":"https://api.github.com/x","html_url":"https://github.com/x"}"#)
        transport.on("/repos/octocat/hello/actions/runs/78", body: """
        {"id":78,"name":"Release TestFlight","head_branch":"deploy/qa","head_sha":"abc","status":"queued","conclusion":null,
         "run_number":78,"workflow_id":12,"event":"workflow_dispatch"}
        """)

        let run = try await github().dispatch(CodeCIFixtures.workflow("12"), ref: "deploy/qa",
                                              inputs: ["white_label": "amperia", "notes": ""], in: githubRepository)

        XCTAssertEqual(run?.id, "78")
        XCTAssertEqual(run?.status, .queued)
        let sent = try body(of: transport.requests(to: "/repos/octocat/hello/actions/workflows/12/dispatches").first)
        XCTAssertEqual(sent["ref"] as? String, "deploy/qa")
        XCTAssertEqual(sent["inputs"] as? [String: String], ["white_label": "amperia"], "Empty inputs are left to their default")
    }

    func testGitHubDispatchWithoutARunIdLooksForTheNewRun() async throws {
        transport.on("/repos/octocat/hello/actions/workflows/12/dispatches", method: "POST", status: 204, body: "")
        transport.on("/repos/octocat/hello/actions/runs", query: "event=workflow_dispatch", body: """
        {"total_count":2,"workflow_runs":[
          {"id":90,"name":"Other","head_branch":"deploy/qa","status":"queued","workflow_id":99},
          {"id":91,"name":"Release TestFlight","head_branch":"deploy/qa","status":"queued","workflow_id":12,"run_number":78}]}
        """)

        let run = try await github().dispatch(CodeCIFixtures.workflow("12"), ref: "deploy/qa", inputs: [:], in: githubRepository)

        XCTAssertEqual(run?.id, "91")
        let lookup = try XCTUnwrap(transport.requests.first { $0.url?.path == "/repos/octocat/hello/actions/runs" })
        XCTAssertEqual(lookup.queryValue("event"), "workflow_dispatch")
        XCTAssertEqual(lookup.queryValue("branch"), "deploy/qa")
        XCTAssertNotNil(lookup.queryValue("created"))
        XCTAssertNil(try body(of: transport.requests(to: "/repos/octocat/hello/actions/workflows/12/dispatches").first)["inputs"],
                     "No inputs: none sent")
    }

    func testGitHubDispatchAnswersNilWhenTheRunDoesntShowUp() async throws {
        transport.on("/repos/octocat/hello/actions/workflows/12/dispatches", method: "POST", status: 204, body: "")
        transport.on("/repos/octocat/hello/actions/runs", query: "event=workflow_dispatch", body: #"{"total_count":0,"workflow_runs":[]}"#)

        let run = try await github().dispatch(CodeCIFixtures.workflow("12"), ref: "main", inputs: [:], in: githubRepository)

        XCTAssertNil(run)
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/actions/runs").count, 2, "One look per delay")
    }

    func testGitHubDispatchRejectedInputsAreActionRejected() async {
        transport.on("/repos/octocat/hello/actions/workflows/12/dispatches", status: 422, body: #"{"message":"Unexpected inputs provided"}"#)
        await XCTAssertThrowsCodeHostError(try await github().dispatch(CodeCIFixtures.workflow("12"), ref: "main", inputs: ["x": "1"], in: githubRepository),
                                           .actionRejected)
    }

    // MARK: - GitLab

    private func gitlab() -> GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)
    }

    private let gitlabRepository = CodeHostFixtures.repository(.gitlab, path: "northwind/app", id: "42")

    private let pipelineJSON = """
    {"id":901,"iid":120,"ref":"main","sha":"abc","status":"created","web_url":"https://gitlab.com/northwind/app/-/pipelines/901",
     "created_at":"2026-12-08T10:00:00Z","source":"api"}
    """

    func testGitLabRetryCancelAndANewPipelineForRestartAll() async throws {
        transport.on("/api/v4/projects/42/pipelines/800/retry", method: "POST", status: 201, body: pipelineJSON)
        transport.on("/api/v4/projects/42/pipelines/801/cancel", method: "POST", body: pipelineJSON)
        transport.on("/api/v4/projects/42/pipeline", method: "POST", status: 201, body: pipelineJSON)
        let sut = gitlab()

        try await sut.restartFailedJobs(of: CodeCIFixtures.run("800"), in: gitlabRepository)
        try await sut.cancel(CodeCIFixtures.run("801", state: .running, conclusion: nil), in: gitlabRepository)
        let fresh = try await sut.restartAllJobs(of: CodeCIFixtures.run("800", branch: "main"), in: gitlabRepository)

        XCTAssertEqual(fresh?.id, "901", "A new pipeline on the same ref")
        XCTAssertEqual(fresh?.status, .queued)
        let create = try body(of: transport.requests(to: "/api/v4/projects/42/pipeline").first)
        XCTAssertEqual(create["ref"] as? String, "main")
        XCTAssertEqual((create["variables"] as? [Any])?.count, 0)
        XCTAssertEqual(transport.requests.map(\.httpMethod), ["POST", "POST", "POST"])
    }

    func testGitLabRestartAllOfAMergeRequestPipelineStartsAMergeRequestPipeline() async throws {
        transport.on("/api/v4/projects/42/merge_requests/12/pipelines", method: "POST", status: 201, body: pipelineJSON)
        var run = CodeCIFixtures.run("800", branch: "refs/merge-requests/12/head")
        run.pullRequestNumber = 12

        let fresh = try await gitlab().restartAllJobs(of: run, in: gitlabRepository)

        XCTAssertEqual(fresh?.id, "901")
    }

    func testGitLabDispatchSendsTheVariables() async throws {
        transport.on("/api/v4/projects/42/pipeline", method: "POST", status: 201, body: pipelineJSON)
        let workflows = try await gitlab().runnableWorkflows(in: gitlabRepository, ref: "main")

        let run = try await gitlab().dispatch(try XCTUnwrap(workflows.first), ref: "deploy/qa",
                                              inputs: ["WHITE_LABEL": "amperia", "SKIP_TESTS": "true"], in: gitlabRepository)

        XCTAssertEqual(workflows.count, 1)
        XCTAssertTrue(workflows[0].acceptsVariables)
        XCTAssertEqual(run?.id, "901")
        let sent = try body(of: transport.requests.last)
        XCTAssertEqual(sent["ref"] as? String, "deploy/qa")
        let variables = try XCTUnwrap(sent["variables"] as? [[String: String]])
        XCTAssertEqual(variables, [["key": "SKIP_TESTS", "value": "true"], ["key": "WHITE_LABEL", "value": "amperia"]])
    }

    func testGitLabWriteAccessFromTheTokenScopesAndTheRole() async {
        transport.on("/api/v4/personal_access_tokens/self", body: #"{"id":1,"scopes":["read_api","read_repository"]}"#)
        let readOnly = await gitlab().writeAccess(to: gitlabRepository)
        XCTAssertEqual(readOnly, .readOnly)

        transport = StubCodeHostTransport()
        transport.on("/api/v4/personal_access_tokens/self", body: #"{"id":1,"scopes":["api"]}"#)
        transport.on("/api/v4/projects/42", body: #"{"id":42,"permissions":{"project_access":{"access_level":30},"group_access":null}}"#)
        let canWrite = await gitlab().writeAccess(to: gitlabRepository)
        XCTAssertEqual(canWrite, .canWrite)

        transport = StubCodeHostTransport()
        transport.on("/api/v4/personal_access_tokens/self", body: #"{"id":1,"scopes":["api"]}"#)
        transport.on("/api/v4/projects/42", body: #"{"id":42,"permissions":{"project_access":{"access_level":20},"group_access":{"access_level":10}}}"#)
        let reporter = await gitlab().writeAccess(to: gitlabRepository)
        XCTAssertEqual(reporter, .readOnly, "Reporter can't retry pipelines")

        for status in [401, 403, 404] {
            transport = StubCodeHostTransport()
            transport.on("/api/v4/personal_access_tokens/self", status: status, body: "{}")
            let unknown = await gitlab().writeAccess(to: gitlabRepository)
            XCTAssertEqual(unknown, .unknown, "\(status)")
        }
    }

    func testGitLabReadOnlyTokenWriteIsMissingScope() async {
        transport.on("/api/v4/projects/42/pipelines/800/retry", status: 403, body: #"{"error":"insufficient_scope"}"#)
        await XCTAssertThrowsCodeHostError(try await gitlab().restartFailedJobs(of: CodeCIFixtures.run("800"), in: gitlabRepository), .missingScope)
    }

    // MARK: - Azure DevOps

    private func azure() -> AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }

    private let azureRepository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/app", id: "repo-guid")

    private let buildJSON = """
    {"id":555,"buildNumber":"20261208.3","status":"notStarted","sourceBranch":"refs/heads/main","sourceVersion":"abc",
     "definition":{"id":12,"name":"Release TestFlight"},"_links":{"web":{"href":"https://dev.azure.com/northwind/Mobile/_build/results?buildId=555"}}}
    """

    func testAzureRestartFailedRetriesEachFailedStage() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds/500/timeline", body: """
        {"records":[
          {"id":"s1","type":"Stage","name":"Build","identifier":"Build","order":1,"state":"completed","result":"succeeded"},
          {"id":"s2","type":"Stage","name":"UI tests","identifier":"UITests","order":2,"state":"completed","result":"failed"},
          {"id":"s3","type":"Stage","name":"Deploy","identifier":"Deploy","order":3,"state":"completed","result":"skipped"}]}
        """)
        transport.on("/northwind/Mobile/_apis/build/builds/500/stages/UITests", method: "PATCH", status: 204, body: "")

        try await azure().restartFailedJobs(of: CodeCIFixtures.run("500"), in: azureRepository)

        let patch = try XCTUnwrap(transport.requests(to: "/northwind/Mobile/_apis/build/builds/500/stages/UITests").first)
        XCTAssertEqual(patch.httpMethod, "PATCH")
        XCTAssertEqual(patch.queryValue("api-version"), "7.1")
        let sent = try body(of: patch)
        XCTAssertEqual(sent["state"] as? String, "retry")
        XCTAssertEqual(sent["forceRetryAllJobs"] as? Bool, false)
        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "PATCH" }.count, 1, "Only the failed stage")
    }

    func testAzureRestartFailedWithoutFailedStagesIsRejected() async {
        transport.on("/northwind/Mobile/_apis/build/builds/500/timeline", body: #"{"records":[{"id":"j","type":"Job","name":"Job","state":"completed","result":"failed"}]}"#)
        await XCTAssertThrowsCodeHostError(try await azure().restartFailedJobs(of: CodeCIFixtures.run("500"), in: azureRepository), .actionRejected)
    }

    func testAzureRestartAllQueuesThePipelineOnTheBranchAndReturnsTheNewRun() async throws {
        transport.on("/northwind/Mobile/_apis/pipelines/12/runs", method: "POST", body: #"{"id":555,"state":"inProgress"}"#)
        transport.on("/northwind/Mobile/_apis/build/builds/555", method: "GET", body: buildJSON)

        let fresh = try await azure().restartAllJobs(of: CodeCIFixtures.run("500", branch: "main", workflowId: "12"), in: azureRepository)

        XCTAssertEqual(fresh?.id, "555")
        let post = try XCTUnwrap(transport.requests(to: "/northwind/Mobile/_apis/pipelines/12/runs").first)
        XCTAssertEqual(post.queryValue("api-version"), "7.1")
        let sent = try body(of: post)
        let resources = try XCTUnwrap(sent["resources"] as? [String: Any])
        let repositories = try XCTUnwrap(resources["repositories"] as? [String: Any])
        XCTAssertEqual((repositories["self"] as? [String: Any])?["refName"] as? String, "refs/heads/main")
        XCTAssertNil(sent["variables"])
    }

    func testAzureCancelPatchesTheBuildAndAMissingScopeIsReadOnly() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds/501", method: "PATCH", body: buildJSON)
        try await azure().cancel(CodeCIFixtures.run("501", state: .running, conclusion: nil), in: azureRepository)
        let patch = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(patch.httpMethod, "PATCH")
        XCTAssertEqual(try body(of: patch)["status"] as? String, "cancelling")

        transport = StubCodeHostTransport()
        transport.on("/northwind/Mobile/_apis/build/builds/501", method: "PATCH", status: 401, body: "{}")
        // The token read the organization: a 401 on a write is a missing Build scope.
        await XCTAssertThrowsCodeHostError(try await azure().cancel(CodeCIFixtures.run("501"), in: azureRepository), .missingScope)
    }

    func testAzureRunnableWorkflowsAreTheEnabledYAMLPipelinesOfTheRepository() async throws {
        transport.on("/northwind/Mobile/_apis/build/definitions", query: "repositoryId=repo-guid", body: """
        {"count":3,"value":[
          {"id":12,"name":"Release TestFlight","queueStatus":"enabled","process":{"type":2,"yamlFilename":"pipelines/release.yml"}},
          {"id":13,"name":"Classic","queueStatus":"enabled","process":{"type":1}},
          {"id":14,"name":"Disabled","queueStatus":"disabled","process":{"type":2,"yamlFilename":"old.yml"}}]}
        """)

        let workflows = try await azure().runnableWorkflows(in: azureRepository, ref: "main")

        XCTAssertEqual(workflows.map(\.id), ["12"])
        XCTAssertEqual(workflows.first?.path, "pipelines/release.yml")
        XCTAssertEqual(workflows.first?.acceptsVariables, true)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("repositoryType"), "TfsGit")
        XCTAssertEqual(request.queryValue("api-version"), "7.1")
    }

    func testAzureDispatchSendsBranchAndVariables() async throws {
        transport.on("/northwind/Mobile/_apis/pipelines/12/runs", method: "POST", body: #"{"id":555}"#)
        transport.on("/northwind/Mobile/_apis/build/builds/555", body: buildJSON)

        let run = try await azure().dispatch(CodeCIFixtures.workflow("12", acceptsVariables: true), ref: "deploy/qa",
                                             inputs: ["WHITE_LABEL": "amperia"], in: azureRepository)

        XCTAssertEqual(run?.id, "555")
        let sent = try body(of: transport.requests(to: "/northwind/Mobile/_apis/pipelines/12/runs").first)
        XCTAssertEqual((sent["variables"] as? [String: [String: String]])?["WHITE_LABEL"], ["value": "amperia"])
        let repositories = (sent["resources"] as? [String: Any])?["repositories"] as? [String: Any]
        XCTAssertEqual((repositories?["self"] as? [String: Any])?["refName"] as? String, "refs/heads/deploy/qa")
    }

    func testAzureDispatchOnATagRunsOnTheTagRef() async throws {
        transport.on("/northwind/Mobile/_apis/pipelines/12/runs", method: "POST", body: #"{"id":555}"#)
        transport.on("/northwind/Mobile/_apis/build/builds/555", body: buildJSON)

        let run = try await azure().dispatch(CodeCIFixtures.workflow("12", acceptsVariables: true), ref: .tag("v2.6.0"),
                                             inputs: [:], in: azureRepository)

        XCTAssertEqual(run?.id, "555")
        let sent = try body(of: transport.requests(to: "/northwind/Mobile/_apis/pipelines/12/runs").first)
        let repositories = (sent["resources"] as? [String: Any])?["repositories"] as? [String: Any]
        XCTAssertEqual((repositories?["self"] as? [String: Any])?["refName"] as? String, "refs/tags/v2.6.0")
    }

    func testAzureWriteAccessIsAlwaysUnknown() async {
        let access = await azure().writeAccess(to: azureRepository)
        XCTAssertEqual(access, .unknown)
        XCTAssertTrue(transport.requests.isEmpty)
    }
}
