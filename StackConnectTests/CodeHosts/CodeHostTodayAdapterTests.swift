import XCTest
@testable import StackConnect

/// The code host calls Today adds (plan `today.md` §6.3), per host, from
/// fixtures: recent runs of every branch, a run by id, a run's jobs (steps,
/// stages) and the failing step's log excerpt — GitHub's through a redirect
/// to a pre-signed URL fetched without the token — and the requested
/// reviewers of pull requests.
final class CodeHostTodayAdapterTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    private let since = Date(timeIntervalSince1970: 1_796_637_600) // 2026-12-07T10:00:00Z

    // MARK: - GitHub

    private var github: GitHubCodeHostProvider {
        GitHubCodeHostProvider(token: "ghp_secret", transport: transport)
    }

    private var githubRepository: CodeRepository { CodeHostFixtures.repository(.github, path: "octo/hello") }

    private let githubRun = #"""
    {"id":30433642,"name":"CI","workflow_id":161335,"display_title":"Bump version","head_branch":"release/2.5",
     "head_sha":"acb5","event":"push","status":"completed","conclusion":"failure","run_attempt":1,
     "run_started_at":"2026-12-07T10:01:00Z","updated_at":"2026-12-07T10:09:00Z",
     "html_url":"https://github.com/octo/hello/actions/runs/30433642","actor":{"login":"octocat"},
     "head_commit":{"id":"acb5","message":"Bump version\n\nLong body"}}
    """#

    func testGitHubRecentRunsAskEveryBranchCreatedSinceTheDate() async throws {
        transport.on("/repos/octo/hello/actions/runs", body: #"{"total_count":2,"workflow_runs":[\#(githubRun),"#
            + #"{"id":2,"name":"Release","workflow_id":9,"head_branch":"main","status":"in_progress","conclusion":null,"#
            + #""created_at":"2026-12-07T11:00:00Z","head_commit":null,"actor":{"login":"ana"}}]}"#)

        let runs = try await github.recentPipelineRuns(in: githubRepository, since: since)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.query, "created=%3E%3D2026-12-07T10:00:00Z&per_page=100", "every branch, created since")
        XCTAssertNil(request.queryValue("branch"))
        XCTAssertEqual(runs.count, 2)
        let failed = runs[0]
        XCTAssertEqual(failed.id, "30433642")
        XCTAssertEqual(failed.status, .failed)
        XCTAssertEqual(failed.workflowId, "161335")
        XCTAssertEqual(failed.title, "Bump version")
        XCTAssertEqual(failed.author, "octocat")
        XCTAssertEqual(failed.branch, "release/2.5")
        XCTAssertEqual(failed.workflowBranchKey, "161335.release/2.5")
        let live = runs[1]
        XCTAssertEqual(live.status, .running)
        XCTAssertTrue(live.isLive)
        XCTAssertNil(live.title, "no head commit")
        XCTAssertEqual(live.author, "ana")
    }

    func testGitHubRunByIdAndAGoneRun() async throws {
        transport.on("/repos/octo/hello/actions/runs/30433642", body: githubRun)
        transport.on("/repos/octo/hello/actions/runs/1", status: 404, body: "{}")

        let run = try await github.pipelineRun(id: "30433642", in: githubRepository)
        let gone = try await github.pipelineRun(id: "1", in: githubRepository)

        XCTAssertEqual(run?.status, .failed)
        XCTAssertNil(gone)
    }

    func testGitHubJobsCarryTheirStepsAndTheFailingOne() async throws {
        transport.on("/repos/octo/hello/actions/runs/30433642/jobs", body: #"""
        {"total_count":2,"jobs":[
          {"id":399444495,"name":"lint","status":"completed","conclusion":"success","started_at":"2026-12-07T10:01:10Z",
           "completed_at":"2026-12-07T10:02:00Z","html_url":"https://github.com/octo/hello/actions/runs/30433642/job/399444495",
           "steps":[{"name":"Checkout","status":"completed","conclusion":"success","number":1}]},
          {"id":399444496,"name":"build","status":"completed","conclusion":"failure","started_at":"2026-12-07T10:02:00Z",
           "completed_at":"2026-12-07T10:09:00Z","html_url":"https://github.com/octo/hello/actions/runs/30433642/job/399444496",
           "steps":[{"name":"Archive","status":"completed","conclusion":"failure","number":4},
                    {"name":"Checkout","status":"completed","conclusion":"success","number":1},
                    {"name":"Upload","status":"completed","conclusion":"skipped","number":5}]}]}
        """#)
        let run = GitHubCodeHostProvider.map(try CodeHostHTTPClient.decode(GitHubWorkflowRun.self, from: Data(githubRun.utf8)))

        let jobs = try await github.pipelineJobs(of: run, in: githubRepository)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("filter"), "latest")
        XCTAssertEqual(jobs.map(\.name), ["lint", "build"])
        XCTAssertEqual(jobs[1].status, .failed)
        XCTAssertEqual(jobs[1].runId, "30433642")
        XCTAssertEqual(jobs[1].steps.map(\.number), [1, 4, 5], "steps in order")
        XCTAssertEqual(jobs[1].failingStep?.name, "Archive")
        XCTAssertEqual(jobs[1].failingStep?.number, 4)
        XCTAssertNil(jobs[0].failingStep)
    }

    func testGitHubExcerptFollowsTheRedirectWithoutTheToken() async throws {
        let signed = "https://pipelines.actions.githubusercontent.com/serviceHosts/abc/logs/step4.txt?sig=xyz&se=2026"
        transport.on("/repos/octo/hello/actions/jobs/399444496/steps/4/logs", status: 302, headers: ["Location": signed], body: "")
        var log = (1...30).map { "2026-12-07T10:05:\(String(format: "%02d", $0)).1234567Z line \($0)" }
        log.append("2026-12-07T10:06:00.0000000Z ##[error]Process completed with exit code 65.")
        transport.on("/serviceHosts/abc/logs/step4.txt", headers: ["Content-Type": "text/plain"], body: log.joined(separator: "\n"))

        let excerpt = try await github.failingLogExcerpt(of: githubFailedJob, in: githubRepository)

        let lines = try XCTUnwrap(excerpt).components(separatedBy: "\n")
        XCTAssertEqual(lines.count, CodeHostLogExcerpt.lineCount)
        XCTAssertEqual(lines.last, "Process completed with exit code 65.", "marker and timestamp stripped")
        XCTAssertEqual(lines.first, "line 12")
        let api = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(api.url?.host, "api.github.com")
        XCTAssertEqual(api.value(forHTTPHeaderField: "Authorization"), "Bearer ghp_secret")
        let download = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(download.url?.host, "pipelines.actions.githubusercontent.com")
        XCTAssertNil(download.value(forHTTPHeaderField: "Authorization"), "never the token to the signed URL's host")
        XCTAssertTrue(download.allHTTPHeaderFields?.values.allSatisfy { !$0.contains("ghp_secret") } ?? true)
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testGitHubExcerptFallsBackToTheJobLogWithoutTheStepEndpoint() async throws {
        transport.on("/repos/octo/hello/actions/jobs/399444496/steps/4/logs", status: 404, body: "{}")
        transport.on("/repos/octo/hello/actions/jobs/399444496/logs", status: 302,
                     headers: ["Location": "https://results-receiver.actions.githubusercontent.com/job.txt"], body: "")
        transport.on("/job.txt", body: "##[group]Run xcodebuild\nerror: build failed\n##[endgroup]")

        let excerpt = try await github.failingLogExcerpt(of: githubFailedJob, in: githubRepository)

        XCTAssertEqual(excerpt, "error: build failed")
    }

    func testGitHubRefusesAPlainHttpRedirect() async {
        transport.on("/repos/octo/hello/actions/jobs/399444496/steps/4/logs", status: 302,
                     headers: ["Location": "http://evil.example.com/log.txt"], body: "")

        await XCTAssertThrowsCodeHostError(try await github.failingLogExcerpt(of: githubFailedJob, in: githubRepository), .invalidResponse)
        XCTAssertEqual(transport.requests.count, 1, "nothing sent to the http host")
    }

    func testGitHubAnExpiredLogIsNoExcerpt() async throws {
        transport.on("/repos/octo/hello/actions/jobs/399444496/steps/4/logs", status: 302,
                     headers: ["Location": "https://pipelines.actions.githubusercontent.com/old.txt"], body: "")
        transport.on("/old.txt", status: 404, body: "")
        transport.on("/repos/octo/hello/actions/jobs/399444496/logs", status: 410, body: "{}")

        let excerpt = try await github.failingLogExcerpt(of: githubFailedJob, in: githubRepository)

        XCTAssertNil(excerpt)
    }

    func testGitHubRateLimitOnRunsIsRateLimited() async {
        transport.on("/repos/octo/hello/actions/runs", status: 429, headers: ["Retry-After": "60"], body: "{}")

        await XCTAssertThrowsCodeHostError(try await github.recentPipelineRuns(in: githubRepository, since: since), .rateLimited(retryAfter: 60))
    }

    func testGitHubPullRequestsListTheirRequestedReviewers() async throws {
        transport.on("/repos/octo/hello/pulls", body: #"""
        [{"number":42,"title":"Add widget","user":{"login":"ana"},"draft":false,
          "requested_reviewers":[{"login":"octocat"},{"login":"bob"}],"requested_teams":[{"slug":"ios"}]}]
        """#)

        let pulls = try await github.openPullRequests(in: githubRepository)

        XCTAssertEqual(pulls.first?.requestedReviewers, ["octocat", "bob"])
        XCTAssertTrue(pulls[0].awaitsReview(from: CodeHostUser(login: "OctoCat")))
        XCTAssertFalse(pulls[0].awaitsReview(from: CodeHostUser(login: "carol")))
    }

    private var githubFailedJob: CodePipelineJob {
        CodePipelineJob(id: "399444496", runId: "30433642", name: "build", state: .completed, conclusion: .failed,
                        rawStatus: "failure", steps: [CodePipelineStep(number: 4, name: "Archive", state: .completed, conclusion: .failed)])
    }

    // MARK: - GitLab

    private var gitlab: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)
    }

    private var gitlabRepository: CodeRepository { CodeHostFixtures.repository(.gitlab, path: "group/app", id: "42") }

    func testGitLabRecentRunsReadDetailsOnlyForTheRunsThatShow() async throws {
        transport.on("/api/v4/projects/42/pipelines", body: #"""
        [{"id":50,"ref":"main","sha":"a1","status":"running","web_url":"https://gitlab.com/group/app/-/pipelines/50",
          "created_at":"2026-12-07T11:00:00Z","updated_at":"2026-12-07T11:05:00Z"},
         {"id":49,"ref":"main","sha":"a0","status":"failed","created_at":"2026-12-07T10:30:00Z","updated_at":"2026-12-07T10:40:00Z"},
         {"id":48,"ref":"release/2.5","sha":"b1","status":"success","created_at":"2026-12-07T10:10:00Z","updated_at":"2026-12-07T10:20:00Z"}]
        """#)
        transport.on("/api/v4/projects/42/pipelines/50", body: #"""
        {"id":50,"ref":"main","sha":"a1","status":"running","started_at":"2026-12-07T11:01:00Z","user":{"username":"ana"}}
        """#)
        transport.on("/api/v4/projects/42/pipelines/48", body: #"""
        {"id":48,"ref":"release/2.5","sha":"b1","status":"success","started_at":"2026-12-07T10:11:00Z",
         "finished_at":"2026-12-07T10:19:00Z","user":{"username":"bob"}}
        """#)

        let runs = try await gitlab.recentPipelineRuns(in: gitlabRepository, since: since)

        let list = try XCTUnwrap(transport.requests(to: "/api/v4/projects/42/pipelines").first)
        XCTAssertEqual(list.queryValue("updated_after"), "2026-12-07T10:00:00Z")
        XCTAssertEqual(list.queryValue("order_by"), "updated_at")
        XCTAssertTrue(transport.requests(to: "/api/v4/projects/42/pipelines/49").isEmpty, "a superseded run of main keeps the list's dates")
        XCTAssertEqual(runs.map(\.id), ["50", "49", "48"])
        XCTAssertEqual(runs[0].author, "ana")
        XCTAssertEqual(runs[0].startedAt, CodeHostDate.parse("2026-12-07T11:01:00Z"))
        XCTAssertEqual(runs[2].finishedAt, CodeHostDate.parse("2026-12-07T10:19:00Z"))
        XCTAssertEqual(runs[1].finishedAt, CodeHostDate.parse("2026-12-07T10:40:00Z"), "the list's last update stands for the finish")
    }

    func testGitLabDetailsAreCapped() {
        let pipelines = (0..<30).map { index in
            GitLabPipeline(id: index, name: nil, ref: "branch-\(index)", sha: nil, status: "success", webURL: nil,
                           createdAt: nil, startedAt: nil, finishedAt: nil, updatedAt: nil, user: nil)
        }

        XCTAssertEqual(GitLabCodeHostProvider.pipelinesNeedingDetails(pipelines).count, GitLabCodeHostProvider.pipelineDetailLimit)
    }

    func testGitLabJobsCarryTheirStageAndAllowFailure() async throws {
        transport.on("/api/v4/projects/42/pipelines/49/jobs", body: #"""
        [{"id":8,"name":"test","stage":"test","status":"failed","allow_failure":false,"started_at":"2026-12-07T10:31:00Z",
          "finished_at":"2026-12-07T10:39:00Z","web_url":"https://gitlab.com/group/app/-/jobs/8","failure_reason":"script_failure"},
         {"id":7,"name":"archive_ios","stage":"build","status":"success","allow_failure":false},
         {"id":9,"name":"lint","stage":"test","status":"failed","allow_failure":true}]
        """#)

        let jobs = try await gitlab.pipelineJobs(of: CodeHostFixtures.run(.failed).with(id: "49"), in: gitlabRepository)

        XCTAssertEqual(jobs.map(\.id), ["7", "8", "9"])
        XCTAssertEqual(jobs.map(\.stage), ["build", "test", "test"])
        XCTAssertEqual(jobs[1].status, .failed)
        XCTAssertTrue(jobs[2].allowsFailure)
        XCTAssertTrue(jobs[1].steps.isEmpty)
    }

    func testGitLabExcerptIsTheTraceTailWithoutColoursOrSections() async throws {
        let esc = "\u{1B}"
        let trace = [
            "section_start:1700000000:step_script\r\(esc)[0K\(esc)[0;m$ ./gradlew test",
            "\(esc)[31mFAILURE: Build failed with an exception.\(esc)[0m",
            "section_end:1700000060:step_script\r\(esc)[0K",
            "ERROR: Job failed: exit code 1"
        ].joined(separator: "\n")
        transport.on("/api/v4/projects/42/jobs/8/trace", headers: ["Content-Type": "text/plain"], body: trace)
        let job = CodePipelineJob(id: "8", runId: "49", name: "test", state: .completed, conclusion: .failed, rawStatus: "failed")

        let excerpt = try await gitlab.failingLogExcerpt(of: job, in: gitlabRepository)

        XCTAssertEqual(excerpt, "$ ./gradlew test\nFAILURE: Build failed with an exception.\nERROR: Job failed: exit code 1")
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "glpat-secret")
    }

    func testGitLabMergeRequestsListTheirReviewers() async throws {
        transport.on("/api/v4/projects/42/merge_requests", body: #"""
        [{"iid":12,"title":"Add widget","author":{"username":"ana"},"reviewers":[{"id":1,"username":"bob"}]}]
        """#)

        let pulls = try await gitlab.openPullRequests(in: gitlabRepository)

        XCTAssertEqual(pulls.first?.requestedReviewers, ["bob"])
    }

    // MARK: - Azure DevOps

    private var azure: AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }

    private var azureRepository: CodeRepository {
        CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead", name: "Trailhead",
                       defaultBranch: "main", webURL: nil, visibility: .private, lastActivityAt: nil, summary: nil)
    }

    private let azureBuild = #"""
    {"id":812,"buildNumber":"20261207.3","status":"completed","result":"failed","queueTime":"2026-12-07T10:00:30Z",
     "startTime":"2026-12-07T10:01:00Z","finishTime":"2026-12-07T10:09:00Z","sourceBranch":"refs/heads/release/2.5",
     "sourceVersion":"a91","reason":"individualCI","requestedFor":{"displayName":"Ana","uniqueName":"ana@x.com"},
     "definition":{"id":5,"name":"iOS-CI"},"triggerInfo":{"ci.message":"Bump version\nbody","ci.sourceSha":"a91","n":1},
     "_links":{"web":{"href":"https://dev.azure.com/northwind/Mobile/_build/results?buildId=812"}}}
    """#

    func testAzureRecentRunsMergeTheWindowAndTheBuildsStillInProgress() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds", query: "statusFilter=inProgress", body: #"""
        {"count":2,"value":[{"id":700,"status":"inProgress","startTime":"2026-12-06T09:00:00Z","definition":{"id":5,"name":"iOS-CI"}},
                            {"id":812,"status":"inProgress"}]}
        """#)
        transport.on("/northwind/Mobile/_apis/build/builds", body: #"{"count":1,"value":[\#(azureBuild)]}"#)

        let runs = try await azure.recentPipelineRuns(in: azureRepository, since: since)

        let window = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(window.queryValue("minTime"), "2026-12-07T10:00:00Z")
        XCTAssertEqual(window.queryValue("queryOrder"), "queueTimeDescending")
        XCTAssertEqual(window.queryValue("repositoryId"), "repo-1")
        XCTAssertEqual(transport.requests.last?.queryValue("statusFilter"), "inProgress")
        XCTAssertNil(transport.requests.last?.queryValue("minTime"))
        XCTAssertEqual(runs.map(\.id), ["812", "700"], "deduped, newest first")
        XCTAssertEqual(runs[0].status, .failed, "the window's copy wins")
        XCTAssertEqual(runs[0].title, "Bump version")
        XCTAssertEqual(runs[0].author, "Ana")
        XCTAssertEqual(runs[0].workflowId, "5")
        XCTAssertEqual(runs[1].status, .running)
    }

    func testAzureRunById() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds/812", body: azureBuild)

        let run = try await azure.pipelineRun(id: "812", in: azureRepository)

        XCTAssertEqual(run?.branch, "release/2.5")
        XCTAssertEqual(run?.status, .failed)
    }

    func testAzureTimelineGivesJobsWithStagesAndTaskSteps() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds/812/timeline", body: azureTimeline)
        let run = CodeHostFixtures.run(.failed).with(id: "812")

        let jobs = try await azure.pipelineJobs(of: run, in: azureRepository)

        XCTAssertEqual(jobs.map(\.name), ["Lint", "Archive iOS"], "by stage order")
        XCTAssertEqual(jobs.map(\.stage), ["Check", "Build"])
        let archive = jobs[1]
        XCTAssertEqual(archive.status, .failed)
        XCTAssertEqual(archive.steps.map(\.name), ["Checkout", "Xcode archive"])
        XCTAssertEqual(archive.failingStep?.logId, "14")
        XCTAssertEqual(archive.failingStep?.errorMessages, ["Command failed with exit code 65"])
        XCTAssertEqual(jobs[0].status, .succeeded, "succeeded with issues is a pass")
    }

    func testAzureExcerptPrefersTheIssuesMessages() async throws {
        let job = try await azureFailedJob()
        let before = transport.requests.count

        let excerpt = try await azure.failingLogExcerpt(of: job, in: azureRepository)

        XCTAssertEqual(excerpt, "Command failed with exit code 65")
        XCTAssertEqual(transport.requests.count, before, "no log call")
    }

    func testAzureExcerptReadsTheLogTailWithoutIssues() async throws {
        var job = try await azureFailedJob()
        job.steps[1].errorMessages = []
        transport.on("/northwind/Mobile/_apis/build/builds/812/logs/14", body: #"{"count":2,"value":["2026-12-07T10:08:00.1234567Z ##[section]Starting: archive","2026-12-07T10:08:59.1234567Z ##[error]Exit code 65"]}"#)
        transport.on("/northwind/Mobile/_apis/build/builds/812/logs", body: #"{"count":1,"value":[{"id":14,"lineCount":300}]}"#)

        let excerpt = try await azure.failingLogExcerpt(of: job, in: azureRepository)

        XCTAssertEqual(excerpt, "Exit code 65")
        let logRequest = try XCTUnwrap(transport.requests(to: "/northwind/Mobile/_apis/build/builds/812/logs/14").first)
        XCTAssertEqual(logRequest.queryValue("startLine"), "261")
        XCTAssertEqual(logRequest.queryValue("endLine"), "300")
    }

    func testAzurePullRequestsListReviewersWithoutAVote() async throws {
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/pullrequests", body: #"""
        {"value":[{"pullRequestId":147,"title":"Add widget","reviewers":[
          {"id":"me-guid","vote":0},{"id":"approved","vote":10},{"id":"declined","vote":0,"hasDeclined":true},
          {"id":"team","vote":0,"isContainer":true}]}]}
        """#)

        let pulls = try await azure.openPullRequests(in: azureRepository)

        XCTAssertEqual(pulls.first?.requestedReviewers, ["me-guid"])
        XCTAssertTrue(pulls[0].awaitsReview(from: CodeHostUser(login: "northwind", id: "ME-GUID")))
    }

    func testAzureCurrentUserReadsTheIdentityIdBestEffort() async throws {
        transport.on("/northwind/_apis/projects", body: #"{"count":1,"value":[{"id":"p1","name":"Mobile"}]}"#)
        transport.on("/northwind/_apis/connectionData", body: #"{"authenticatedUser":{"id":"me-guid"}}"#)

        let user = try await azure.currentUser()

        XCTAssertEqual(user, CodeHostUser(login: "northwind", displayName: nil, id: "me-guid"))
    }

    private let azureTimeline = #"""
    {"id":"t","records":[
      {"id":"s2","parentId":null,"type":"Stage","name":"Build","state":"completed","result":"failed","order":2},
      {"id":"s1","parentId":null,"type":"Stage","name":"Check","state":"completed","result":"succeeded","order":1},
      {"id":"p2","parentId":"s2","type":"Phase","name":"Archive","order":1},
      {"id":"p1","parentId":"s1","type":"Phase","name":"Lint","order":1},
      {"id":"j2","parentId":"p2","type":"Job","name":"Archive iOS","state":"completed","result":"failed","order":1,
       "startTime":"2026-12-07T10:02:00Z","finishTime":"2026-12-07T10:09:00Z","log":{"id":9}},
      {"id":"j1","parentId":"p1","type":"Job","name":"Lint","state":"completed","result":"succeededWithIssues","order":1},
      {"id":"t5","parentId":"j2","type":"Task","name":"Xcode archive","state":"completed","result":"failed","order":4,
       "log":{"id":14},"issues":[{"type":"warning","message":"Deprecated"},{"type":"error","message":"Command failed with exit code 65"}]},
      {"id":"t1","parentId":"j2","type":"Task","name":"Checkout","state":"completed","result":"succeeded","order":1,"log":{"id":10}}]}
    """#

    private func azureFailedJob() async throws -> CodePipelineJob {
        transport.on("/northwind/Mobile/_apis/build/builds/812/timeline", body: azureTimeline)
        let jobs = try await azure.pipelineJobs(of: CodeHostFixtures.run(.failed).with(id: "812"), in: azureRepository)
        return try XCTUnwrap(jobs.last)
    }

    // MARK: - Excerpt

    func testExcerptKeepsTheLastLinesAndCutsLongOnes() {
        let long = String(repeating: "x", count: 1_000)
        let log = (1...25).map { "line \($0)" }.joined(separator: "\n") + "\n\n   \n" + long

        let excerpt = CodeHostLogExcerpt.tail(of: log, lines: 3)

        XCTAssertEqual(excerpt?.components(separatedBy: "\n").count, 3)
        XCTAssertTrue(excerpt?.hasPrefix("line 24\nline 25\n") ?? false)
        XCTAssertEqual(excerpt?.components(separatedBy: "\n").last?.count, CodeHostLogExcerpt.maxLineLength + 1)
        XCTAssertNil(CodeHostLogExcerpt.tail(of: "##[group]Run x\n##[endgroup]\n"))
    }
}

extension CodePipelineRun {
    func with(id: String) -> CodePipelineRun {
        var copy = CodePipelineRun(id: id, name: name, branch: branch, commitSHA: commitSHA, state: state, conclusion: conclusion,
                                   rawStatus: rawStatus, startedAt: startedAt, finishedAt: finishedAt, webURL: webURL)
        copy.workflowId = workflowId
        copy.title = title
        copy.author = author
        return copy
    }
}
