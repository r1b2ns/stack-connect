import XCTest
@testable import StackConnect

/// Every stage and job of a run, per host (code navigation, phase 4), from
/// fixtures: GitHub's listed jobs merged with its workflow file at the run's
/// commit (cached, best effort), GitLab's jobs not started (`created`,
/// `manual`, `scheduled`, `skipped`) and bridges in stage order, Azure
/// DevOps' pending stages, approvals and skipped stages; and the commit SHA
/// and Running filters of the runs list.
final class CodePipelineJobsAdapterTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    // MARK: - GitHub

    private let githubRepository = CodeHostFixtures.repository(.github, path: "octo/hello")
    private let workflowCache = GitHubWorkflowJobsCache()

    private var github: GitHubCodeHostProvider {
        GitHubCodeHostProvider(token: "ghp_secret", transport: transport, workflowCache: workflowCache)
    }

    private let githubLiveRun = #"""
    {"id":500,"name":"CI","head_branch":"feature/x","head_sha":"sha500","status":"in_progress","conclusion":null,
     "path":".github/workflows/ci.yml","event":"pull_request","pull_requests":[{"number":12}],"run_number":64,
     "html_url":"https://github.com/octo/hello/actions/runs/500"}
    """#

    private let workflowYAML = """
    name: CI
    on: [push, pull_request]
    jobs:
      build:
        runs-on: macos-15
      test:
        needs: build
        strategy:
          matrix:
            device: [iPhone 16, iPad Air]
      deploy:
        name: Deploy
        needs: [test]
        environment: production
      notify:
        name: Notify QA
        needs: deploy
    """

    private func contentsBody(_ yaml: String) -> String {
        let encoded = Data(yaml.utf8).base64EncodedString(options: .lineLength76Characters)
            .replacingOccurrences(of: "\r\n", with: "\\n")
        return #"{"type":"file","encoding":"base64","content":"\#(encoded)"}"#
    }

    private func stubGitHubJobs() {
        transport.on("/repos/octo/hello/actions/runs/500/jobs", body: #"""
        {"total_count":3,"jobs":[
          {"id":1,"name":"build","status":"completed","conclusion":"success","started_at":"2026-12-08T10:00:00Z","completed_at":"2026-12-08T10:03:00Z"},
          {"id":2,"name":"test (iPhone 16)","status":"in_progress","conclusion":null,"started_at":"2026-12-08T10:03:00Z"},
          {"id":3,"name":"Deploy","status":"waiting","conclusion":null}]}
        """#)
    }

    private func githubRun() throws -> CodePipelineRun {
        GitHubCodeHostProvider.map(try CodeHostHTTPClient.decode(GitHubWorkflowRun.self, from: Data(githubLiveRun.utf8)))
    }

    func testGitHubRunCarriesItsWorkflowPathAndPullRequest() throws {
        let run = try githubRun()

        XCTAssertEqual(run.workflowPath, ".github/workflows/ci.yml")
        XCTAssertEqual(run.pullRequestNumber, 12)
        XCTAssertEqual(run.trigger, .pullRequest)
        XCTAssertEqual(run.runNumber, "64")
    }

    func testGitHubLiveRunListsTheWorkflowJobsNotCreatedYet() async throws {
        stubGitHubJobs()
        transport.on("/repos/octo/hello/contents/.github/workflows/ci.yml", body: contentsBody(workflowYAML))
        let run = try githubRun()

        let jobs = try await github.pipelineJobs(of: run, in: githubRepository)

        XCTAssertEqual(jobs.map(\.name), ["build", "test (iPhone 16)", "Deploy", "Notify QA"])
        XCTAssertEqual(jobs[2].hold, .manualApproval, "an environment waiting for a reviewer")
        XCTAssertEqual(jobs[2].displayState(in: run), .manual)
        let notify = jobs[3]
        XCTAssertEqual(notify.isPlaceholder, true)
        XCTAssertEqual(notify.waitsFor, ["Deploy"])
        XCTAssertEqual(notify.displayState(in: run), .waiting)
        let contents = try XCTUnwrap(transport.requests(to: "/repos/octo/hello/contents/.github/workflows/ci.yml").first)
        XCTAssertEqual(contents.queryValue("ref"), "sha500", "the file at the run's commit")
        XCTAssertEqual(transport.requests.first?.url?.path, "/repos/octo/hello/actions/runs/500/jobs", "the jobs first")

        _ = try await github.pipelineJobs(of: run, in: githubRepository)
        XCTAssertEqual(transport.requests(to: "/repos/octo/hello/contents/.github/workflows/ci.yml").count, 1, "the parsed file is cached")
    }

    func testGitHubFinishedRunDoesNotReadTheWorkflow() async throws {
        stubGitHubJobs()
        var run = try githubRun()
        run.state = .completed
        run.conclusion = .failed

        let jobs = try await github.pipelineJobs(of: run, in: githubRepository)

        XCTAssertEqual(jobs.count, 3)
        XCTAssertTrue(transport.requests(to: "/repos/octo/hello/contents/.github/workflows/ci.yml").isEmpty)
    }

    func testGitHubUnreadableWorkflowFallsBackToTheListedJobs() async throws {
        stubGitHubJobs()
        transport.on("/repos/octo/hello/contents/.github/workflows/ci.yml", status: 404, body: #"{"message":"Not Found"}"#)
        let run = try githubRun()

        let jobs = try await github.pipelineJobs(of: run, in: githubRepository)
        _ = try await github.pipelineJobs(of: run, in: githubRepository)

        XCTAssertEqual(jobs.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(transport.requests(to: "/repos/octo/hello/contents/.github/workflows/ci.yml").count, 1, "a missing file isn't read again")
    }

    func testGitHubUnparseableWorkflowFallsBackToTheListedJobs() async throws {
        stubGitHubJobs()
        transport.on("/repos/octo/hello/contents/.github/workflows/ci.yml", body: contentsBody("jobs: { build: {} }"))

        let jobs = try await github.pipelineJobs(of: try githubRun(), in: githubRepository)

        XCTAssertEqual(jobs.map(\.id), ["1", "2", "3"])
    }

    func testGitHubRunsOfACommitAndRunningIncludesQueued() async throws {
        transport.on("/repos/octo/hello/actions/runs", query: "status=queued", body: #"""
        {"total_count":1,"workflow_runs":[{"id":8,"status":"queued","conclusion":null,"created_at":"2026-12-08T10:05:00Z"}]}
        """#)
        transport.on("/repos/octo/hello/actions/runs", query: "status=in_progress", body: #"""
        {"total_count":1,"workflow_runs":[{"id":7,"status":"in_progress","conclusion":null,"run_started_at":"2026-12-08T10:00:00Z"}]}
        """#)
        transport.on("/repos/octo/hello/actions/runs", body: #"{"total_count":0,"workflow_runs":[]}"#)

        let live = try await github.pipelineRuns(in: githubRepository, filter: CodeRunFilter(status: .inProgress, commitSHA: "abc123"), cursor: nil)

        XCTAssertEqual(live.items.map(\.id), ["8", "7"], "both statuses, newest first")
        XCTAssertNil(live.nextCursor)
        let requests = transport.requests(to: "/repos/octo/hello/actions/runs")
        XCTAssertEqual(Set(requests.compactMap { $0.queryValue("status") }), ["in_progress", "queued"])
        XCTAssertTrue(requests.allSatisfy { $0.queryValue("head_sha") == "abc123" })

        _ = try await github.pipelineRuns(in: githubRepository, filter: CodeRunFilter(commitSHA: "abc123"), cursor: nil)
        XCTAssertEqual(transport.requests(to: "/repos/octo/hello/actions/runs").last?.queryValue("head_sha"), "abc123")
    }

    // MARK: - GitLab

    private let gitlabRepository = CodeHostFixtures.repository(.gitlab, path: "group/app", id: "42")

    private var gitlab: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)
    }

    func testGitLabListsJobsNotStartedAndBridgesInStageOrder() async throws {
        transport.on("/api/v4/projects/42/pipelines/49/jobs", body: #"""
        [{"id":15,"name":"deploy_qa","stage":"deploy","status":"manual"},
         {"id":13,"name":"ui","stage":"test","status":"pending"},
         {"id":11,"name":"build","stage":"build","status":"failed"},
         {"id":20,"name":"build","stage":"build","status":"success"},
         {"id":12,"name":"unit","stage":"test","status":"running"},
         {"id":14,"name":"package","stage":"deploy","status":"created"},
         {"id":17,"name":"nightly","stage":"deploy","status":"scheduled"},
         {"id":18,"name":"cleanup","stage":"cleanup","status":"skipped"}]
        """#)
        transport.on("/api/v4/projects/42/pipelines/49/bridges", body: #"""
        [{"id":16,"name":"mobile:child","stage":"deploy","status":"success",
          "downstream_pipeline":{"id":90,"status":"running","web_url":"https://gitlab.com/group/app/-/pipelines/90"}}]
        """#)
        let run = CodeHostFixtures.run(nil, state: .running).with(id: "49")

        let jobs = try await gitlab.pipelineJobs(of: run, in: gitlabRepository)

        XCTAssertEqual(jobs.map(\.id), ["20", "12", "13", "14", "15", "16", "17", "18"],
                       "stage order by each stage's first job, the retried build kept once")
        XCTAssertEqual(jobs.map(\.stage), ["build", "test", "test", "deploy", "deploy", "deploy", "deploy", "cleanup"])
        let jobsRequest = try XCTUnwrap(transport.requests(to: "/api/v4/projects/42/pipelines/49/jobs").first)
        XCTAssertEqual(jobsRequest.queryValue("include_retried"), "true")
        let package = jobs[3]
        XCTAssertEqual(package.hold, .previousStage)
        XCTAssertEqual(package.displayState(in: run), .waiting)
        XCTAssertEqual(jobs[4].hold, .manualApproval)
        XCTAssertEqual(jobs[4].displayState(in: run), .manual)
        let bridge = jobs[5]
        XCTAssertEqual(bridge.name, "mobile:child")
        XCTAssertEqual(bridge.state, .running, "the downstream pipeline's status")
        XCTAssertEqual(bridge.webURL?.absoluteString, "https://gitlab.com/group/app/-/pipelines/90")
        XCTAssertEqual(jobs[6].displayState(in: run), .queued, "scheduled: queued with a timer")
        XCTAssertEqual(jobs[7].displayState(in: CodeHostFixtures.run(.failed).with(id: "49")), .notRun)
    }

    func testGitLabWithoutBridgesStillListsTheJobs() async throws {
        transport.on("/api/v4/projects/42/pipelines/49/jobs", body: #"[{"id":1,"name":"build","stage":"build","status":"success"}]"#)
        transport.on("/api/v4/projects/42/pipelines/49/bridges", status: 403, body: #"{"message":"403 Forbidden"}"#)

        let jobs = try await gitlab.pipelineJobs(of: CodeHostFixtures.run(.succeeded).with(id: "49"), in: gitlabRepository)

        XCTAssertEqual(jobs.map(\.name), ["build"])
    }

    func testGitLabRunsOfACommitAndRunningIncludesPending() async throws {
        transport.on("/api/v4/projects/42/pipelines", query: "status=pending", body: #"""
        [{"id":3,"ref":"refs/merge-requests/12/head","sha":"abc","status":"pending","created_at":"2026-12-08T10:05:00Z"}]
        """#)
        transport.on("/api/v4/projects/42/pipelines", query: "status=running", body: #"""
        [{"id":2,"ref":"main","sha":"abc","status":"running","created_at":"2026-12-08T10:00:00Z"}]
        """#)

        let page = try await gitlab.pipelineRuns(in: gitlabRepository, filter: CodeRunFilter(status: .inProgress, commitSHA: "abc"), cursor: nil)

        XCTAssertEqual(page.items.map(\.id), ["3", "2"])
        XCTAssertEqual(page.items.first?.pullRequestNumber, 12, "a merge request pipeline")
        XCTAssertNil(page.nextCursor)
        let requests = transport.requests(to: "/api/v4/projects/42/pipelines")
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests.allSatisfy { $0.queryValue("sha") == "abc" && $0.queryValue("per_page") == "100" })
    }

    // MARK: - Azure DevOps

    private let azureRepository = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead",
                                                 name: "Trailhead", defaultBranch: "main", webURL: nil, visibility: .private,
                                                 lastActivityAt: nil, summary: nil)

    private var azure: AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }

    func testAzureListsEveryStagePendingOnesAndApprovals() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds/812/timeline", body: #"""
        {"records":[
          {"id":"s3","type":"Stage","name":"Deploy","state":"pending","order":3},
          {"id":"s1","type":"Stage","name":"Build","state":"completed","result":"succeeded","order":1},
          {"id":"s2","type":"Stage","name":"Test","state":"inProgress","order":2},
          {"id":"s4","type":"Stage","name":"Release","state":"pending","order":4},
          {"id":"p1","parentId":"s1","type":"Phase","name":"Build","state":"completed","order":1},
          {"id":"j1","parentId":"p1","type":"Job","name":"Build","state":"completed","result":"succeeded","order":1},
          {"id":"p2","parentId":"s2","type":"Phase","name":"Tests","state":"inProgress","order":1},
          {"id":"j2b","parentId":"p2","type":"Job","name":"UI tests","state":"pending","order":2},
          {"id":"j2a","parentId":"p2","type":"Job","name":"Unit tests","state":"inProgress","order":1},
          {"id":"p3","parentId":"s3","type":"Phase","name":"Upload","state":"pending","order":1},
          {"id":"c3","parentId":"s3","type":"Checkpoint","name":"Checkpoint","state":"inProgress"},
          {"id":"a3","parentId":"c3","type":"Checkpoint.Approval","name":"Approval","state":"inProgress"}]}
        """#)
        let run = CodeHostFixtures.run(nil, state: .running).with(id: "812")

        let jobs = try await azure.pipelineJobs(of: run, in: azureRepository)

        XCTAssertEqual(jobs.map(\.name), ["Build", "Unit tests", "UI tests", "Upload", "Release"])
        XCTAssertEqual(jobs.map(\.stage), ["Build", "Test", "Test", "Deploy", "Release"])
        XCTAssertNil(jobs[2].hold, "the stage started: just queued")
        XCTAssertEqual(jobs[2].displayState(in: run), .queued)
        XCTAssertEqual(jobs[3].hold, .manualApproval, "an open approval of its stage")
        XCTAssertEqual(jobs[3].isPlaceholder, true, "a phase without job records yet")
        XCTAssertEqual(jobs[4].hold, .previousStage, "a stage with neither phase nor job")
        XCTAssertEqual(jobs[4].displayState(in: run), .waiting)
    }

    func testAzureSkippedStageAfterAFailureDidNotRun() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds/813/timeline", body: #"""
        {"records":[
          {"id":"s1","type":"Stage","name":"Test","state":"completed","result":"failed","order":1},
          {"id":"p1","parentId":"s1","type":"Phase","name":"Tests","state":"completed","order":1},
          {"id":"j1","parentId":"p1","type":"Job","name":"Unit tests","state":"completed","result":"failed","order":1},
          {"id":"j2","parentId":"p1","type":"Job","name":"Never started","state":"pending","order":2},
          {"id":"s2","type":"Stage","name":"Deploy","state":"completed","result":"skipped","order":2},
          {"id":"p2","parentId":"s2","type":"Phase","name":"Upload","state":"pending","order":1}]}
        """#)
        let run = CodeHostFixtures.run(.failed).with(id: "813")

        let jobs = try await azure.pipelineJobs(of: run, in: azureRepository)
        let overview = CodePipelineRunOverview(run: run, jobs: jobs)

        XCTAssertEqual(jobs.map(\.name), ["Unit tests", "Never started", "Upload"])
        XCTAssertEqual(jobs[1].conclusion, .skipped, "pending in a finished stage")
        XCTAssertEqual(jobs[2].conclusion, .skipped)
        XCTAssertEqual(overview.notRunStages, ["Deploy"])
        XCTAssertEqual(overview.jobsSummary, .failed(1, of: 3))
    }

    func testAzureRunsOfACommitArePickedOnDeviceAcrossPages() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds", query: "continuationToken=t1", headers: ["x-ms-continuationtoken": "t2"], body: """
        {"value":[{"id":2,"status":"completed","result":"succeeded","sourceVersion":"ABC123","triggerInfo":{"pr.number":"7"},"reason":"pullRequest"},
                  {"id":3,"status":"completed","result":"failed","sourceVersion":"zzz"}]}
        """)
        transport.on("/northwind/Mobile/_apis/build/builds", headers: ["x-ms-continuationtoken": "t1"], body: """
        {"value":[{"id":1,"status":"completed","result":"failed","sourceVersion":"other"}]}
        """)

        let page = try await azure.pipelineRuns(in: azureRepository, filter: CodeRunFilter(commitSHA: "abc123"), cursor: nil)

        XCTAssertEqual(page.items.map(\.id), ["2"], "the first page had none: the next was read")
        XCTAssertEqual(page.items.first?.pullRequestNumber, 7)
        XCTAssertEqual(page.nextCursor, "t2")
        let requests = transport.requests(to: "/northwind/Mobile/_apis/build/builds")
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.first?.queryValue("$top"), String(AzureDevOpsCodeHostProvider.commitRunsPageSize))
    }

    func testAzureCommitSearchStopsAfterAFewPages() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds", headers: ["x-ms-continuationtoken": "more"], body: """
        {"value":[{"id":1,"status":"completed","result":"failed","sourceVersion":"other"}]}
        """)

        let page = try await azure.pipelineRuns(in: azureRepository, filter: CodeRunFilter(commitSHA: "abc"), cursor: nil)

        XCTAssertTrue(page.items.isEmpty)
        XCTAssertEqual(page.nextCursor, "more", "the list can still read older pages")
        XCTAssertEqual(transport.requests.count, AzureDevOpsCodeHostProvider.commitRunsPages)
    }
}
