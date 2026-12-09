import XCTest
@testable import StackConnect

/// The run detail (plan `today.md` §8): jobs, the failing job selected with
/// its excerpt loaded on demand, a live run read again, errors and analytics.
@MainActor
final class PipelineRunDetailViewModelTests: XCTestCase {

    private var provider: MockCodeHostProvider!
    private var analytics: MockAnalyticsTracker!
    private var keychain: MockKeyStorable!
    private var pasteboard: MockCodePasteboard!

    private let account = CodeHostFixtures.account(.github, id: "code.1")
    private let repository = CodeHostFixtures.repository(.github, path: "octo/hello")

    override func setUp() async throws {
        provider = MockCodeHostProvider(host: .github)
        analytics = MockAnalyticsTracker()
        keychain = MockKeyStorable()
        pasteboard = MockCodePasteboard()
        CodeHostCredentials(host: .github, token: "ghp_test").save(accountId: account.id, keychain: keychain)
    }

    private func makeSUT(run: CodePipelineRun, pollInterval: Duration = .seconds(30),
                         copiedDuration: Duration = .seconds(1.5)) -> PipelineRunDetailViewModel {
        PipelineRunDetailViewModel(run: run, repository: repository, account: account, keychain: keychain,
                                   analytics: analytics, providers: MockCodeHostProviderFactory(provider: provider),
                                   pollInterval: pollInterval, pasteboard: pasteboard, copiedDuration: copiedDuration)
    }

    /// A run on `feature/very-long-branch` built from a full 40-character SHA.
    private func copyableRun(branch: String? = "feature/very-long-branch",
                             sha: String? = "abc1234def5678901234567890abcdef12345678") -> CodePipelineRun {
        var run = CodeHostFixtures.run(.failed)
        run.branch = branch
        run.commitSHA = sha
        return run
    }

    private func job(_ id: String, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed,
                     allowsFailure: Bool = false) -> CodePipelineJob {
        CodePipelineJob(id: id, runId: "run-1", name: "Job \(id)", state: state, conclusion: conclusion,
                        rawStatus: conclusion?.rawValue ?? state.rawValue,
                        steps: [CodePipelineStep(number: 1, name: "Step", state: .completed, conclusion: conclusion)],
                        allowsFailure: allowsFailure)
    }

    func testLoadSelectsTheFailingJobAndShowsItsExcerpt() async {
        provider.jobsByRun["run-1"] = .success([job("a", .succeeded), job("b", .failed, allowsFailure: true), job("c", .failed)])
        provider.excerpts["c"] = .success("error: boom")
        let sut = makeSUT(run: CodeHostFixtures.run(.failed))

        await sut.load()

        XCTAssertEqual(sut.uiState.jobs.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(sut.uiState.selectedJobId, "c", "the job that failed the run")
        XCTAssertEqual(sut.uiState.excerpt, .loaded("error: boom"))
        XCTAssertEqual(provider.excerptCalls, ["c"])
        XCTAssertTrue(provider.runByIdCalls.isEmpty, "a finished run isn't read again")
    }

    func testSelectingAPassedJobLoadsNoExcerptAndAFailedOneLoadsItOnce() async {
        provider.jobsByRun["run-1"] = .success([job("a", .succeeded), job("c", .failed)])
        provider.excerpts["c"] = .success("error: boom")
        let sut = makeSUT(run: CodeHostFixtures.run(.failed))
        await sut.load()

        sut.select(job("a", .succeeded))
        XCTAssertEqual(sut.uiState.selectedJobId, "a")
        XCTAssertEqual(sut.uiState.excerpt, .idle)

        sut.select(job("c", .failed))
        await sut.excerptTask?.value
        XCTAssertEqual(sut.uiState.excerpt, .loaded("error: boom"))
        XCTAssertEqual(provider.excerptCalls, ["c"], "kept in memory, not read again")
    }

    func testAJobWithoutLogSaysSo() async {
        provider.jobsByRun["run-1"] = .success([job("c", .failed)])
        provider.excerpts["c"] = .success(nil)
        let sut = makeSUT(run: CodeHostFixtures.run(.failed))

        await sut.load()

        XCTAssertEqual(sut.uiState.excerpt, .unavailable)
    }

    func testAnExcerptErrorShowsTheHostsMessage() async {
        provider.jobsByRun["run-1"] = .success([job("c", .failed)])
        provider.excerpts["c"] = .failure(.missingScope)
        let sut = makeSUT(run: CodeHostFixtures.run(.failed))

        await sut.load()

        XCTAssertEqual(sut.uiState.excerpt, .failed(CodeHostError.missingScope.message(host: .github)))
    }

    func testALiveRunIsReadAgainFirst() async {
        var finished = CodeHostFixtures.run(.failed)
        finished.title = "Bump"
        provider.runsById["run-1"] = .success(finished)
        let sut = makeSUT(run: CodeHostFixtures.run(nil, state: .running))

        await sut.load()

        XCTAssertEqual(provider.runByIdCalls, ["run-1"])
        XCTAssertEqual(sut.uiState.run.status, .failed)
        XCTAssertEqual(sut.uiState.run.title, "Bump")
    }

    func testJobsErrorKeepsTheHeader() async {
        provider.jobsByRun["run-1"] = .failure(.rateLimited(retryAfter: nil))
        let sut = makeSUT(run: CodeHostFixtures.run(.failed))

        await sut.load()

        XCTAssertEqual(sut.uiState.jobsError, CodeHostError.rateLimited(retryAfter: nil).message(host: .github))
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(sut.uiState.run.id, "run-1")
    }

    func testMissingCredentialsSayIt() async {
        let sut = PipelineRunDetailViewModel(run: CodeHostFixtures.run(.failed), repository: repository, account: account,
                                             keychain: MockKeyStorable(), analytics: analytics,
                                             providers: MockCodeHostProviderFactory(provider: provider))

        await sut.load()

        XCTAssertNotNil(sut.uiState.jobsError)
        XCTAssertTrue(provider.jobsCalls.isEmpty)
    }

    func testRefreshIsTrackedOnTheScreen() async {
        let sut = makeSUT(run: CodeHostFixtures.run(.failed))

        await sut.refresh()

        let event = analytics.actions(of: .refresh).first
        XCTAssertEqual(event?.parameters["screen_name"], .string("pipeline_run_detail"))
    }

    func testHeaderValues() {
        var run = CodeHostFixtures.run(.failed)
        run.commitSHA = "abcdef0123456789"
        run.startedAt = Date(timeIntervalSince1970: 1_000)
        run.finishedAt = Date(timeIntervalSince1970: 1_090)
        var state = PipelineRunDetailUiState(run: run, repository: repository, account: account)

        XCTAssertEqual(state.shortSHA, "abcdef0")
        XCTAssertEqual(state.duration(now: Date(timeIntervalSince1970: 5_000)), 90)
        XCTAssertEqual(state.webURL, run.webURL)

        state.run.state = .running
        state.run.finishedAt = nil
        XCTAssertEqual(state.duration(now: Date(timeIntervalSince1970: 1_030)), 30, "a live run counts to now")
    }

    // MARK: - Whole run (code navigation, phase 4)

    private func staged(_ id: String, _ stage: String, _ state: CodePipelineState, _ conclusion: CodePipelineConclusion? = nil,
                        hold: CodePipelineJobHold? = nil, waitsFor: [String]? = nil) -> CodePipelineJob {
        CodePipelineJob(id: id, runId: "run-1", name: id, stage: stage, state: state, conclusion: conclusion, rawStatus: "",
                        hold: hold, waitsFor: waitsFor)
    }

    func testAPassingRunOpensNoJobAndGroupsItsStages() async {
        provider.jobsByRun["run-1"] = .success([staged("build", "Build", .completed, .succeeded),
                                                staged("test", "Test", .completed, .succeeded)])
        let sut = makeSUT(run: CodeHostFixtures.run(.succeeded))

        await sut.load()

        XCTAssertNil(sut.uiState.selectedJobId, "nothing failed: every job shows its state, none is opened")
        XCTAssertEqual(sut.uiState.overview.stages.map(\.name), ["Build", "Test"])
        XCTAssertEqual(sut.uiState.overview.jobsSummary, .total(2))
    }

    func testJobsNotStartedSayWhatTheyWaitFor() async {
        let jobs = [
            staged("build", "Build", .completed, .succeeded),
            staged("unit", "Test", .running),
            staged("ui", "Test", .queued),
            staged("upload", "Deploy", .queued, hold: .previousStage),
            staged("promote", "Deploy", .queued, hold: .manualApproval),
            staged("notify", "Deploy", .queued, hold: .previousStage, waitsFor: ["upload", "promote"])
        ]
        provider.jobsByRun["run-1"] = .success(jobs)
        provider.runsById["run-1"] = .success(CodeHostFixtures.run(nil, state: .running))
        let sut = makeSUT(run: CodeHostFixtures.run(nil, state: .running))
        await sut.load()
        let state = sut.uiState

        XCTAssertNil(state.pendingNote(for: jobs[0]))
        XCTAssertNil(state.pendingNote(for: jobs[1]))
        XCTAssertEqual(state.pendingNote(for: jobs[2]), .runsAfter("Build"))
        XCTAssertEqual(state.pendingNote(for: jobs[3]), .runsAfter("Test"))
        XCTAssertEqual(state.pendingNote(for: jobs[4]), .awaitsApproval)
        XCTAssertEqual(state.pendingNote(for: jobs[5]), .runsAfter(["upload", "promote"].formatted(.list(type: .and))))
        XCTAssertEqual(state.state(of: jobs[3]), .waiting)
        XCTAssertEqual(PipelineRunDetailCopy.note(.runsAfter("Test")), "Hasn't started yet: runs after Test.")
    }

    func testAFailedRunsLaterStageDidNotRun() async {
        let jobs = [staged("test", "Test", .completed, .failed), staged("deploy", "Deploy", .completed, .skipped)]
        provider.jobsByRun["run-1"] = .success(jobs)
        provider.excerpts["test"] = .success("boom")
        let sut = makeSUT(run: CodeHostFixtures.run(.failed))

        await sut.load()

        XCTAssertEqual(sut.uiState.pendingNote(for: jobs[1]), .didNotRun)
        XCTAssertEqual(PipelineRunDetailCopy.summary(sut.uiState.overview), "Failed jobs: 1 of 2 · Deploy not run")
        sut.select(jobs[1])
        XCTAssertEqual(sut.uiState.excerpt, .idle, "a job that didn't run has no log")
        XCTAssertEqual(provider.excerptCalls, ["test"])
    }

    func testTappingTheOpenJobClosesItAndReloadsKeepIt() async {
        provider.jobsByRun["run-1"] = .success([job("a", .succeeded), job("c", .failed)])
        provider.excerpts["c"] = .success("boom")
        let sut = makeSUT(run: CodeHostFixtures.run(.failed))
        await sut.load()
        XCTAssertEqual(sut.uiState.selectedJobId, "c")

        sut.select(job("c", .failed))
        XCTAssertNil(sut.uiState.selectedJobId)
        XCTAssertEqual(sut.uiState.excerpt, .idle)

        await sut.refresh()
        XCTAssertNil(sut.uiState.selectedJobId, "a reload keeps the job closed")
    }

    func testALiveRunIsPolledUntilItEnds() async {
        provider.jobsByRun["run-1"] = .success([job("a", nil, state: .running)])
        provider.runsById["run-1"] = .success(CodeHostFixtures.run(nil, state: .running))
        let sut = makeSUT(run: CodeHostFixtures.run(nil, state: .running), pollInterval: .milliseconds(10))
        await sut.load()
        XCTAssertEqual(provider.runByIdCalls.count, 1)

        // The run ends before the next poll.
        provider.runsById["run-1"] = .success(CodeHostFixtures.run(.succeeded))
        provider.jobsByRun["run-1"] = .success([job("a", .succeeded)])

        await sut.pollWhileLive()

        XCTAssertEqual(provider.runByIdCalls.count, 2, "read again once, then the loop ends with the run")
        XCTAssertEqual(sut.uiState.run.status, .succeeded)
        XCTAssertEqual(sut.uiState.jobs.first?.status, .succeeded, "the jobs move with the run")
    }

    func testAFinishedRunIsNotPolled() async {
        let sut = makeSUT(run: CodeHostFixtures.run(.failed), pollInterval: .milliseconds(1))

        await sut.pollWhileLive()

        XCTAssertTrue(provider.jobsCalls.isEmpty)
    }

    // MARK: - Copy

    func testCopyBranchPutsTheBranchOnThePasteboardAndShowsCopiedForAMoment() async {
        let sut = makeSUT(run: copyableRun(), copiedDuration: .milliseconds(10))

        sut.copyBranch()

        XCTAssertEqual(pasteboard.copied, ["feature/very-long-branch"])
        XCTAssertTrue(sut.uiState.isBranchCopied)
        XCTAssertFalse(sut.uiState.isSHACopied, "each button has its own state")
        XCTAssertEqual(analytics.taps(of: .copyBranch).count, 1)
        XCTAssertEqual(analytics.taps(of: .copyBranch).first?.parameters[AnalyticsParameterKey.screenName],
                       .string(AnalyticsScreen.pipelineRunDetail.rawValue))

        await sut.branchCopiedResetTask?.value

        XCTAssertFalse(sut.uiState.isBranchCopied)
    }

    func testCopySHAPutsTheFullSHAOnThePasteboardAndShowsCopiedForAMoment() async {
        let sut = makeSUT(run: copyableRun(), copiedDuration: .milliseconds(10))
        XCTAssertEqual(sut.uiState.shortSHA, "abc1234", "the button shows the short SHA")

        sut.copySHA()

        XCTAssertEqual(pasteboard.copied, ["abc1234def5678901234567890abcdef12345678"], "the full SHA is copied")
        XCTAssertTrue(sut.uiState.isSHACopied)
        XCTAssertFalse(sut.uiState.isBranchCopied, "each button has its own state")
        XCTAssertEqual(analytics.taps(of: .copySha).count, 1)
        XCTAssertEqual(analytics.taps(of: .copySha).first?.parameters[AnalyticsParameterKey.screenName],
                       .string(AnalyticsScreen.pipelineRunDetail.rawValue))

        await sut.shaCopiedResetTask?.value

        XCTAssertFalse(sut.uiState.isSHACopied)
    }

    func testCopyingAgainRestartsTheCopiedTime() async {
        let sut = makeSUT(run: copyableRun(), copiedDuration: .seconds(60))
        sut.copySHA()
        let first = sut.shaCopiedResetTask

        sut.copySHA()
        await first?.value

        XCTAssertTrue(sut.uiState.isSHACopied, "the first reset was cancelled")
        XCTAssertEqual(pasteboard.copied.count, 2)
    }

    func testARunWithoutBranchOrSHACopiesNothing() {
        let sut = makeSUT(run: copyableRun(branch: nil, sha: nil))

        sut.copyBranch()
        sut.copySHA()

        XCTAssertTrue(pasteboard.copied.isEmpty)
        XCTAssertFalse(sut.uiState.isBranchCopied)
        XCTAssertFalse(sut.uiState.isSHACopied)
        XCTAssertNil(sut.branchCopiedResetTask)
        XCTAssertNil(sut.shaCopiedResetTask)
        XCTAssertTrue(analytics.taps(of: .copyBranch).isEmpty)
        XCTAssertTrue(analytics.taps(of: .copySha).isEmpty)
    }

    func testAnEmptyBranchOrSHACopiesNothing() {
        let sut = makeSUT(run: copyableRun(branch: "", sha: ""))

        sut.copyBranch()
        sut.copySHA()

        XCTAssertTrue(pasteboard.copied.isEmpty)
        XCTAssertFalse(sut.uiState.isBranchCopied)
        XCTAssertFalse(sut.uiState.isSHACopied)
    }
}
