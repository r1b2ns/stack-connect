import XCTest
import StackProtocols
@testable import StackConnect

/// The CI write actions on the screens (plan `code-navigation.md`, phase 5):
/// the run detail's Restart Failed / Restart All / Cancel Run, the repository
/// home's Restart Failed and the Runs screen's run sheet; confirmation,
/// in-flight, the read-only token rules, success reloads and analytics, and
/// nothing at all with the flag OFF.
@MainActor
final class CodeCIActionsTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var browser: MockCodeHostBrowser!
    private var writer: MockCodeHostCIWriter!
    private var factory: MockCIProviderFactory!
    private var cache: CodeHostWriteAccessCache!

    private let account = CodeHostFixtures.account(.github, id: "gh-1")
    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        browser = MockCodeHostBrowser()
        writer = MockCodeHostCIWriter()
        factory = MockCIProviderFactory(provider: provider, browser: browser, writer: writer)
        cache = CodeHostWriteAccessCache(notificationCenter: NotificationCenter())
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        provider = nil
        browser = nil
        writer = nil
        factory = nil
        cache = nil
        try await super.tearDown()
    }

    private func runDetail(_ run: CodePipelineRun, repository: CodeRepository? = nil,
                           flags: FeatureFlags = CodeCIFixtures.writesOn) -> PipelineRunDetailViewModel {
        PipelineRunDetailViewModel(run: run, repository: repository ?? self.repository, account: account, keychain: keychain,
                                   analytics: analytics, providers: factory, featureFlags: flags, accessCache: cache)
    }

    /// Waits for the action started by `confirm()`.
    private func confirmAndWait(_ center: CodeCIActionCenter) async {
        center.confirm()
        await center.actionTask?.value
    }

    // MARK: - Flag OFF

    func testWithTheFlagOffNothingWrites() async {
        provider.jobsByRun["run-1"] = .success(CodeCIFixtures.uiTestsJobs)
        let sut = runDetail(CodeCIFixtures.run(), flags: CodeCIFixtures.writesOff)
        await sut.load()

        XCTAssertFalse(sut.ciActions.state.isEnabled, "No write button shows")
        sut.requestRestartFailed()
        sut.requestRestartAll()
        XCTAssertNil(sut.ciActions.state.confirmation)
        XCTAssertFalse(sut.ciActions.state.isShowingReadOnlySheet)
        XCTAssertEqual(writer.accessCalls, 0, "Not even probed")
        XCTAssertTrue(writer.calls.isEmpty)

        let flagsOnlyBrowsing = FeatureFlags.testing([.codeBrowsing: false, .codeHostCIWrites: true])
        XCTAssertFalse(runDetail(CodeCIFixtures.run(), flags: flagsOnlyBrowsing).ciActions.state.isEnabled,
                       "Writes need code browsing too")
    }

    func testRunsAndHomeHideTheirWriteButtonsWithTheFlagOff() {
        let runs = CodeRunsViewModel(repository: repository, account: account, keychain: keychain, analytics: analytics,
                                     providers: factory, featureFlags: CodeCIFixtures.writesOff, accessCache: cache)
        runs.requestRunWorkflow()
        XCTAssertFalse(runs.ciActions.state.isEnabled)
        XCTAssertFalse(runs.uiState.isShowingRunSheet)

        let home = CodeRepositoryHomeViewModel(repository: repository, account: account, storage: MockPersistentStorable(), keychain: keychain,
                                               analytics: analytics, providers: factory, featureFlags: CodeCIFixtures.writesOff, accessCache: cache)
        XCTAssertFalse(home.ciActions.state.isEnabled)
    }

    // MARK: - Run detail: availability and confirmations

    func testAFailedRunOffersRestartFailedAndAllWithCountsInTheConfirmation() async throws {
        provider.jobsByRun["run-1"] = .success(CodeCIFixtures.uiTestsJobs)
        let sut = runDetail(CodeCIFixtures.run())
        await sut.load()

        XCTAssertTrue(sut.ciActions.state.isEnabled)
        XCTAssertTrue(sut.uiState.canRestartFailed)
        XCTAssertTrue(sut.uiState.canRestartAll)
        XCTAssertFalse(sut.uiState.canCancel)
        XCTAssertEqual(writer.accessCalls, 1, "Write access probed once on load")

        sut.requestRestartFailed()
        let confirmation = try XCTUnwrap(sut.ciActions.state.confirmation)
        XCTAssertEqual(confirmation.kind, .restartFailed)
        XCTAssertEqual(confirmation.confirmTitle, CodeCIActionsCopy.restartJobsButton(2))
        XCTAssertTrue(confirmation.message.contains(CodeCIActionsCopy.failedJobsRunAgain(2)))
        XCTAssertTrue(confirmation.message.contains(CodeCIActionsCopy.thenStagesRun(["Deploy"])))
        XCTAssertTrue(confirmation.message.contains(CodeCIActionsCopy.passedJobsStay))
        XCTAssertTrue(writer.calls.isEmpty, "Nothing runs before the confirmation")

        sut.ciActions.cancelConfirmation()
        XCTAssertNil(sut.ciActions.state.confirmation)
        sut.requestRestartAll()
        XCTAssertEqual(sut.ciActions.state.confirmation?.message, CodeCIActionsCopy.everyJobRunsAgain("UI Tests #811", branch: "main"))
    }

    /// Regression (iOS 26): each write button anchors only its own
    /// confirmation (a popover pointing at the tapped button), so Restart
    /// Failed's must not show on Restart All or Cancel Run.
    func testEachConfirmationIsAnchoredToItsOwnButton() async throws {
        provider.jobsByRun["run-1"] = .success(CodeCIFixtures.uiTestsJobs)
        let sut = runDetail(CodeCIFixtures.run())
        await sut.load()
        let state = { sut.ciActions.state }
        XCTAssertFalse(state().isConfirming(.restartFailed))

        sut.requestRestartFailed()
        XCTAssertTrue(state().isConfirming(.restartFailed))
        XCTAssertFalse(state().isConfirming(.restartAll))
        XCTAssertFalse(state().isConfirming(.cancel))
        XCTAssertEqual(state().confirmation(for: .restartFailed), state().confirmation)
        XCTAssertNil(state().confirmation(for: .restartAll))

        sut.ciActions.cancelConfirmation()
        sut.requestRestartAll()
        XCTAssertTrue(state().isConfirming(.restartAll))
        XCTAssertFalse(state().isConfirming(.restartFailed))

        // Confirming clears it: the dialog's late `false` write is ignored.
        await confirmAndWait(sut.ciActions)
        XCTAssertFalse(state().isConfirming(.restartAll))
    }

    func testTheAnchoredDialogContentMatchesTheConfirmation() throws {
        let restart = CodeCIConfirmation(kind: .restartFailed, title: "T", message: "M", confirmTitle: "Restart")
        XCTAssertEqual(restart.stackConfirmation,
                       StackConfirmation(title: "T", message: "M", confirmTitle: "Restart", isDestructive: false,
                                         cancelTitle: CodeCIActionsCopy.cancel, confirmIdentifier: "codeCI.confirm"))
        let cancel = CodeCIConfirmation(kind: .cancel, title: "T", message: "M", confirmTitle: "Cancel Run")
        XCTAssertTrue(cancel.stackConfirmation.isDestructive)
        XCTAssertEqual(cancel.stackConfirmation.cancelTitle, CodeCIActionsCopy.keepRunning)
    }

    func testAzureRestartsFailedStages() async throws {
        let azure = CodeHostFixtures.repository(.azureDevOps, path: "org/Mobile/app", id: "az")
        provider.jobsByRun["run-1"] = .success(CodeCIFixtures.uiTestsJobs)
        let sut = runDetail(CodeCIFixtures.run(), repository: azure)
        await sut.load()

        sut.requestRestartFailed()

        let confirmation = try XCTUnwrap(sut.ciActions.state.confirmation)
        XCTAssertEqual(confirmation.title, CodeCIActionsCopy.restartFailedStagesTitle)
        XCTAssertEqual(confirmation.confirmTitle, CodeCIActionsCopy.restartStagesButton(1), "Both failed jobs are in the Test stage")
        XCTAssertTrue(confirmation.message.contains(CodeCIActionsCopy.passedStagesStay))
    }

    func testALiveRunOffersOnlyCancelWithADestructiveConfirmation() async throws {
        let live = CodeCIFixtures.run(state: .running, conclusion: nil)
        provider.runsById["run-1"] = .success(live)
        let sut = runDetail(live)
        await sut.load()

        XCTAssertFalse(sut.uiState.canRestartFailed)
        XCTAssertFalse(sut.uiState.canRestartAll)
        XCTAssertTrue(sut.uiState.canCancel)
        sut.requestCancel()
        let confirmation = try XCTUnwrap(sut.ciActions.state.confirmation)
        XCTAssertTrue(confirmation.isDestructive)
        XCTAssertEqual(confirmation.message, CodeCIActionsCopy.cancelMessage("UI Tests #811"))
    }

    // MARK: - Run detail: performing

    func testConfirmingRestartsReloadsTheRunAndResumesPolling() async {
        provider.jobsByRun["run-1"] = .success(CodeCIFixtures.uiTestsJobs)
        let sut = runDetail(CodeCIFixtures.run())
        await sut.load()
        let queued = CodeCIFixtures.run(state: .queued, conclusion: nil)
        provider.runsById["run-1"] = .success(queued)

        sut.requestRestartFailed()
        await confirmAndWait(sut.ciActions)

        XCTAssertEqual(writer.calls, ["restartFailed:run-1"])
        XCTAssertEqual(sut.uiState.run.status, .queued, "The finished run is read again")
        XCTAssertEqual(provider.runByIdCalls, ["run-1"])
        XCTAssertEqual(sut.uiState.pollRound, 1, "Polling starts again")
        XCTAssertEqual(sut.ciActions.state.toast?.text, CodeCIActionsCopy.restartingFailed("UI Tests #811"))
        XCTAssertFalse(sut.ciActions.state.isPerforming)
        let action = analytics.actions(of: .restartFailedJobs).first
        XCTAssertEqual(action?.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(action?.parameters[AnalyticsParameterKey.kind], .string("github"))
        XCTAssertEqual(action?.parameters[AnalyticsParameterKey.screenName], .string("pipeline_run_detail"))
    }

    func testRestartAllThatReturnsANewRunReplacesTheRun() async {
        let gitlab = CodeHostFixtures.repository(.gitlab, path: "north/app", id: "42")
        let fresh = CodeCIFixtures.run("run-2", number: "812", state: .queued, conclusion: nil)
        writer.restartAllResult = .success(fresh)
        provider.runsById["run-2"] = .success(fresh)
        provider.jobsByRun["run-2"] = .success([CodeCIFixtures.job("b", stage: "Build", nil, state: .queued, runId: "run-2")])
        let sut = runDetail(CodeCIFixtures.run(), repository: gitlab)
        await sut.load()

        sut.requestRestartAll()
        XCTAssertEqual(sut.ciActions.state.confirmation?.message, CodeCIActionsCopy.newRunStarts("UI Tests", branch: "main"))
        await confirmAndWait(sut.ciActions)

        XCTAssertEqual(sut.uiState.run.id, "run-2", "GitLab and Azure DevOps start a new run: shown in place")
        XCTAssertEqual(sut.uiState.jobs.map(\.id), ["b"])
        XCTAssertEqual(sut.ciActions.state.toast?.text, CodeCIActionsCopy.queued("UI Tests #812"))
    }

    func testButtonsAreDisabledWhileARequestIsInFlight() async throws {
        provider.jobsByRun["run-1"] = .success(CodeCIFixtures.uiTestsJobs)
        writer.holdsWrites = true
        let sut = runDetail(CodeCIFixtures.run())
        await sut.load()

        sut.requestRestartFailed()
        sut.ciActions.confirm()
        for _ in 0..<200 where writer.calls.isEmpty {
            await Task.yield()
        }
        XCTAssertTrue(sut.ciActions.state.isPerforming)
        sut.requestRestartAll()
        XCTAssertNil(sut.ciActions.state.confirmation, "A second action waits for the first")

        writer.release()
        await sut.ciActions.actionTask?.value
        XCTAssertFalse(sut.ciActions.state.isPerforming)
        XCTAssertEqual(writer.calls, ["restartFailed:run-1"])
    }

    func testAKnownReadOnlyTokenOpensTheSheetWithoutACall() async {
        writer.access = .readOnly
        provider.jobsByRun["run-1"] = .success(CodeCIFixtures.uiTestsJobs)
        let sut = runDetail(CodeCIFixtures.run())
        await sut.load()

        XCTAssertTrue(sut.ciActions.state.isEnabled, "The buttons stay visible")
        sut.requestRestartFailed()

        XCTAssertTrue(sut.ciActions.state.isShowingReadOnlySheet)
        XCTAssertNil(sut.ciActions.state.confirmation)
        XCTAssertTrue(writer.calls.isEmpty)
    }

    func testAMissingScopeOpensTheSheetAndIsRememberedForTheAccount() async {
        writer.restartFailedResult = .failure(.missingScope)
        provider.jobsByRun["run-1"] = .success(CodeCIFixtures.uiTestsJobs)
        let sut = runDetail(CodeCIFixtures.run())
        await sut.load()

        sut.requestRestartFailed()
        await confirmAndWait(sut.ciActions)

        XCTAssertTrue(sut.ciActions.state.isShowingReadOnlySheet)
        XCTAssertNil(sut.ciActions.state.errorMessage)
        XCTAssertEqual(cache.access(accountId: account.id, repositoryId: "another-repo"), .readOnly, "The whole account only reads now")
        let failure = analytics.actions(of: .restartFailedJobs).first
        XCTAssertEqual(failure?.parameters[AnalyticsParameterKey.result], .string("failure"))
        XCTAssertEqual(failure?.parameters[AnalyticsParameterKey.errorCategory], .string("forbidden"))

        // Another screen of the account: straight to the sheet.
        let other = runDetail(CodeCIFixtures.run("run-9"))
        await other.load()
        other.requestRestartAll()
        XCTAssertTrue(other.ciActions.state.isShowingReadOnlySheet)
        XCTAssertEqual(writer.calls, ["restartFailed:run-1"])
    }

    func testOtherErrorsShowAnAlertWithTheHostsMessage() async {
        writer.restartAllResult = .failure(.actionRejected)
        provider.jobsByRun["run-1"] = .success(CodeCIFixtures.uiTestsJobs)
        let sut = runDetail(CodeCIFixtures.run())
        await sut.load()

        sut.requestRestartAll()
        await confirmAndWait(sut.ciActions)

        XCTAssertEqual(sut.ciActions.state.errorMessage, CodeHostError.actionRejected.message(host: .github))
        XCTAssertFalse(sut.ciActions.state.isShowingReadOnlySheet)
        XCTAssertEqual(analytics.actions(of: .restartAllJobs).first?.parameters[AnalyticsParameterKey.errorCategory], .string("validation"))
        sut.ciActions.dismissError()
        XCTAssertNil(sut.ciActions.state.errorMessage)
    }

    func testUpdateTokenFromTheSheetOpensTheWizardThenProbesAgain() async {
        writer.access = .readOnly
        let sut = runDetail(CodeCIFixtures.run())
        await sut.load()
        sut.requestRestartAll()
        XCTAssertTrue(sut.ciActions.state.isShowingReadOnlySheet)

        sut.ciActions.closeReadOnlySheet(updateToken: true)
        XCTAssertFalse(sut.ciActions.state.isShowingTokenUpdate, "Only once the sheet is gone")
        // Regression: SwiftUI writes `false` through the sheet binding after
        // the button closed it; that must not cancel "Update Token".
        sut.ciActions.closeReadOnlySheet(updateToken: false)
        sut.ciActions.readOnlySheetDidDismiss()
        XCTAssertTrue(sut.ciActions.state.isShowingTokenUpdate)

        writer.access = .canWrite
        await sut.ciActions.tokenUpdateDidFinish()

        XCTAssertFalse(sut.ciActions.state.isShowingTokenUpdate)
        XCTAssertEqual(sut.ciActions.state.writeAccess, .canWrite)
        XCTAssertEqual(writer.accessCalls, 2)
        sut.requestRestartAll()
        XCTAssertNotNil(sut.ciActions.state.confirmation, "The person can retry")
    }

    func testNotNowClosesTheSheetWithoutTheWizard() async {
        writer.access = .readOnly
        let sut = runDetail(CodeCIFixtures.run())
        await sut.load()
        sut.requestRestartAll()

        sut.ciActions.closeReadOnlySheet(updateToken: false)
        sut.ciActions.readOnlySheetDidDismiss()

        XCTAssertFalse(sut.ciActions.state.isShowingReadOnlySheet)
        XCTAssertFalse(sut.ciActions.state.isShowingTokenUpdate)
    }

    func testTheCacheIsClearedWhenAccountsChange() {
        let center = NotificationCenter()
        let cache = CodeHostWriteAccessCache(notificationCenter: center)
        cache.markReadOnly(accountId: "a")
        cache.store(.canWrite, accountId: "b", repositoryId: "r")

        center.post(name: .accountsDidChange, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertNil(cache.access(accountId: "a", repositoryId: "r"))
        XCTAssertNil(cache.access(accountId: "b", repositoryId: "r"))
    }

    // MARK: - Repository home

    func testTheHomeOffersRestartFailedOnAFailedLatestRun() async throws {
        provider.runs[repository.id] = .success(CodeCIFixtures.run())
        let home = CodeRepositoryHomeViewModel(repository: repository, account: account, storage: MockPersistentStorable(), keychain: keychain,
                                               analytics: analytics, providers: factory, featureFlags: CodeCIFixtures.writesOn, accessCache: cache)
        await home.load()
        XCTAssertTrue(home.uiState.canRestartLatestRun)

        home.requestRestartFailed()
        XCTAssertEqual(home.ciActions.state.confirmation?.message, CodeCIActionsCopy.failedJobsOfRunAgain("UI Tests #811"))
        provider.runs[repository.id] = .success(CodeCIFixtures.run(state: .queued, conclusion: nil))
        await confirmAndWait(home.ciActions)

        XCTAssertEqual(writer.calls, ["restartFailed:run-1"])
        XCTAssertEqual(home.uiState.latestRun?.status, .queued, "The card reloads")
        XCTAssertFalse(home.uiState.canRestartLatestRun)
        XCTAssertEqual(analytics.actions(of: .restartFailedJobs).first?.parameters[AnalyticsParameterKey.screenName], .string("code_repository_home"))
    }

    func testThePassedLatestRunHasNoRestart() async {
        provider.runs[repository.id] = .success(CodeCIFixtures.run(conclusion: .succeeded))
        let home = CodeRepositoryHomeViewModel(repository: repository, account: account, storage: MockPersistentStorable(), keychain: keychain,
                                               analytics: analytics, providers: factory, featureFlags: CodeCIFixtures.writesOn, accessCache: cache)
        await home.load()

        XCTAssertFalse(home.uiState.canRestartLatestRun)
        home.requestRestartFailed()
        XCTAssertNil(home.ciActions.state.confirmation)
    }

    // MARK: - Runs: run sheet

    private func runs() -> CodeRunsViewModel {
        CodeRunsViewModel(repository: repository, account: account, scope: CodeRunsScope(branch: "deploy/qa"),
                          storage: MockPersistentStorable(), keychain: keychain, analytics: analytics, providers: factory,
                          featureFlags: CodeCIFixtures.writesOn, accessCache: cache)
    }

    func testRunOpensTheSheetOnTheScopesBranch() async {
        let sut = runs()
        await sut.load()

        sut.requestRunWorkflow()

        XCTAssertTrue(sut.uiState.isShowingRunSheet)
        XCTAssertEqual(sut.uiState.runRef, .branch("deploy/qa"))
    }

    func testRunWithAKnownReadOnlyTokenOpensTheReadOnlySheetInstead() async {
        writer.access = .readOnly
        let sut = runs()
        await sut.load()

        sut.requestRunWorkflow()

        XCTAssertFalse(sut.uiState.isShowingRunSheet)
        XCTAssertTrue(sut.ciActions.state.isShowingReadOnlySheet)
    }

    func testAStartedRunShowsAToastAndTopsTheList() async {
        let sut = runs()
        await sut.load()
        sut.requestRunWorkflow()
        let started = CodeCIFixtures.run("run-78", name: "Release TestFlight", number: "78", state: .queued, conclusion: nil, branch: "deploy/qa")

        await sut.runSheetFinished(.succeeded(started), workflow: CodeCIFixtures.workflow())

        XCTAssertFalse(sut.uiState.isShowingRunSheet)
        XCTAssertEqual(sut.ciActions.state.toast?.text, CodeCIActionsCopy.queued("Release TestFlight #78"))
        XCTAssertEqual(sut.uiState.runs.first?.id, "run-78", "Not listed yet: on top until it is")
        XCTAssertEqual(browser.runsCalls.count, 2, "The list is read again")
    }

    func testAStartedRunGitHubDidntReturnToastsTheWorkflowName() async {
        let sut = runs()
        await sut.load()

        await sut.runSheetFinished(.succeeded(nil), workflow: CodeCIFixtures.workflow())

        XCTAssertEqual(sut.ciActions.state.toast?.text, CodeCIActionsCopy.queued("Release TestFlight"))
    }

    func testARunSheetThatLearnedReadOnlyShowsThatSheetOnceItsGone() async {
        let sut = runs()
        await sut.load()
        sut.requestRunWorkflow()

        await sut.runSheetFinished(.needsWriteAccess, workflow: CodeCIFixtures.workflow())
        XCTAssertFalse(sut.ciActions.state.isShowingReadOnlySheet, "Not while the run sheet is still on screen")
        sut.runSheetDidDismiss()

        XCTAssertTrue(sut.ciActions.state.isShowingReadOnlySheet)
    }
}
