import XCTest
@testable import StackConnect

/// The whole run, stage by stage (code navigation, phase 4): each job's
/// display state (queued, waiting, manual, not run…), the grouping in stage
/// order, each stage's summary, the header's counts, and the Codable
/// back-compat of the persisted pipeline enums and the new job fields.
final class CodePipelineStagesTests: XCTestCase {

    private func run(_ state: CodePipelineState, _ conclusion: CodePipelineConclusion? = nil) -> CodePipelineRun {
        CodePipelineRun(id: "r", name: "CI", branch: "main", commitSHA: "abc", state: state, conclusion: conclusion,
                        rawStatus: "", startedAt: nil, finishedAt: nil, webURL: nil)
    }

    private func job(_ id: String, stage: String?, _ state: CodePipelineState, _ conclusion: CodePipelineConclusion? = nil,
                     hold: CodePipelineJobHold? = nil, allowsFailure: Bool = false) -> CodePipelineJob {
        CodePipelineJob(id: id, runId: "r", name: id, stage: stage, state: state, conclusion: conclusion, rawStatus: "",
                        allowsFailure: allowsFailure, hold: hold)
    }

    // MARK: - Display state

    func testDisplayStatesOfALiveRun() {
        let live = run(.running)
        XCTAssertEqual(job("a", stage: nil, .queued).displayState(in: live), .queued)
        XCTAssertEqual(job("a", stage: nil, .queued, hold: .previousStage).displayState(in: live), .waiting)
        XCTAssertEqual(job("a", stage: nil, .queued, hold: .manualApproval).displayState(in: live), .manual)
        XCTAssertEqual(job("a", stage: nil, .running).displayState(in: live), .running)
        XCTAssertEqual(job("a", stage: nil, .completed, .skipped).displayState(in: live), .skipped)
        XCTAssertEqual(job("a", stage: nil, .completed, .neutral).displayState(in: live), .neutral)
    }

    func testDisplayStatesOfAFinishedRun() {
        let failed = run(.completed, .failed)
        XCTAssertEqual(job("a", stage: nil, .completed, .skipped).displayState(in: failed), .notRun, "skipped because of a failure")
        XCTAssertEqual(job("a", stage: nil, .queued, hold: .previousStage).displayState(in: failed), .notRun)
        XCTAssertEqual(job("a", stage: nil, .queued, hold: .manualApproval).displayState(in: failed), .manual, "can still be played")
        XCTAssertEqual(job("a", stage: nil, .completed, .cancelled).displayState(in: run(.completed, .cancelled)), .cancelled)
        XCTAssertEqual(job("a", stage: nil, .completed, .skipped).displayState(in: run(.completed, .succeeded)), .skipped,
                       "a condition skipped it in a passing run")
        XCTAssertTrue(CodePipelineJobDisplayState.waiting.hasNotStarted)
        XCTAssertFalse(CodePipelineJobDisplayState.failed.hasNotStarted)
    }

    // MARK: - Stages

    private var uiTests: [CodePipelineJob] {
        [
            job("build", stage: "Build", .completed, .succeeded),
            job("lint", stage: "Build", .completed, .succeeded),
            job("unit", stage: "Test", .completed, .succeeded),
            job("iphone", stage: "Test", .completed, .failed),
            job("ipad", stage: "Test", .completed, .failed),
            job("archive", stage: "Deploy", .completed, .skipped),
            job("notify", stage: "Deploy", .completed, .skipped)
        ]
    }

    func testAFailedRunGroupsItsStagesAndSaysWhatDidNotRun() {
        let overview = CodePipelineRunOverview(run: run(.completed, .failed), jobs: uiTests)

        XCTAssertEqual(overview.stages.map(\.name), ["Build", "Test", "Deploy"])
        XCTAssertEqual(overview.stages.map(\.summary), [.succeeded, .failed, .notRun])
        XCTAssertEqual(overview.jobsSummary, .failed(2, of: 7))
        XCTAssertEqual(overview.notRunStages, ["Deploy"])
        XCTAssertTrue(overview.hasStages)
        XCTAssertEqual(overview.state(of: uiTests[5]), .notRun)
        XCTAssertEqual(overview.previousStage(of: uiTests[5]), "Test")
        XCTAssertNil(overview.previousStage(of: uiTests[0]))
    }

    func testALiveRunCountsFinishedJobsAndSummarizesStages() {
        let jobs = [
            job("build", stage: "Build", .completed, .succeeded),
            job("unit", stage: "Test", .running),
            job("ui", stage: "Test", .queued),
            job("upload", stage: "Deploy", .queued, hold: .previousStage),
            job("promote", stage: "Deploy", .queued, hold: .manualApproval),
            job("release", stage: "Release", .queued, hold: .manualApproval)
        ]
        let overview = CodePipelineRunOverview(run: run(.running), jobs: jobs)

        XCTAssertEqual(overview.stages.map(\.summary), [.succeeded, .running, .waiting, .manual])
        XCTAssertEqual(overview.jobsSummary, .finished(1, of: 6))
        XCTAssertTrue(overview.notRunStages.isEmpty, "nothing is 'not run' while the run is live")
    }

    func testStagesKeepTheOrderOfFirstAppearance() {
        let jobs = [
            job("a", stage: "test", .completed, .succeeded),
            job("b", stage: "build", .completed, .succeeded),
            job("c", stage: "test", .completed, .succeeded)
        ]
        let overview = CodePipelineRunOverview(run: run(.completed, .succeeded), jobs: jobs)

        XCTAssertEqual(overview.stages.map(\.name), ["test", "build"])
        XCTAssertEqual(overview.stages[0].jobs.map(\.id), ["a", "c"])
        XCTAssertEqual(overview.jobsSummary, .total(3))
    }

    func testJobsWithoutStagesFormOneUnnamedGroup() {
        let overview = CodePipelineRunOverview(run: run(.running), jobs: [job("a", stage: nil, .running), job("b", stage: nil, .queued)])

        XCTAssertEqual(overview.stages.count, 1)
        XCTAssertNil(overview.stages[0].name)
        XCTAssertFalse(overview.hasStages)
        XCTAssertEqual(overview.stages[0].summary, .running)
    }

    func testStageSummaryPriorities() {
        func summary(_ jobs: [CodePipelineJob], in run: CodePipelineRun) -> CodePipelineJobDisplayState {
            CodePipelineRunOverview(run: run, jobs: jobs).stages[0].summary
        }
        let passed = run(.completed, .succeeded)
        XCTAssertEqual(summary([job("a", stage: "s", .completed, .failed, allowsFailure: true),
                                job("b", stage: "s", .completed, .succeeded)], in: passed), .succeeded,
                       "an allowed failure doesn't fail the stage")
        XCTAssertEqual(summary([job("a", stage: "s", .completed, .skipped), job("b", stage: "s", .completed, .skipped)], in: passed), .skipped)
        XCTAssertEqual(summary([job("a", stage: "s", .completed, .cancelled), job("b", stage: "s", .completed, .succeeded)],
                               in: run(.completed, .cancelled)), .cancelled)
        XCTAssertEqual(summary([job("a", stage: "s", .queued), job("b", stage: "s", .queued, hold: .previousStage)], in: run(.running)),
                       .queued)
        XCTAssertNil(CodePipelineRunOverview(run: passed, jobs: []).jobsSummary)
    }

    // MARK: - Codable back-compat

    /// A run as caches stored it before code navigation (no run number,
    /// trigger, pull request, workflow path).
    private let legacyRun = """
    {"id":"1","name":"CI","branch":"main","commitSHA":"abc","state":"completed","conclusion":"failed",
     "rawStatus":"failure","webURL":"https://example.com/run/1"}
    """

    func testAnOldCachedRunStillDecodes() throws {
        let run = try JSONDecoder().decode(CodePipelineRun.self, from: Data(legacyRun.utf8))

        XCTAssertEqual(run.status, .failed)
        XCTAssertNil(run.runNumber)
        XCTAssertNil(run.pullRequestNumber)
        XCTAssertNil(run.workflowPath)
    }

    func testUnknownRawValuesFromANewerVersionDoNotFailTheCache() throws {
        let json = """
        {"id":"1","state":"waiting_for_approval","conclusion":"timed_out","rawStatus":"x","trigger":"merge_queue"}
        """
        let run = try JSONDecoder().decode(CodePipelineRun.self, from: Data(json.utf8))

        XCTAssertEqual(run.state, .queued)
        XCTAssertEqual(run.conclusion, .neutral)
        XCTAssertEqual(run.trigger, .other)
        let statuses = try JSONDecoder().decode([CodePipelineStatus].self, from: Data(#"["failed","blocked"]"#.utf8))
        XCTAssertEqual(statuses, [.failed, .neutral])
    }

    func testACacheOfRunsWithAnUnknownStateStillDecodes() throws {
        let run = try JSONDecoder().decode(CodePipelineRun.self, from: Data(legacyRun.utf8))
        let summary = CodeRepositorySummary(latestRun: run, openPullRequestCount: 1, loadedAt: Date(timeIntervalSince1970: 0))
        let cache = CodeRepositoryListCache(accountId: "a", repositories: [], summaries: ["github:o/r": summary],
                                            fetchedAt: Date(timeIntervalSince1970: 0))
        let text = String(decoding: try JSONEncoder().encode(cache), as: UTF8.self)
        XCTAssertTrue(text.contains(#""state":"completed""#))
        // A newer version stored a state this one doesn't know.
        let newer = Data(text.replacingOccurrences(of: #""state":"completed""#, with: #""state":"paused""#).utf8)

        let decoded = try JSONDecoder().decode(CodeRepositoryListCache.self, from: newer)

        XCTAssertEqual(decoded.summaries["github:o/r"]?.latestRun?.state, .queued)
        XCTAssertEqual(decoded.summaries["github:o/r"]?.openPullRequestCount, 1)
    }

    func testJobsRoundTripTheirHoldAndDecodeWithoutIt() throws {
        var waiting = job("a", stage: "Deploy", .queued, hold: .manualApproval)
        waiting.waitsFor = ["build"]
        waiting.isPlaceholder = true
        let decoded = try JSONDecoder().decode(CodePipelineJob.self, from: JSONEncoder().encode(waiting))
        XCTAssertEqual(decoded, waiting)

        let old = """
        {"id":"1","runId":"r","name":"Build","state":"queued","rawStatus":"pending","steps":[],"allowsFailure":false}
        """
        let legacy = try JSONDecoder().decode(CodePipelineJob.self, from: Data(old.utf8))
        XCTAssertNil(legacy.hold)
        XCTAssertNil(legacy.waitsFor)

        let future = old.replacingOccurrences(of: "\"steps\"", with: "\"hold\":\"scheduledLater\",\"steps\"")
        XCTAssertEqual(try JSONDecoder().decode(CodePipelineJob.self, from: Data(future.utf8)).hold, .previousStage)
    }
}
