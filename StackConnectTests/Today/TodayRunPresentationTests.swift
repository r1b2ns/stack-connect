import SwiftUI
import XCTest
@testable import StackConnect

/// Today's live run card (plan `today.md` §7): the compact stages the sync
/// stores (`CodePipelineRunProgress`) and how the card reads them
/// (`TodayRunPresentation`): title, state, strip, status line, trigger
/// wording, fallbacks; and the delivery card's store-only wording. Run with
/// `-testLanguage en -testRegion US`.
final class TodayRunPresentationTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let repository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/ios", id: "ios")

    private func makeRun(name: String? = "ios-release", number: String? = "20261209.3", state: CodePipelineState = .running,
                     trigger: CodePipelineTrigger? = .push, author: String? = "Rubens Machion",
                     branch: String? = "deploy/qa/contoso", startedSecondsAgo: Double = 655) -> CodePipelineRun {
        CodePipelineRun(id: "r1", name: name, branch: branch, commitSHA: "abc", state: state, conclusion: nil, rawStatus: state.rawValue,
                        startedAt: now.addingTimeInterval(-startedSecondsAgo), finishedAt: nil, webURL: nil,
                        author: author, runNumber: number, trigger: trigger)
    }

    private func job(_ id: String, _ name: String, stage: String? = nil, state: CodePipelineState,
                     conclusion: CodePipelineConclusion? = nil, hold: CodePipelineJobHold? = nil) -> CodePipelineJob {
        CodePipelineJob(id: id, runId: "r1", name: name, stage: stage, state: state, conclusion: conclusion, rawStatus: state.rawValue,
                        startedAt: nil, finishedAt: nil, webURL: nil, hold: hold)
    }

    /// Azure DevOps "ios": Build ✓, Test ● (Run UI tests), Deploy ○.
    private var azureJobs: [CodePipelineJob] {
        [job("b", "Build", stage: "Build", state: .completed, conclusion: .succeeded),
         job("t1", "Unit tests", stage: "Test", state: .completed, conclusion: .succeeded),
         job("t2", "Run UI tests", stage: "Test", state: .running),
         job("d", "Archive and upload", stage: "Deploy", state: .queued, hold: .previousStage)]
    }

    /// GitHub: flat jobs, no stages.
    private var githubJobs: [CodePipelineJob] {
        [job("b", "Build", state: .completed, conclusion: .succeeded),
         job("a", "Archive and upload", state: .running)]
    }

    // MARK: - Progress (what the sync stores)

    func testStagesComeFromTheRunDetailGrouping() {
        let progress = CodePipelineRunProgress(run: makeRun(), jobs: azureJobs, fetchedAt: now)

        XCTAssertTrue(progress.isStages)
        XCTAssertEqual(progress.segments.map(\.name), ["Build", "Test", "Deploy"])
        XCTAssertEqual(progress.segments.map(\.state), [.succeeded, .running, .waiting])
        XCTAssertEqual(progress.segments[1].job, "Run UI tests", "the job running in the stage")
        XCTAssertEqual(progress.currentIndex, 1)
        XCTAssertFalse(progress.isAwaitingApproval)
    }

    func testAHostWithoutStagesGivesItsJobs() {
        let progress = CodePipelineRunProgress(run: makeRun(), jobs: githubJobs, fetchedAt: now)

        XCTAssertFalse(progress.isStages)
        XCTAssertEqual(progress.segments.map(\.name), ["Build", "Archive and upload"])
        XCTAssertEqual(progress.currentIndex, 1)
        XCTAssertNil(progress.segments[1].job, "a job segment names itself")
    }

    func testManyJobsFoldIntoAPlusNSegment() throws {
        var jobs = (1...5).map { job("j\($0)", "Lint \($0)", state: .completed, conclusion: .succeeded) }
        jobs += [job("j6", "Test iOS 17", state: .completed, conclusion: .succeeded),
                 job("j7", "Test iOS 18", state: .running),
                 job("j8", "Test iOS 26", state: .queued)]

        let progress = CodePipelineRunProgress(run: makeRun(), jobs: jobs, fetchedAt: now)

        XCTAssertEqual(progress.segments.count, CodePipelineRunProgress.maxSegments)
        let tail = try XCTUnwrap(progress.segments.last)
        XCTAssertNil(tail.name)
        XCTAssertEqual(tail.foldedCount, 3)
        XCTAssertEqual(tail.state, .running, "the folded tail sums up its jobs")
        XCTAssertEqual(tail.job, "Test iOS 18")
        XCTAssertEqual(progress.currentIndex, 5)
        XCTAssertEqual(TodayRunPresentation.segmentTitle(progress.segments[5]), "+3")
    }

    func testAStageWaitingForApprovalIsAwaitingApproval() {
        let jobs = [job("b", "Build", stage: "Build", state: .completed, conclusion: .succeeded),
                    job("p", "Production", stage: "Deploy", state: .queued, hold: .manualApproval)]
        let progress = CodePipelineRunProgress(run: makeRun(), jobs: jobs, fetchedAt: now)

        XCTAssertTrue(progress.isAwaitingApproval)
        XCTAssertEqual(TodayRunPresentation.phase(makeRun(), progress: progress), .awaitingApproval)
        XCTAssertEqual(TodayRunPresentation.stateTitle(.awaitingApproval), "Waiting for approval")
    }

    func testTheLiveRunCardCarriesItsStoredStages() {
        let live = makeRun()
        var done = makeRun().with(id: "r0")
        done.state = .completed
        done.conclusion = .succeeded
        done.finishedAt = now
        var snapshot = CodeHostRepositorySnapshot(accountId: "az", repository: repository, runs: [live, done], pullRequests: [], tags: [],
                                                  tagsFirstSeenAt: [:], fetchedAt: now)
        snapshot.runProgress = ["r1": CodePipelineRunProgress(run: live, jobs: azureJobs, fetchedAt: now),
                                "r0": CodePipelineRunProgress(run: done, jobs: azureJobs, fetchedAt: now)]

        let cards = CodeHostTodayProvider.runCards(snapshot: snapshot, now: now)

        let items = cards.compactMap { card -> TodayPipelineRun? in
            if case .pipelineRun(let item) = card.content { return item }
            return nil
        }
        XCTAssertEqual(items.first { $0.run.id == "r1" }?.progress?.segments.map(\.name), ["Build", "Test", "Deploy"])
        XCTAssertEqual(cards.first { $0.section == .live }?.content.analyticsKind, "pipeline_running")
        let finished = items.first { $0.run.id == "r0" }
        XCTAssertNotNil(finished)
        XCTAssertNil(finished?.progress, "a finished run has no live stages")
    }

    // MARK: - Title and state

    func testTheTitleIsTheWorkflowAndItsNumber() {
        XCTAssertEqual(TodayRunPresentation.title(makeRun(), repository: repository), "ios-release #20261209.3")
        XCTAssertEqual(TodayRunPresentation.title(makeRun(number: nil), repository: repository), "ios-release", "the workflow alone")
        XCTAssertEqual(TodayRunPresentation.title(makeRun(name: nil), repository: repository), "ios", "the repository without a workflow")
        XCTAssertEqual(TodayRunPresentation.title(makeRun(name: "  "), repository: repository), "ios")
    }

    func testTheStateLabel() {
        XCTAssertEqual(TodayRunPresentation.phase(makeRun(state: .queued), progress: nil), .queued)
        XCTAssertEqual(TodayRunPresentation.stateTitle(.queued), "Queued")
        XCTAssertEqual(TodayRunPresentation.phase(makeRun(), progress: nil), .running)
        XCTAssertEqual(TodayRunPresentation.stateTitle(.running), "Running")
    }

    // MARK: - Strip

    func testTheStripColoursTheStagesAndHighlightsTheCurrentOne() {
        let progress = CodePipelineRunProgress(run: makeRun(), jobs: azureJobs, fetchedAt: now)

        let segments = TodayRunPresentation.segments(makeRun(), progress: progress)

        XCTAssertEqual(segments.map(\.title), ["Build", "Test", "Deploy"])
        XCTAssertEqual(segments.map(\.color), [.green, .blue, Color(.systemFill)], "done green, current blue, not started grey")
        XCTAssertEqual(segments.map(\.isHighlighted), [false, true, false])
        XCTAssertEqual(segments.map(\.isActive), [false, true, false])
        XCTAssertEqual(TodayRunPresentation.stripLabel(makeRun(), progress: progress), "Test, stage 2 of 3")
    }

    func testAFailedStageIsRed() {
        XCTAssertEqual(TodayRunPresentation.color(.failed), .red)
        XCTAssertEqual(TodayRunPresentation.color(.manual), .orange)
        XCTAssertEqual(TodayRunPresentation.color(.notRun), Color(.systemFill))
    }

    func testJobsReadAsJobs() {
        let progress = CodePipelineRunProgress(run: makeRun(), jobs: githubJobs, fetchedAt: now)

        XCTAssertEqual(TodayRunPresentation.stripLabel(makeRun(), progress: progress), "Archive and upload, job 2 of 2")
    }

    func testUnknownStagesGiveOneIndeterminateSegment() {
        let segments = TodayRunPresentation.segments(makeRun(), progress: nil)

        XCTAssertEqual(segments.count, 1)
        XCTAssertNil(segments.first?.title)
        XCTAssertEqual(segments.first?.isActive, true)
        XCTAssertEqual(TodayRunPresentation.stripLabel(makeRun(), progress: nil), "Running")
        let empty = CodePipelineRunProgress(runId: "r1", segments: [], isStages: false, fetchedAt: now)
        XCTAssertEqual(TodayRunPresentation.segments(makeRun(state: .queued), progress: empty).map(\.color), [.gray])
        XCTAssertEqual(TodayRunPresentation.stripLabel(makeRun(state: .queued), progress: empty), "Queued")
    }

    // MARK: - Status line and trigger

    func testTheStatusLineNamesTheStageTheJobAndTheTime() {
        let stages = CodePipelineRunProgress(run: makeRun(), jobs: azureJobs, fetchedAt: now)
        XCTAssertEqual(TodayRunPresentation.statusLine(makeRun(), progress: stages, now: now), "Test · Run UI tests · 10:55")

        let jobs = CodePipelineRunProgress(run: makeRun(), jobs: githubJobs, fetchedAt: now)
        XCTAssertEqual(TodayRunPresentation.statusLine(makeRun(startedSecondsAgo: 200), progress: jobs, now: now), "Archive and upload · 3:20")

        XCTAssertEqual(TodayRunPresentation.statusLine(makeRun(startedSecondsAgo: 3725), progress: nil, now: now), "1:02:05 elapsed",
                       "no stages known")
    }

    func testTheTriggerWordingIsGeneric() {
        XCTAssertEqual(TodayRunPresentation.triggerLine(makeRun(), host: .azureDevOps), "push by Rubens Machion on deploy/qa/contoso")
        XCTAssertEqual(TodayRunPresentation.triggerLine(makeRun(trigger: .manual, author: "avery", branch: "main"), host: .azureDevOps), "manual by avery on main")
        XCTAssertEqual(TodayRunPresentation.triggerLine(makeRun(trigger: .schedule, branch: "main"), host: .azureDevOps), "scheduled on main")
        var pull = makeRun(trigger: .pullRequest, author: "avery", branch: "feature/maps")
        pull.pullRequestNumber = 12
        XCTAssertEqual(TodayRunPresentation.triggerLine(pull, host: .azureDevOps), "PR #12 by avery on feature/maps")
        XCTAssertEqual(TodayRunPresentation.triggerLine(makeRun(trigger: nil, author: "avery"), host: .azureDevOps), "by avery on deploy/qa/contoso")
        XCTAssertEqual(TodayRunPresentation.triggerLine(makeRun(trigger: nil, author: nil), host: .azureDevOps), "deploy/qa/contoso", "the branch alone")
        XCTAssertEqual(TodayRunPresentation.triggerLine(makeRun(branch: nil), host: .azureDevOps), "push by Rubens Machion")
        XCTAssertNil(TodayRunPresentation.triggerLine(makeRun(trigger: nil, author: nil, branch: nil), host: .azureDevOps))
    }

    /// Regression: GitLab runs read "PR #12" instead of the host's own "!12".
    func testTheTriggerUsesTheHostsMergeRequestForm() {
        var pull = makeRun(trigger: .pullRequest, author: "avery", branch: "feature/maps")
        pull.pullRequestNumber = 12
        XCTAssertEqual(TodayRunPresentation.triggerLine(pull, host: .gitlab), "!12 by avery on feature/maps")
        XCTAssertEqual(TodayRunPresentation.triggerLine(pull, host: .github), "PR #12 by avery on feature/maps")
        XCTAssertEqual(TodayRunPresentation.triggerLine(pull, host: .azureDevOps), "PR #12 by avery on feature/maps")
    }

    // MARK: - Delivery (store part only)

    private func delivery(_ state: DeliveryState, runStatus: CodePipelineConclusion? = .succeeded, buildState: DeliveryStoreBuild.State = .ready) -> Delivery {
        var deliveryRun = makeRun(name: "Deploy QA", number: "8123")
        if let runStatus {
            deliveryRun.state = .completed
            deliveryRun.conclusion = runStatus
        }
        let app = DeliveryApp(store: .testFlight, accountId: "asc", appId: "a2", name: "Amperia QA", iconUrl: "https://example.com/icon.png")
        let build = DeliveryStoreBuild(id: "b", appKey: app.key, version: "3.6.0", buildNumber: "2041", earliest: now, latest: now, state: buildState)
        let targets = state == .running || state == .waitingForStore || runStatus == .failed ? [] : [DeliveryTarget(app: app, build: build)]
        return Delivery(id: "d", accountId: "az", repository: repository, run: deliveryRun, apps: [app], link: .strongMatch,
                        targets: targets, state: state, stages: [], endedAt: nil)
    }

    func testTheStorePartReadsAsTheStore() {
        XCTAssertEqual(TodayDeliveryPresentation.title(delivery(.processing, buildState: .processing)),
                       "Amperia QA 3.6.0 (2041) processing in TestFlight")
        XCTAssertEqual(TodayDeliveryPresentation.title(delivery(.ready)), "Amperia QA 3.6.0 (2041) ready in TestFlight")
        XCTAssertEqual(TodayDeliveryPresentation.title(delivery(.failed, buildState: .failed)), "Amperia QA 3.6.0 (2041) delivery failed",
                       "store processing failed")
        XCTAssertEqual(TodayDeliveryPresentation.leading(delivery(.ready)), .appIcon(URL(string: "https://example.com/icon.png")))
    }

    func testBeforeTheStoreThereIsNoStoreWording() {
        for state in [DeliveryState.running, .waitingForStore] {
            let title = TodayDeliveryPresentation.title(delivery(state, runStatus: state == .running ? nil : .succeeded))
            XCTAssertEqual(title, "Deploy QA #8123")
            XCTAssertFalse(title.contains("on its way"))
        }
        let failed = delivery(.failed, runStatus: .failed)
        XCTAssertEqual(TodayDeliveryPresentation.title(failed), "Deploy QA #8123 failed", "a failed CI run, no 'delivery failed'")
        XCTAssertEqual(TodayDeliveryPresentation.leading(failed), .codeHost(.azureDevOps))
    }

    func testTheDeliveryStatusLineUsesTheGenericTrigger() {
        var ready = delivery(.ready)
        ready.endedAt = now
        XCTAssertTrue(TodayDeliveryPresentation.statusLine(ready, now: now).hasSuffix(" · push by Rubens Machion on deploy/qa/contoso"),
                      TodayDeliveryPresentation.statusLine(ready, now: now))
    }
}
