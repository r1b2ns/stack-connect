import XCTest
@testable import StackConnect

/// The GitHub workflow file's jobs (code navigation, phase 4): the tolerant
/// `jobs:` reader (simple jobs, `needs:` as a scalar, an inline or a block
/// list, matrix, `if:`, comments, quoted names, malformed input) and the
/// merge of the jobs GitHub listed with the file's jobs not created yet.
final class GitHubWorkflowJobsTests: XCTestCase {

    // MARK: - Parser

    func testSimpleWorkflow() throws {
        let yaml = """
        name: CI
        on:
          push:
            branches: [main]
        jobs:
          build:
            runs-on: macos-15
            steps:
              - uses: actions/checkout@v4
              - run: xcodebuild build
          test:
            name: Unit tests
            needs: build
            runs-on: macos-15
            steps:
              - run: xcodebuild test
        """

        let jobs = try XCTUnwrap(GitHubWorkflowJobsParser.jobs(in: yaml))

        XCTAssertEqual(jobs.map(\.id), ["build", "test"])
        XCTAssertNil(jobs[0].name)
        XCTAssertEqual(jobs[0].runName, "build")
        XCTAssertEqual(jobs[1].name, "Unit tests")
        XCTAssertEqual(jobs[1].needs, ["build"])
        XCTAssertFalse(jobs[1].hasMatrix)
    }

    func testNeedsListsInlineAndBlockAndCompact() throws {
        let yaml = """
        jobs:
          a:
            runs-on: ubuntu-latest
          b:
            runs-on: ubuntu-latest
          c:
            needs: [a, "b"]
          d:
            needs:
              - a
              - 'c'
          e:
            needs:
            - d
            steps:
            - run: echo hi
        """

        let jobs = try XCTUnwrap(GitHubWorkflowJobsParser.jobs(in: yaml))

        XCTAssertEqual(jobs.map(\.id), ["a", "b", "c", "d", "e"])
        XCTAssertEqual(jobs[2].needs, ["a", "b"])
        XCTAssertEqual(jobs[3].needs, ["a", "c"])
        XCTAssertEqual(jobs[4].needs, ["d"], "a sequence at the key's own indentation")
    }

    func testMatrixConditionCommentsAndQuotedNames() throws {
        let yaml = """
        # CI for every platform
        on: [push] # comment after a value
        jobs: # the jobs
          # a comment line inside jobs
          ui-tests:
            name: "UI tests: ${{ matrix.device }}"   # quoted, with a colon
            strategy:
              fail-fast: false
              matrix:
                device: [iPhone 16, iPad Air]
            if: github.event_name == 'push'
            runs-on: macos-15
          'deploy_app':
            name: 'Ship it # not a comment'
            needs: ui-tests
            if: >-
              github.ref == 'refs/heads/main'
            environment: production
        """

        let jobs = try XCTUnwrap(GitHubWorkflowJobsParser.jobs(in: yaml))

        XCTAssertEqual(jobs.map(\.id), ["ui-tests", "deploy_app"])
        XCTAssertEqual(jobs[0].name, "UI tests: ${{ matrix.device }}")
        XCTAssertEqual(jobs[0].literalName, "UI tests:")
        XCTAssertTrue(jobs[0].hasMatrix)
        XCTAssertEqual(jobs[0].condition, "github.event_name == 'push'")
        XCTAssertEqual(jobs[1].name, "Ship it # not a comment")
        XCTAssertEqual(jobs[1].needs, ["ui-tests"])
        XCTAssertEqual(jobs[1].condition, "github.ref == 'refs/heads/main'")
        XCTAssertFalse(jobs[1].hasMatrix)
    }

    func testFlowStrategyMatrixAndCRLF() throws {
        let yaml = "jobs:\r\n  build:\r\n    strategy: { matrix: { os: [a, b] } }\r\n    runs-on: x\r\n"

        let jobs = try XCTUnwrap(GitHubWorkflowJobsParser.jobs(in: yaml))

        XCTAssertEqual(jobs.map(\.id), ["build"])
        XCTAssertTrue(jobs[0].hasMatrix)
    }

    func testMalformedInputAnswersNil() {
        let cases: [String: String] = [
            "empty": "",
            "no jobs": "name: CI\non: push\n",
            "empty jobs": "jobs:\nname: CI\n",
            "flow jobs": "jobs: { build: { runs-on: x } }\n",
            "tabs": "jobs:\n\tbuild:\n\t\truns-on: x\n",
            "job with a value": "jobs:\n  build: x\n",
            "odd indentation": "jobs:\n    build:\n      runs-on: x\n  test:\n    runs-on: x\n",
            "bad job id": "jobs:\n  1build:\n    runs-on: x\n",
            "anchor merge": "jobs:\n  build:\n    <<: *defaults\n",
            "unclosed list": "jobs:\n  b:\n    needs: [a, c\n",
            "list item without a field": "jobs:\n  b:\n    - a\n",
            "binary": "\u{0}\u{1}jobs"
        ]
        for (label, yaml) in cases {
            XCTAssertNil(GitHubWorkflowJobsParser.jobs(in: yaml), label)
        }
    }

    func testRandomInputNeverCrashes() {
        var generator = SystemRandomNumberGenerator()
        let alphabet = Array("jobs:needs-[]{}'\"#\n\t abc&*|>")
        for _ in 0..<300 {
            let text = String((0..<Int.random(in: 0..<120, using: &generator)).map { _ in alphabet.randomElement(using: &generator)! })
            _ = GitHubWorkflowJobsParser.jobs(in: text)
        }
    }

    // MARK: - Merge

    private func run(_ state: CodePipelineState, conclusion: CodePipelineConclusion? = nil) -> CodePipelineRun {
        CodePipelineRun(id: "77", name: "CI", branch: "main", commitSHA: "abc", state: state, conclusion: conclusion,
                        rawStatus: state.rawValue, startedAt: nil, finishedAt: nil, webURL: URL(string: "https://github.com/o/r/actions/runs/77"))
    }

    private func listed(_ id: String, _ name: String, _ state: CodePipelineState, _ conclusion: CodePipelineConclusion? = nil) -> CodePipelineJob {
        CodePipelineJob(id: id, runId: "77", name: name, state: state, conclusion: conclusion, rawStatus: "")
    }

    private let workflow = [
        GitHubWorkflowJob(id: "build", name: nil),
        GitHubWorkflowJob(id: "test", name: "Test", needs: ["build"], hasMatrix: true),
        GitHubWorkflowJob(id: "deploy", name: "Deploy ${{ inputs.env }}", needs: ["build", "test"]),
        GitHubWorkflowJob(id: "notify", name: "Notify")
    ]

    func testListedJobsKeepTheirPlaceAndMissingOnesWait() {
        let jobs = GitHubWorkflowJobMerger.merge(listed: [
            listed("2", "Test (iPhone 16)", .running),
            listed("1", "build", .completed, .succeeded),
            listed("3", "Test (iPad Air)", .queued),
            listed("9", "Dynamic job", .running)
        ], workflow: workflow, run: run(.running))

        XCTAssertEqual(jobs.map(\.id), ["1", "2", "3", "workflow.deploy", "workflow.notify", "9"],
                       "file order, matrix runs under their job, unknown ones last")
        let deploy = jobs[3]
        XCTAssertEqual(deploy.name, "Deploy", "the literal part of a name with expressions")
        XCTAssertEqual(deploy.state, .queued)
        XCTAssertEqual(deploy.hold, .previousStage)
        XCTAssertEqual(deploy.waitsFor, ["build", "Test"])
        XCTAssertEqual(deploy.isPlaceholder, true)
        XCTAssertEqual(deploy.runId, "77")
        let notify = jobs[4]
        XCTAssertNil(notify.hold, "needs nothing: just queued")
        XCTAssertEqual(notify.displayState(in: run(.running)), .queued)
        XCTAssertEqual(deploy.displayState(in: run(.running)), .waiting)
    }

    func testAReusableWorkflowRunAndAnExpressionNameMatch() {
        let owner = GitHubWorkflowJobMerger.owner(of: "Deploy production / upload", in: workflow)
        XCTAssertEqual(owner?.id, "deploy", "a name with expressions, by its literal start")
        XCTAssertEqual(GitHubWorkflowJobMerger.owner(of: "build / compile", in: workflow)?.id, "build")
        XCTAssertNil(GitHubWorkflowJobMerger.owner(of: "builder", in: workflow))
    }

    func testMissingJobsOfAFinishedRunDidNotRun() {
        let failed = run(.completed, conclusion: .failed)
        let jobs = GitHubWorkflowJobMerger.merge(listed: [listed("1", "build", .completed, .failed)], workflow: workflow, run: failed)

        let test = jobs[1]
        XCTAssertEqual(test.state, .completed)
        XCTAssertEqual(test.conclusion, .skipped)
        XCTAssertNil(test.hold)
        XCTAssertEqual(test.displayState(in: failed), .notRun)
    }

    func testWithoutAWorkflowTheListedJobsStayAsTheyAre() {
        let listedJobs = [listed("1", "build", .running)]
        XCTAssertEqual(GitHubWorkflowJobMerger.merge(listed: listedJobs, workflow: [], run: run(.running)), listedJobs)
    }
}
