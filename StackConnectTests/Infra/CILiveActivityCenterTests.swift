import XCTest
@testable import StackConnect

/// CI Live Activities (flag `ciLiveActivity`): when `CILiveActivityCenter`
/// starts, updates, finalizes and ends them, and what they show.
@MainActor
final class CILiveActivityCenterTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var activities: MockCILiveActivities!
    private var fetcher: MockCILiveRunFetcher!
    private var flags: FeatureFlags!
    private var finishedRuns: CILiveActivityFinishedRuns!
    private var isAppActive = true
    private var syncRequests = 0
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let account = CodeHostFixtures.account(.github, id: "gh")
    private let repository = CodeHostFixtures.repository(.github, path: "octo/app", id: "1")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        activities = MockCILiveActivities()
        fetcher = MockCILiveRunFetcher()
        flags = FeatureFlags.testing([.ciLiveActivity: true, .githubAccounts: true])
        let suite = "CILiveActivityCenterTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        finishedRuns = CILiveActivityFinishedRuns(defaults: defaults)
        isAppActive = true
        syncRequests = 0
        try await storage.save(account, id: account.id)
    }

    override func tearDown() async throws {
        storage = nil
        activities = nil
        fetcher = nil
        try await super.tearDown()
    }

    // MARK: - Fixtures

    private func makeCenter(resolveDelays: [TimeInterval] = []) -> CILiveActivityCenter {
        CILiveActivityCenter(
            activities: activities,
            featureFlags: flags,
            storage: storage,
            fetcher: fetcher,
            finishedRuns: finishedRuns,
            isAppActive: { [unowned self] in self.isAppActive },
            requestSync: { [unowned self] in self.syncRequests += 1 },
            lastSyncedAt: { nil },
            now: { [now] in now },
            resolveDelays: resolveDelays
        )
    }

    private func run(_ id: String, state: CodePipelineState = .running, conclusion: CodePipelineConclusion? = nil,
                     startedMinutesAgo: Double? = 3, finishedMinutesAgo: Double? = nil,
                     branch: String = "main", workflowId: String? = "wf", name: String = "CI") -> CodePipelineRun {
        CodePipelineRun(id: id, name: name, branch: branch, commitSHA: "abc", state: state, conclusion: conclusion,
                        rawStatus: state.rawValue,
                        startedAt: startedMinutesAgo.map { now.addingTimeInterval(-$0 * 60) },
                        finishedAt: finishedMinutesAgo.map { now.addingTimeInterval(-$0 * 60) },
                        webURL: nil, workflowId: workflowId, runNumber: "812")
    }

    private func progress(for run: CodePipelineRun) -> CodePipelineRunProgress {
        CodePipelineRunProgress(runId: run.id, segments: [
            .init(name: "Build", state: .succeeded),
            .init(name: "Test", state: .running, job: "Run UI tests"),
            .init(name: "Deploy", state: .waiting)
        ], isStages: true, fetchedAt: now)
    }

    @discardableResult
    private func storeSnapshot(_ runs: [CodePipelineRun], progress: [String: CodePipelineRunProgress]? = nil) async throws -> CodeHostRepositorySnapshot {
        let snapshot = CodeHostRepositorySnapshot(accountId: account.id, repository: repository, runs: runs, pullRequests: [], tags: [],
                                                  tagsFirstSeenAt: [:], fetchedAt: now, runProgress: progress)
        try await storage.save(snapshot, id: snapshot.storageId)
        return snapshot
    }

    private func key(_ runId: String) -> String {
        CIRunActivityAttributes.runKey(accountId: account.id, repositoryId: repository.id, runId: runId)
    }

    // MARK: - Flag

    func testFlagOffStartsNothing() async throws {
        flags = FeatureFlags.testing([.ciLiveActivity: false, .githubAccounts: true])
        let live = run("1")
        try await storeSnapshot([live], progress: ["1": progress(for: live)])

        await makeCenter().syncFinished(mode: .full)

        XCTAssertTrue(activities.started.isEmpty)
        XCTAssertTrue(activities.updates.isEmpty)
    }

    func testFlagOffIsTheDefault() {
        XCTAssertFalse(FeatureFlag.ciLiveActivity.defaultValue)
        XCTAssertEqual(FeatureFlag.ciLiveActivity.rawValue, "featureFlag.ciLiveActivity")
        XCTAssertEqual(FeatureFlag.ciLiveActivity.remoteConfigKey, "ci_live_activity_enabled")
    }

    func testFlagTurnedOffEndsEveryActivityAtOnce() async throws {
        try await storeSnapshot([run("1"), run("2", startedMinutesAgo: 1)])
        let center = makeCenter()
        await center.syncFinished(mode: .full)
        XCTAssertEqual(activities.handles.count, 2)

        flags.setEnabled(false, for: .ciLiveActivity)
        await center.applyFeatureFlag()

        XCTAssertTrue(activities.handles.isEmpty)
        XCTAssertEqual(Set(activities.endedImmediately), [key("1"), key("2")])
    }

    func testFlagTurnedOffBeforeASyncEndsTheActivitiesThen() async throws {
        try await storeSnapshot([run("1")])
        let center = makeCenter()
        await center.syncFinished(mode: .full)

        flags.setEnabled(false, for: .ciLiveActivity)
        await center.syncFinished(mode: .lightweight)

        XCTAssertEqual(activities.endedImmediately, [key("1")])
    }

    // MARK: - Starting from a sync

    func testForegroundSyncStartsARunningRunWithItsCurrentProgress() async throws {
        let live = run("1")
        try await storeSnapshot([live], progress: ["1": progress(for: live)])

        await makeCenter().syncFinished(mode: .full)

        XCTAssertEqual(activities.started.count, 1)
        let started = try XCTUnwrap(activities.started.first)
        XCTAssertEqual(started.attributes.runKey, key("1"))
        XCTAssertEqual(started.attributes.host, .github)
        XCTAssertEqual(started.attributes.repositoryName, "octo/app")
        XCTAssertEqual(started.attributes.workflowName, "CI")
        XCTAssertEqual(started.attributes.ref, "main")
        XCTAssertEqual(started.attributes.runNumber, "#812")
        XCTAssertEqual(DeepLink(url: started.attributes.deepLink),
                       .pipelineRun(accountId: account.id, repositoryId: repository.id, runId: "1"))
        XCTAssertEqual(DeepLinkSource(openedURL: started.attributes.deepLink), .widget)
        XCTAssertEqual(started.state.phase, .running)
        XCTAssertEqual(started.state.currentStep, "Run UI tests")
        XCTAssertEqual(started.state.stepIndex, 2)
        XCTAssertEqual(started.state.stepCount, 3)
        XCTAssertEqual(try XCTUnwrap(started.state.completedFraction), 1.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(started.staleDate, now.addingTimeInterval(CILiveActivityContent.staleInterval))
    }

    func testQueuedRunsStartToo() async throws {
        try await storeSnapshot([run("1", state: .queued, startedMinutesAgo: nil)])

        await makeCenter().syncFinished(mode: .full)

        XCTAssertEqual(activities.started.first?.state.phase, .queued)
    }

    func testFinishedRunsNeverStart() async throws {
        try await storeSnapshot([run("1", state: .completed, conclusion: .succeeded, startedMinutesAgo: 10, finishedMinutesAgo: 2)])

        await makeCenter().syncFinished(mode: .full)

        XCTAssertTrue(activities.started.isEmpty)
    }

    func testNoDuplicateActivityPerRun() async throws {
        try await storeSnapshot([run("1")])
        let center = makeCenter()

        await center.syncFinished(mode: .full)
        await center.syncFinished(mode: .full)

        XCTAssertEqual(activities.started.count, 1)
        XCTAssertEqual(activities.handles.count, 1)
        XCTAssertEqual(activities.updates.map(\.runKey), [key("1")])
    }

    func testForegroundSyncWithTheAppInTheBackgroundStartsNothing() async throws {
        try await storeSnapshot([run("1")])
        isAppActive = false

        await makeCenter().syncFinished(mode: .full)

        XCTAssertTrue(activities.started.isEmpty)
    }

    func testLiveActivitiesOffInSettingsStartNothing() async throws {
        try await storeSnapshot([run("1")])
        activities.areActivitiesEnabled = false

        await makeCenter().syncFinished(mode: .full)

        XCTAssertTrue(activities.started.isEmpty)
    }

    func testARefusedStartIsSurvived() async throws {
        try await storeSnapshot([run("1")])
        activities.startError = MockCILiveActivities.Refused()

        await makeCenter().syncFinished(mode: .full)

        XCTAssertTrue(activities.handles.isEmpty)
    }

    func testAccountsTheSyncSkipsAreIgnored() async throws {
        flags = FeatureFlags.testing([.ciLiveActivity: true, .githubAccounts: false])
        try await storeSnapshot([run("1")])

        await makeCenter().syncFinished(mode: .full)

        XCTAssertTrue(activities.started.isEmpty)
    }

    // MARK: - Background

    func testBackgroundSyncUpdatesButNeverStarts() async throws {
        try await storeSnapshot([run("1")])
        let center = makeCenter()
        await center.syncFinished(mode: .full)

        let moved = run("1")
        try await storeSnapshot([moved, run("2", startedMinutesAgo: 1)], progress: ["1": progress(for: moved)])
        await center.syncFinished(mode: .lightweight)

        XCTAssertEqual(activities.started.map(\.attributes.runKey), [key("1")])
        XCTAssertEqual(activities.updates.map(\.runKey), [key("1")])
        XCTAssertEqual(activities.updates.last?.state.currentStep, "Run UI tests")
        XCTAssertEqual(activities.updates.last?.staleDate, now.addingTimeInterval(CILiveActivityContent.staleInterval))
    }

    func testARunTheSyncDoesNotStoreIsReadById() async throws {
        activities.handles = [MockCILiveActivities.handle(for: CILiveRunCandidate(accountId: account.id, repository: repository, run: run("9")), now: now)]
        var finished = run("9", state: .completed, conclusion: .succeeded, startedMinutesAgo: 10, finishedMinutesAgo: 1)
        finished.name = "Release"
        fetcher.runsById["9"] = CILiveRunCandidate(accountId: account.id, repository: repository, run: finished)

        await makeCenter().syncFinished(mode: .lightweight)

        XCTAssertEqual(fetcher.runReads, ["9"])
        XCTAssertEqual(activities.updates.last?.state.phase, .succeeded)
    }

    // MARK: - Final states

    func testAFailedRunShowsItsFinalStateAndIsNotEnded() async throws {
        try await storeSnapshot([run("1")])
        let center = makeCenter()
        await center.syncFinished(mode: .full)

        try await storeSnapshot([run("1", state: .completed, conclusion: .failed, startedMinutesAgo: 10, finishedMinutesAgo: 1)])
        await center.syncFinished(mode: .lightweight)

        let final = try XCTUnwrap(activities.updates.last)
        XCTAssertEqual(final.state.phase, .failed)
        XCTAssertEqual(final.state.duration, 9 * 60)
        XCTAssertNil(final.staleDate)
        XCTAssertTrue(activities.endedImmediately.isEmpty)
        XCTAssertEqual(activities.handles.count, 1)
    }

    func testAFinalActivityIsNeverUpdatedOrRestarted() async throws {
        try await storeSnapshot([run("1")])
        let center = makeCenter()
        await center.syncFinished(mode: .full)
        try await storeSnapshot([run("1", state: .completed, conclusion: .succeeded, startedMinutesAgo: 10, finishedMinutesAgo: 1)])
        await center.syncFinished(mode: .full)
        let updatesAfterFinal = activities.updates.count

        // Still finished: no update. Dismissed, then seen live again (a
        // rerun from elsewhere): never started again.
        await center.syncFinished(mode: .full)
        XCTAssertEqual(activities.updates.count, updatesAfterFinal)
        activities.handles = []
        try await storeSnapshot([run("1")])
        await center.syncFinished(mode: .full)

        XCTAssertEqual(activities.started.count, 1)
        XCTAssertEqual(activities.updates.count, updatesAfterFinal)
    }

    func testCancelledAndNeutralRunsReadAsFinal() {
        let cancelled = CILiveRunCandidate(accountId: "a", repository: repository,
                                           run: run("1", state: .completed, conclusion: .cancelled, finishedMinutesAgo: 1))
        let neutral = CILiveRunCandidate(accountId: "a", repository: repository,
                                         run: run("2", state: .completed, conclusion: .neutral, finishedMinutesAgo: 1))
        XCTAssertEqual(CILiveActivityContent.state(for: cancelled, now: now).phase, .cancelled)
        XCTAssertEqual(CILiveActivityContent.state(for: neutral, now: now).phase, .finished)
        XCTAssertTrue(CILiveActivityContent.state(for: neutral, now: now).isFinal)
    }

    // MARK: - One activity per run, no app cap

    func testEveryLiveRunGetsItsOwnActivityRunningFirstNewestFirst() async throws {
        try await storeSnapshot([
            run("old", startedMinutesAgo: 30),
            run("new", startedMinutesAgo: 1),
            run("mid", startedMinutesAgo: 10),
            run("queued", state: .queued, startedMinutesAgo: nil),
            run("older", startedMinutesAgo: 40)
        ])

        await makeCenter().syncFinished(mode: .full)

        XCTAssertEqual(activities.started.map(\.attributes.runId), ["new", "mid", "old", "older", "queued"])
        XCTAssertEqual(Set(activities.handles.map(\.runKey)).count, 5)
        XCTAssertTrue(activities.endedImmediately.isEmpty)
    }

    func testRunsOfTheSameWorkflowAreNotCollapsed() async throws {
        try await storeSnapshot([run("1", startedMinutesAgo: 5), run("2", startedMinutesAgo: 2)])

        await makeCenter().syncFinished(mode: .full)

        XCTAssertEqual(Set(activities.started.map(\.attributes.runId)), ["1", "2"])
    }

    func testARefusedRequestDoesNotStopTheOthersAndIsRetriedNextSync() async throws {
        try await storeSnapshot([run("a", startedMinutesAgo: 3), run("b", startedMinutesAgo: 2), run("c", startedMinutesAgo: 1)])
        activities.refusedRunIds = ["b"]
        let center = makeCenter()

        await center.syncFinished(mode: .full)

        XCTAssertEqual(Set(activities.handles.map(\.attributes.runId)), ["a", "c"])
        XCTAssertFalse(finishedRuns.contains(key("b")))

        // A slot freed: the next foreground sync asks for "b" again.
        activities.refusedRunIds = []
        await center.syncFinished(mode: .full)

        XCTAssertEqual(Set(activities.handles.map(\.attributes.runId)), ["a", "b", "c"])
        XCTAssertEqual(activities.started.filter { $0.attributes.runId == "b" }.count, 1)
    }

    func testARunStartedFromTheAppEndsNoOtherActivity() async throws {
        try await storeSnapshot([run("a", startedMinutesAgo: 30), run("b", startedMinutesAgo: 20), run("c", startedMinutesAgo: 10)])
        let center = makeCenter()
        await center.syncFinished(mode: .full)

        let mine = run("mine", state: .queued, startedMinutesAgo: nil)
        center.ciRunStarted(accountId: account.id, repository: repository,
                            action: .dispatch(CodeWorkflow(id: "wf", name: "CI", inputs: []), ref: .branch("main"), inputs: [:]),
                            returnedRun: mine)
        await center.startTask?.value

        XCTAssertTrue(activities.endedImmediately.isEmpty)
        XCTAssertEqual(Set(activities.handles.map(\.attributes.runId)), ["a", "b", "c", "mine"])
    }

    // MARK: - Runs started from the app

    func testARestartWithoutARunFollowsTheSameRunAgain() async throws {
        let finished = run("1", state: .completed, conclusion: .failed, startedMinutesAgo: 10, finishedMinutesAgo: 1)
        finishedRuns.insert(key("1"))
        activities.handles = [MockCILiveActivities.handle(for: CILiveRunCandidate(accountId: account.id, repository: repository, run: finished), now: now)]
        let center = makeCenter()

        center.ciRunStarted(accountId: account.id, repository: repository, action: .restartFailed(finished), returnedRun: nil)
        await center.startTask?.value

        XCTAssertEqual(activities.endedImmediately, [key("1")])
        XCTAssertEqual(activities.started.first?.state.phase, .queued)
        XCTAssertFalse(finishedRuns.contains(key("1")))
    }

    func testCancelStartsNothing() async throws {
        let center = makeCenter()
        center.ciRunStarted(accountId: account.id, repository: repository, action: .cancel(run("1")), returnedRun: nil)
        await center.startTask?.value

        XCTAssertTrue(activities.started.isEmpty)
    }

    func testARunStartedFromTheAppWhileTheFlagIsOffStartsNothing() async throws {
        flags = FeatureFlags.testing([.ciLiveActivity: false, .githubAccounts: true])
        let center = makeCenter()
        center.ciRunStarted(accountId: account.id, repository: repository, action: .restartAll(run("1")), returnedRun: run("2"))
        await center.startTask?.value

        XCTAssertTrue(activities.started.isEmpty)
    }

    // MARK: - Dispatch without a run id

    func testADispatchIsResolvedOnTheNextFetch() async throws {
        let center = makeCenter()
        center.ciRunStarted(accountId: account.id, repository: repository,
                            action: .dispatch(CodeWorkflow(id: "wf", name: "CI", inputs: []), ref: .branch("release"), inputs: [:]),
                            returnedRun: nil)
        XCTAssertEqual(center.pendingDispatches.count, 1)
        XCTAssertTrue(activities.started.isEmpty)

        // Before the dispatch, another branch, another workflow: not it. The
        // earliest match after the dispatch is.
        let candidates = [
            run("before", startedMinutesAgo: 10, branch: "release"),
            run("otherBranch", startedMinutesAgo: 0, branch: "main"),
            run("otherWorkflow", startedMinutesAgo: 0, branch: "release", workflowId: "other"),
            run("later", startedMinutesAgo: -1, branch: "release"),
            run("mine", startedMinutesAgo: 0, branch: "release")
        ].map { CILiveRunCandidate(accountId: account.id, repository: repository, run: $0) }
        await center.reconcile(candidates: candidates, canStart: true)

        XCTAssertTrue(center.pendingDispatches.isEmpty)
        XCTAssertEqual(activities.started.first?.attributes.runId, "mine")
    }

    func testADispatchIsResolvedByATargetedReadWhileTheAppIsActive() async throws {
        fetcher.recent = (repository, [run("mine", state: .queued, startedMinutesAgo: nil, branch: "main")])
        let center = makeCenter(resolveDelays: [0])
        center.ciRunStarted(accountId: account.id, repository: repository,
                            action: .dispatch(CodeWorkflow(id: "wf", name: "CI", inputs: []), ref: .branch("main"), inputs: [:]),
                            returnedRun: nil)
        await center.resolutionTask?.value

        XCTAssertEqual(fetcher.recentReads, 1)
        XCTAssertEqual(activities.started.map(\.attributes.runId), ["mine"])
        XCTAssertTrue(center.pendingDispatches.isEmpty)
    }

    func testADispatchResolvedToAFinishedRunStartsNothing() async throws {
        let center = makeCenter()
        center.ciRunStarted(accountId: account.id, repository: repository,
                            action: .dispatch(CodeWorkflow(id: "wf", name: "CI", inputs: []), ref: .branch("main"), inputs: [:]),
                            returnedRun: nil)
        let done = CILiveRunCandidate(accountId: account.id, repository: repository,
                                      run: run("mine", state: .completed, conclusion: .succeeded, startedMinutesAgo: 0, finishedMinutesAgo: 0))
        await center.reconcile(candidates: [done], canStart: true)

        XCTAssertTrue(center.pendingDispatches.isEmpty)
        XCTAssertTrue(activities.started.isEmpty)
    }

    func testAGitLabDispatchMatchesByWorkflowName() {
        let pending = CILiveActivityCenter.PendingDispatch(accountId: account.id, repositoryId: repository.id, workflowId: "pipeline",
                                                           workflowName: "CI", ref: "main", dispatchedAt: now)
        let candidate = CILiveRunCandidate(accountId: account.id, repository: repository, run: run("1", startedMinutesAgo: 0, workflowId: nil))
        XCTAssertTrue(pending.matches(candidate))
    }

    // MARK: - Foreground

    func testReturningToTheForegroundAsksForASyncWhileOn() {
        let center = makeCenter()
        center.appWillEnterForeground()
        center.appWillEnterForeground()
        XCTAssertEqual(syncRequests, 1, "a second return moments later is throttled")

        flags.setEnabled(false, for: .ciLiveActivity)
        let off = makeCenter()
        off.appWillEnterForeground()
        XCTAssertEqual(syncRequests, 1)
    }

    // MARK: - Content

    func testTheExpectedEndIsTheMedianOfPreviousPassedRuns() {
        let history = [
            run("p1", state: .completed, conclusion: .succeeded, startedMinutesAgo: 100, finishedMinutesAgo: 90),
            run("p2", state: .completed, conclusion: .succeeded, startedMinutesAgo: 80, finishedMinutesAgo: 68),
            run("p3", state: .completed, conclusion: .succeeded, startedMinutesAgo: 60, finishedMinutesAgo: 46),
            run("f", state: .completed, conclusion: .failed, startedMinutesAgo: 40, finishedMinutesAgo: 39)
        ]
        let live = run("1", startedMinutesAgo: 3)
        XCTAssertEqual(CILiveActivityContent.expectedDuration(of: live, history: history), 12 * 60)

        let state = CILiveActivityContent.state(for: CILiveRunCandidate(accountId: "a", repository: repository, run: live, history: history), now: now)
        XCTAssertEqual(state.expectedEndAt, now.addingTimeInterval(9 * 60))
    }

    func testNoExpectedEndOncePastTheEstimateOrWithoutHistory() {
        let history = [run("p1", state: .completed, conclusion: .succeeded, startedMinutesAgo: 100, finishedMinutesAgo: 98)]
        let late = CILiveRunCandidate(accountId: "a", repository: repository, run: run("1", startedMinutesAgo: 5), history: history)
        XCTAssertNil(CILiveActivityContent.state(for: late, now: now).expectedEndAt)
        let alone = CILiveRunCandidate(accountId: "a", repository: repository, run: run("1"))
        XCTAssertNil(CILiveActivityContent.state(for: alone, now: now).expectedEndAt)
    }

    func testAwaitingApprovalReadsAsWaiting() {
        let live = run("1")
        let waiting = CodePipelineRunProgress(runId: "1", segments: [
            .init(name: "Build", state: .succeeded), .init(name: "Deploy", state: .manual)
        ], isStages: true, fetchedAt: now)
        let state = CILiveActivityContent.state(for: CILiveRunCandidate(accountId: "a", repository: repository, run: live, progress: waiting), now: now)
        XCTAssertEqual(state.phase, .waitingForApproval)
    }

    // MARK: - Stages (the Home widget's strip)

    private func gitLabProgress(_ states: [CodePipelineJobDisplayState], jobs: [String?] = [nil, "build_app", nil]) -> CodePipelineRunProgress {
        let names = ["setup", "build", "update_jira"]
        return CodePipelineRunProgress(runId: "1", segments: zip(names, zip(states, jobs)).map { name, pair in
            .init(name: name, state: pair.0, job: pair.1)
        }, isStages: true, fetchedAt: now)
    }

    func testStagesMatchTheHomeWidgetWithTheCurrentOneHighlighted() {
        let progress = gitLabProgress([.succeeded, .running, .waiting])
        let state = CILiveActivityContent.state(for: CILiveRunCandidate(accountId: "a", repository: repository, run: run("1"), progress: progress), now: now)

        XCTAssertEqual(state.knownStages, TodayRunPresentation.stages(progress))
        XCTAssertEqual(state.knownStages.map(\.title), ["setup", "build", "update_jira"])
        XCTAssertEqual(state.knownStages.map(\.tone), [.done, .running, .pending])
        XCTAssertEqual(state.knownStages.map(\.isHighlighted), [false, true, false])
        XCTAssertEqual(state.knownStages.map(\.isActive), [false, true, false])
        XCTAssertEqual(state.currentStage, "build")
        XCTAssertEqual(state.currentJob, "build_app")
        XCTAssertNotNil(state.stagesLabel)
        // The strip's segments are the Home's segments.
        XCTAssertEqual(StackStageStrip.segments(state.knownStages),
                       TodayRunPresentation.segments(run("1"), progress: progress))
    }

    func testAFailedStageIsRedAndCurrent() {
        let progress = gitLabProgress([.succeeded, .failed, .notRun], jobs: [nil, "build_app", nil])
        let state = CILiveActivityContent.state(for: CILiveRunCandidate(accountId: "a", repository: repository, run: run("1"), progress: progress), now: now)

        XCTAssertEqual(state.knownStages.map(\.tone), [.done, .failed, .pending])
        XCTAssertEqual(state.knownStages.map(\.isHighlighted), [false, true, false])
        XCTAssertEqual(state.knownStages[1].isActive, false)
        XCTAssertEqual(state.currentStage, "build")
    }

    func testWithoutStagesTheStateFallsBackToTheBar() {
        let state = CILiveActivityContent.state(for: CILiveRunCandidate(accountId: "a", repository: repository, run: run("1")), now: now)
        XCTAssertNil(state.stages)
        XCTAssertTrue(state.knownStages.isEmpty)
        XCTAssertNil(state.currentStage)
        XCTAssertNil(state.currentJob)
    }

    func testAFinalStateCarriesNoStages() {
        let progress = gitLabProgress([.succeeded, .running, .waiting])
        let done = run("1", state: .completed, conclusion: .succeeded, startedMinutesAgo: 10, finishedMinutesAgo: 1)
        let state = CILiveActivityContent.state(for: CILiveRunCandidate(accountId: "a", repository: repository, run: done, progress: progress), now: now)
        XCTAssertTrue(state.knownStages.isEmpty)
    }

    func testLongNamesAreShortenedAndStagesCapped() {
        let long = String(repeating: "x", count: 80)
        let segments = (0..<12).map { CodePipelineRunProgress.Segment(name: "\(long)\($0)", state: .waiting) }
        let progress = CodePipelineRunProgress(runId: "1", segments: segments, isStages: true, fetchedAt: now)
        let stages = CILiveActivityContent.stages(of: progress)

        XCTAssertEqual(stages.count, CILiveActivityContent.maxStages)
        XCTAssertTrue(stages.allSatisfy { ($0.title?.count ?? 0) <= CILiveActivityContent.maxNameLength })
        XCTAssertEqual(stages.first?.title?.last, "…")
    }

    func testAStateWithStagesStaysUnderTheActivityKitLimit() throws {
        let long = String(repeating: "y", count: 80)
        let segments = (0..<CodePipelineRunProgress.maxSegments).map {
            CodePipelineRunProgress.Segment(name: "\(long)\($0)", state: .running, job: long)
        }
        let progress = CodePipelineRunProgress(runId: "1", segments: segments, isStages: true, fetchedAt: now)
        let state = CILiveActivityContent.state(for: CILiveRunCandidate(accountId: "a", repository: repository, run: run("1"), progress: progress), now: now)
        XCTAssertLessThan(try JSONEncoder().encode(state).count, 4096)
    }

    func testAStateEncodedBeforeStagesExistedStillDecodes() throws {
        // What the previous build wrote: no stages, current stage, job or label.
        let json = #"{"phase":"running","currentStep":"build_app","stepIndex":2,"stepCount":3,"completedFraction":0.33,"startedAt":0,"updatedAt":10}"#
        let state = try JSONDecoder().decode(CIRunActivityAttributes.ContentState.self, from: Data(json.utf8))

        XCTAssertEqual(state.phase, .running)
        XCTAssertEqual(state.currentStep, "build_app")
        XCTAssertNil(state.stages)
        XCTAssertTrue(state.knownStages.isEmpty)
        XCTAssertNil(state.currentStage)
        XCTAssertNil(state.currentJob)
        XCTAssertNil(state.stagesLabel)
    }

    func testAStateWithStagesRoundTrips() throws {
        let progress = gitLabProgress([.succeeded, .running, .waiting])
        let state = CILiveActivityContent.state(for: CILiveRunCandidate(accountId: "a", repository: repository, run: run("1"), progress: progress), now: now)
        let decoded = try JSONDecoder().decode(CIRunActivityAttributes.ContentState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
    }

    // MARK: Widget row (title, trigger, footer, badge)

    private func triggeredRun() -> CodePipelineRun {
        var run = run("1", branch: "release/3.2", name: "Release")
        run.author = "avery"
        run.trigger = .push
        return run
    }

    func testAttributesCarryTheWidgetRowsTitleTriggerAndFooter() {
        let run = triggeredRun()
        let attributes = CILiveActivityContent.attributes(for: CILiveRunCandidate(accountId: "a", repository: repository, run: run))

        XCTAssertEqual(attributes.title, TodayRunPresentation.title(run, repository: repository))
        XCTAssertEqual(attributes.displayTitle, "Release #812")
        XCTAssertEqual(attributes.triggerLine, TodayRunPresentation.triggerLine(run, host: repository.host))
        XCTAssertEqual(attributes.repositoryShortName, "app")
        XCTAssertEqual(attributes.footerLine, "GitHub · app")
        XCTAssertEqual(attributes.host.brand, repository.host.brand)
    }

    func testARunWithoutTriggerOrBranchHasNoTriggerLine() {
        var run = run("1")
        run.branch = nil
        let attributes = CILiveActivityContent.attributes(for: CILiveRunCandidate(accountId: "a", repository: repository, run: run))
        XCTAssertNil(attributes.triggerLine)
    }

    func testTheBadgeMatchesTheAppsForEveryHost() {
        for host in CodeHostKind.allCases {
            XCTAssertEqual(host.brand.rawValue, host.rawValue)
            XCTAssertEqual(CIRunActivityAttributes.Host(rawValue: host.rawValue)?.brand, host.brand)
            XCTAssertEqual(host.badgeText, host.brand.badgeText)
            XCTAssertEqual(host.providerType.color, host.brand.color)
        }
    }

    func testAttributesEncodedBeforeTheWidgetRowStillDecode() throws {
        let attributes = CILiveActivityContent.attributes(for: CILiveRunCandidate(accountId: "a", repository: repository, run: triggeredRun()))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(attributes)) as? [String: Any])
        for key in ["title", "triggerLine", "repositoryShortName"] {
            object.removeValue(forKey: key)
        }
        let decoded = try JSONDecoder().decode(CIRunActivityAttributes.self, from: JSONSerialization.data(withJSONObject: object))

        XCTAssertNil(decoded.title)
        XCTAssertEqual(decoded.displayTitle, "Release")
        XCTAssertEqual(decoded.footerLine, "GitHub · octo/app")
    }

    func testLongTitlesAndTriggersAreShortened() {
        let long = String(repeating: "z", count: 300)
        var run = triggeredRun()
        run.name = long
        run.branch = long
        let attributes = CILiveActivityContent.attributes(for: CILiveRunCandidate(accountId: "a", repository: repository, run: run))
        XCTAssertEqual(attributes.title?.count, CILiveActivityContent.maxLineLength)
        XCTAssertEqual(attributes.triggerLine?.count, CILiveActivityContent.maxLineLength)
        XCTAssertEqual(attributes.title?.last, "…")
    }

    func testAttributesAndAStateWithStagesStayUnderTheActivityKitLimit() throws {
        let long = String(repeating: "y", count: 300)
        var run = triggeredRun()
        run.name = long
        run.branch = long
        run.author = long
        // A long but real-world Azure DevOps path (organization/project/repository).
        let longRepository = CodeHostFixtures.repository(.azureDevOps, path: "contoso-enterprise/white-label-mobile-platform/white-label-ios-application", id: "9")
        let segments = (0..<CodePipelineRunProgress.maxSegments).map {
            CodePipelineRunProgress.Segment(name: "\(long)\($0)", state: .running, job: long)
        }
        let progress = CodePipelineRunProgress(runId: "1", segments: segments, isStages: true, fetchedAt: now)
        let candidate = CILiveRunCandidate(accountId: "a", repository: longRepository, run: run, progress: progress)
        let attributes = try JSONEncoder().encode(CILiveActivityContent.attributes(for: candidate))
        let state = try JSONEncoder().encode(CILiveActivityContent.state(for: candidate, now: now))
        XCTAssertLessThan(attributes.count + state.count, 4096)
    }
}

// MARK: - Mocks

@MainActor
final class MockCILiveActivities: CILiveActivityControlling {

    struct Refused: Error {}

    struct Started {
        let attributes: CIRunActivityAttributes
        let state: CIRunActivityAttributes.ContentState
        let staleDate: Date?
    }

    struct Update {
        let runKey: String
        let state: CIRunActivityAttributes.ContentState
        let staleDate: Date?
    }

    var areActivitiesEnabled = true
    var handles: [CILiveActivityHandle] = []
    var startError: Error?
    /// Runs iOS refuses (its own limit reached).
    var refusedRunIds: Set<String> = []
    private(set) var started: [Started] = []
    private(set) var updates: [Update] = []
    private(set) var endedImmediately: [String] = []

    static func handle(for candidate: CILiveRunCandidate, now: Date) -> CILiveActivityHandle {
        CILiveActivityHandle(attributes: CILiveActivityContent.attributes(for: candidate),
                             state: CILiveActivityContent.state(for: candidate, now: now))
    }

    func current() -> [CILiveActivityHandle] { handles }

    func start(_ attributes: CIRunActivityAttributes, state: CIRunActivityAttributes.ContentState, staleDate: Date?) throws {
        if let startError { throw startError }
        if refusedRunIds.contains(attributes.runId) { throw Refused() }
        started.append(Started(attributes: attributes, state: state, staleDate: staleDate))
        handles.append(CILiveActivityHandle(attributes: attributes, state: state))
    }

    func update(runKey: String, state: CIRunActivityAttributes.ContentState, staleDate: Date?) async {
        updates.append(Update(runKey: runKey, state: state, staleDate: staleDate))
        if let index = handles.firstIndex(where: { $0.runKey == runKey }) {
            handles[index] = CILiveActivityHandle(attributes: handles[index].attributes, state: state)
        }
    }

    func endImmediately(runKey: String) async {
        endedImmediately.append(runKey)
        handles.removeAll { $0.runKey == runKey }
    }
}

@MainActor
final class MockCILiveRunFetcher: CILiveRunFetching {
    var recent: (repository: CodeRepository, runs: [CodePipelineRun])?
    var runsById: [String: CILiveRunCandidate] = [:]
    private(set) var recentReads = 0
    private(set) var runReads: [String] = []

    func recentRuns(accountId: String, repositoryId: String, since: Date) async -> (repository: CodeRepository, runs: [CodePipelineRun])? {
        recentReads += 1
        return recent
    }

    func run(id runId: String, accountId: String, repositoryId: String) async -> CILiveRunCandidate? {
        runReads.append(runId)
        return runsById[runId]
    }
}
