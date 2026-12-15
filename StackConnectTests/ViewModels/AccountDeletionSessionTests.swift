import XCTest
import StackProtocols
@testable import StackConnect

/// The account deletion screen's session: the steps it shows, the end
/// states (done, done with a warning, failed + Try Again / Close), Delete All
/// Accounts sequencing, the minimum display time, device effects and
/// analytics.
@MainActor
final class AccountDeletionSessionTests: XCTestCase {

    private var analytics: MockAnalyticsTracker!
    private var system: MockAccountDeletionSystem!
    private var clock: MockDeletionClock!

    override func setUp() async throws {
        try await super.setUp()
        analytics = MockAnalyticsTracker()
        system = MockAccountDeletionSystem()
        clock = MockDeletionClock()
    }

    override func tearDown() async throws {
        analytics = nil
        system = nil
        clock = nil
        try await super.tearDown()
    }

    private func makeSUT(minimumDisplay: TimeInterval = 0) -> AccountDeletionSession {
        AccountDeletionTestSupport.makeSession(analytics: analytics, system: system, clock: clock, minimumDisplay: minimumDisplay)
    }

    private let github = AccountModel(name: "acme-mobile", providerType: .github)

    private let githubPlan = AccountDeletionPlan(
        steps: [.preparing, .removingItems, .clearingCache, .unlinkingProjects, .turningOffPush, .removingAccount, .deletingCredentials],
        itemCount: 38, pushTargetCount: 3
    )

    /// A cascade that walks `plan` and returns `result`, checking `probe`
    /// after each step.
    private func scriptedCascade(
        plan: AccountDeletionPlan,
        result: AccountDeletionResult = AccountDeletionResult(credentialsDeleted: true),
        failAt: AccountDeletionStep? = nil,
        warnAt: AccountDeletionStep? = nil,
        probe: ((AccountDeletionStep) -> Void)? = nil
    ) -> AccountDeletionCascade {
        { progress in
            progress?(.step(.preparing, .active))
            if failAt == .preparing {
                progress?(.step(.preparing, .failed))
                throw TestError.failed
            }
            progress?(.planned(plan))
            progress?(.step(.preparing, .done))
            probe?(.preparing)
            for step in plan.steps.dropFirst() {
                progress?(.step(step, .active))
                probe?(step)
                if step == failAt {
                    progress?(.step(step, .failed))
                    throw TestError.failed
                }
                progress?(.step(step, step == warnAt ? .warning : .done))
            }
            return result
        }
    }

    private enum TestError: Error {
        case failed
    }

    // MARK: - Steps

    func testShowsTheProviderStepsWithTheirStatesWhileRunning() async {
        let sut = makeSUT()
        var snapshot: AccountDeletionUiState?

        _ = await sut.deleteAccount(github, cascade: scriptedCascade(plan: githubPlan) { step in
            if step == .clearingCache { snapshot = sut.uiState }
        })

        let running = try? XCTUnwrap(snapshot)
        XCTAssertEqual(running?.isPresented, true)
        XCTAssertEqual(running?.phase, .running)
        XCTAssertEqual(running?.header.title, AccountDeletionCopy.deletingTitle("acme-mobile"))
        XCTAssertEqual(running?.header.subtitle, ProviderType.github.displayName)
        XCTAssertEqual(running?.steps.map(\.id), githubPlan.steps.map(\.rawValue))
        XCTAssertEqual(running?.steps.map(\.state), [.done, .done, .active, .pending, .pending, .pending, .pending])
        XCTAssertEqual(running?.stepNumber, 3)
        XCTAssertEqual(running?.stepCount, 7)
        XCTAssertEqual(running?.stepCounterText, AccountDeletionCopy.stepCounter(3, of: 7))
        XCTAssertEqual(running?.progress ?? 0, 2.0 / 7.0, accuracy: 0.001)
        XCTAssertEqual(running?.steps[1].title, AccountDeletionCopy.title(of: .removingItems, providerType: .github, signOut: nil))
        XCTAssertEqual(running?.steps[1].detail, AccountDeletionCopy.detail(of: .removingItems, providerType: .github, plan: githubPlan))
        XCTAssertEqual(running?.steps[4].detail, AccountDeletionCopy.pushDetail(host: "GitHub"))
        XCTAssertEqual(running?.eyebrow, nil)
    }

    /// Before the reads finish, the provider's steps are shown without the
    /// push or sign-out steps (they need the reads).
    func testShowsTheProvisionalStepsWhilePreparing() async {
        let sut = makeSUT()
        var snapshot: AccountDeletionUiState?
        let cascade: AccountDeletionCascade = { progress in
            progress?(.step(.preparing, .active))
            snapshot = sut.uiState
            progress?(.planned(self.githubPlan))
            progress?(.step(.preparing, .done))
            return AccountDeletionResult()
        }

        _ = await sut.deleteAccount(github, cascade: cascade)

        XCTAssertEqual(snapshot?.steps.map(\.id), ["preparing", "removingItems", "clearingCache", "unlinkingProjects",
                                                   "removingAccount", "deletingCredentials"])
        XCTAssertEqual(snapshot?.steps.first?.state, .active)
    }

    func testTheSignOutStepIsNamedForTheLogin() {
        let plan = AccountDeletionPlan(steps: AccountDeletionPlan.steps(for: .googlePlay, hasPush: false, signOut: .google), signOut: .google)
        let rows = AccountDeletionSession.rows(for: plan, known: true, states: [:], providerType: .googlePlay)

        XCTAssertEqual(rows.last?.id, "signingOut")
        XCTAssertEqual(rows.last?.title, AccountDeletionCopy.title(of: .signingOut, providerType: .googlePlay, signOut: .google))
        XCTAssertNotEqual(rows.last?.title, AccountDeletionCopy.title(of: .signingOut, providerType: .apple, signOut: .appleId))
    }

    // MARK: - End states

    func testSuccessShowsTheSummaryAndStaysUntilDone() async {
        let sut = makeSUT()
        let result = AccountDeletionResult(itemCount: 38, projectLinksRemoved: 2, webhookCount: 3, credentialsDeleted: true)

        let report = await sut.deleteAccount(github, cascade: scriptedCascade(plan: githubPlan, result: result))

        XCTAssertTrue(report.succeeded)
        XCTAssertEqual(report.warningCount, 0)
        XCTAssertEqual(sut.uiState.phase, .finished(.success))
        XCTAssertTrue(sut.uiState.isPresented, "Stays until Done")
        XCTAssertEqual(sut.uiState.progress, 1)
        XCTAssertEqual(sut.uiState.resultTitle, AccountDeletionCopy.deletedTitle("acme-mobile"))
        XCTAssertEqual(sut.uiState.summary.map(\.value), ["38", "2", "3", AccountDeletionCopy.deleted])
        XCTAssertEqual(sut.uiState.primaryButtonTitle, AccountDeletionCopy.done)
        XCTAssertFalse(sut.uiState.showsTryAgain)

        sut.done()

        XCTAssertFalse(sut.uiState.isPresented)
        XCTAssertEqual(analytics.taps(of: .done), [.buttonTap(.done, on: .accountDeletion)])
    }

    func testALeftoverWebhookEndsWithAWarningAndItsLink() async throws {
        let sut = makeSUT()
        let url = URL(string: "https://github.com/acme/checkout-ios/settings/hooks")
        let leftover = AccountDeletionLeftover(name: "acme/checkout-ios", settingsURL: url, isDisconnected: true)
        let result = AccountDeletionResult(itemCount: 38, webhookCount: 3, leftovers: [leftover], credentialsDeleted: true)

        let report = await sut.deleteAccount(github, cascade: scriptedCascade(plan: githubPlan, result: result, warnAt: .turningOffPush))

        XCTAssertTrue(report.succeeded)
        XCTAssertEqual(report.warningCount, 1)
        XCTAssertEqual(sut.uiState.phase, .finished(.warning))
        XCTAssertEqual(sut.uiState.resultTitle, AccountDeletionCopy.deletedWithWarningTitle("acme-mobile"))
        XCTAssertEqual(sut.uiState.steps.first { $0.id == "turningOffPush" }?.state, .warning)
        XCTAssertEqual(sut.uiState.steps.first { $0.id == "turningOffPush" }?.detail, AccountDeletionCopy.pushWarningDetail(host: "GitHub"))
        let webhooks = try XCTUnwrap(sut.uiState.summary.first { $0.label == AccountDeletionCopy.pushWebhooksRemoved })
        XCTAssertEqual(webhooks.value, AccountDeletionCopy.partialCount(2, of: 3))
        XCTAssertEqual(webhooks.tone, .warning)
        let row = try XCTUnwrap(sut.uiState.leftovers.first)
        XCTAssertEqual(row.leftover.settingsURL, url)
        XCTAssertEqual(row.linkTitle, AccountDeletionCopy.openLeftover("acme/checkout-ios", host: "GitHub"))
        XCTAssertTrue(row.message.contains("acme/checkout-ios"))

        sut.openLeftover(row)

        XCTAssertEqual(analytics.taps(of: .openWebhookSettings), [
            .buttonTap(.openWebhookSettings, on: .accountDeletion, parameters: [AnalyticsParameterKey.kind: .string("github")])
        ])
    }

    /// The relay host never shows: the leftover message names the repository
    /// and the code host only.
    func testTheLeftoverMessageNeverNamesTheRelay() {
        let leftover = AccountDeletionLeftover(name: "acme/app", settingsURL: nil, isDisconnected: false)
        let row = AccountDeletionSession.leftoverRow(leftover, accountId: "acc", providerType: .gitlab)

        XCTAssertNil(row.linkTitle, "No page known: no link")
        XCTAssertTrue(row.message.contains("GitLab"))
        XCTAssertFalse(row.message.lowercased().contains("relay"))
        XCTAssertFalse(row.message.contains("http"))
    }

    func testAFailedAccountDeleteOffersTryAgainAndRetries() async {
        let sut = makeSUT()
        var attempts = 0
        let failing = scriptedCascade(plan: githubPlan, failAt: .removingAccount)
        let working = scriptedCascade(plan: githubPlan)
        let cascade: AccountDeletionCascade = { progress in
            attempts += 1
            return try await (attempts == 1 ? failing : working)(progress)
        }

        let task = Task { await sut.deleteAccount(self.github, cascade: cascade) }
        await AccountDeletionTestSupport.waitUntil { sut.uiState.showsTryAgain }

        XCTAssertEqual(sut.uiState.phase, .finished(.failed(.accountKept)))
        XCTAssertEqual(sut.uiState.resultTitle, AccountDeletionCopy.failedTitle("acme-mobile"))
        XCTAssertEqual(sut.uiState.resultBody, AccountDeletionCopy.accountKeptBody)
        XCTAssertEqual(sut.uiState.summary.map(\.tone), [.success, .danger, .secondary])
        XCTAssertEqual(sut.uiState.primaryButtonTitle, AccountDeletionCopy.close)
        XCTAssertEqual(sut.uiState.steps.first { $0.id == "removingAccount" }?.state, .failed)

        sut.tryAgain()
        let report = await task.value

        XCTAssertTrue(report.succeeded)
        XCTAssertEqual(report.attempts, 2)
        XCTAssertEqual(sut.uiState.phase, .finished(.success))
        XCTAssertEqual(analytics.taps(of: .tryAgain), [.buttonTap(.tryAgain, on: .accountDeletion)])
    }

    func testCloseAfterAFailureHidesTheCoverAndReportsFailure() async {
        let sut = makeSUT()

        let task = Task { await sut.deleteAccount(self.github, cascade: self.scriptedCascade(plan: self.githubPlan, failAt: .preparing)) }
        await AccountDeletionTestSupport.waitUntil { sut.uiState.showsTryAgain }
        XCTAssertEqual(sut.uiState.phase, .finished(.failed(.nothingDeleted)))
        XCTAssertEqual(sut.uiState.resultBody, AccountDeletionCopy.nothingDeletedBody)

        sut.close()
        let report = await task.value

        XCTAssertFalse(report.succeeded)
        XCTAssertFalse(sut.uiState.isPresented)
        XCTAssertEqual(analytics.taps(of: .close), [.buttonTap(.close, on: .accountDeletion)])
    }

    func testDoneIsIgnoredOnAFailure() async {
        let sut = makeSUT()
        let task = Task { await sut.deleteAccount(self.github, cascade: self.scriptedCascade(plan: self.githubPlan, failAt: .removingAccount)) }
        await AccountDeletionTestSupport.waitUntil { sut.uiState.showsTryAgain }

        sut.done()

        XCTAssertTrue(sut.uiState.isPresented, "A failure closes with Close or Try Again only")
        sut.close()
        _ = await task.value
    }

    func testASecondDeletionWhileOneRunsIsIgnored() async {
        let sut = makeSUT()
        var nested: AccountDeletionReport?
        let cascade: AccountDeletionCascade = { _ in
            nested = await sut.deleteAccount(AccountModel(name: "Other", providerType: .apple)) { _ in AccountDeletionResult() }
            return AccountDeletionResult()
        }

        _ = await sut.deleteAccount(github, cascade: cascade)

        XCTAssertEqual(nested, .ignored)
        XCTAssertEqual(nested?.wasIgnored, true, "Ignored, not failed")
        XCTAssertEqual(sut.uiState.header.title, AccountDeletionCopy.deletingTitle("acme-mobile"))
    }

    /// Regression: a reset asked while a deletion runs is reported as
    /// ignored (not as a reset that failed), and never runs.
    func testAResetWhileADeletionRunsIsIgnored() async {
        let sut = makeSUT()
        let resetter = ScriptedResetter()
        var nested: AppResetReport?
        var afterResetCalls = 0
        let cascade: AccountDeletionCascade = { _ in
            nested = await sut.resetAllAccounts(using: resetter) { afterResetCalls += 1 }
            return AccountDeletionResult()
        }

        _ = await sut.deleteAccount(github, cascade: cascade)

        XCTAssertEqual(nested?.wasIgnored, true)
        XCTAssertNil(nested?.reset)
        XCTAssertEqual(resetter.calls, 0)
        XCTAssertEqual(afterResetCalls, 0)
        XCTAssertEqual(sut.uiState.scope, .one)
    }

    // MARK: - Minimum display time

    func testAnInstantDeletionKeepsTheCoverForTheMinimumTime() async {
        let sut = makeSUT(minimumDisplay: 1)

        _ = await sut.deleteAccount(github, cascade: scriptedCascade(plan: githubPlan))

        XCTAssertEqual(clock.sleeps.count, 1)
        XCTAssertEqual(clock.sleeps.first ?? 0, 1, accuracy: 0.001)
    }

    func testASlowDeletionIsNotDelayed() async {
        let sut = makeSUT(minimumDisplay: 1)

        _ = await sut.deleteAccount(github, cascade: scriptedCascade(plan: githubPlan) { [clock] _ in clock?.advance(0.5) })

        XCTAssertTrue(clock.sleeps.isEmpty, "7 steps × 0.5 s: no padding, and never a delay per step")
    }

    func testTheResultShowsOnlyAfterTheMinimumTime() async {
        final class Probe {
            weak var session: AccountDeletionSession?
            var phaseWhileWaiting: AccountDeletionUiState.Phase?
        }
        let probe = Probe()
        let clock = self.clock!
        let session = AccountDeletionSession(
            analytics: analytics, system: system,
            now: { clock.current },
            sleep: { _ in probe.phaseWhileWaiting = probe.session?.uiState.phase },
            minimumDisplay: 1
        )
        probe.session = session

        _ = await session.deleteAccount(github, cascade: scriptedCascade(plan: githubPlan))

        XCTAssertEqual(probe.phaseWhileWaiting, .running, "The result waits for the minimum time")
        XCTAssertEqual(session.uiState.phase, .finished(.success))
    }

    // MARK: - Device effects

    func testKeepsTheScreenOnAndAsksForBackgroundTimeWhileRunning() async {
        let sut = makeSUT()
        var whileRunning: (idle: Bool, background: Bool)?

        _ = await sut.deleteAccount(github, cascade: scriptedCascade(plan: githubPlan) { [system] _ in
            whileRunning = (system!.isIdleTimerDisabled, system!.isBackgroundWorkRunning)
        })

        XCTAssertEqual(whileRunning?.idle, true)
        XCTAssertEqual(whileRunning?.background, true)
        XCTAssertFalse(system.isIdleTimerDisabled)
        XCTAssertFalse(system.isBackgroundWorkRunning)
    }

    func testVoiceOverHearsEachStepAndTheResult() async {
        let sut = makeSUT()

        _ = await sut.deleteAccount(github, cascade: scriptedCascade(plan: githubPlan))

        XCTAssertEqual(system.announcements.first, AccountDeletionCopy.title(of: .preparing, providerType: .github, signOut: nil))
        XCTAssertTrue(system.announcements.contains(AccountDeletionCopy.title(of: .turningOffPush, providerType: .github, signOut: nil)))
        XCTAssertEqual(system.announcements.last, AccountDeletionCopy.deletedTitle("acme-mobile"))
    }

    // MARK: - Analytics

    func testTracksTheScreenWithKindAndScope() async {
        let sut = makeSUT()

        _ = await sut.deleteAccount(github, cascade: scriptedCascade(plan: githubPlan))

        XCTAssertTrue(analytics.trackedEvents.contains(.screenView(.accountDeletion, parameters: [
            AnalyticsParameterKey.kind: .string("github"),
            AnalyticsParameterKey.scope: .string("one")
        ])))
    }

    func testDeleteAccountParametersCarryWarningsAndDuration() {
        let report = AccountDeletionReport(succeeded: true, warningCount: 2, duration: 7, attempts: 1)

        XCTAssertEqual(AnalyticsParameterKey.accountDeletionParameters(kind: .gitlab, report: report), [
            AnalyticsParameterKey.kind: .string("gitlab"),
            AnalyticsParameterKey.warningCount: .int(2),
            AnalyticsParameterKey.durationBucket: .string(AnalyticsDurationBucket.from5To15s.rawValue)
        ])
    }

    // MARK: - Delete All Accounts

    private let asc = AccountModel(name: "ICPlay", providerType: .apple)
    private let play = AccountModel(name: "ICPlay Android", providerType: .googlePlay)

    private var ascPlan: AccountDeletionPlan {
        AccountDeletionPlan(steps: AccountDeletionPlan.steps(for: .apple, hasPush: false, signOut: nil), itemCount: 24)
    }

    func testDeleteAllWalksEachAccountThenResets() async throws {
        let sut = makeSUT()
        let resetter = ScriptedResetter()
        var snapshots: [String: AccountDeletionUiState] = [:]
        resetter.script = { progress in
            progress?(.accountsListed([self.asc, self.github]))
            progress?(.accountStarted(index: 0))
            progress?(.account(index: 0, .step(.preparing, .active)))
            progress?(.account(index: 0, .planned(self.ascPlan)))
            progress?(.account(index: 0, .step(.preparing, .done)))
            progress?(.account(index: 0, .step(.removingItems, .active)))
            snapshots["first"] = sut.uiState
            progress?(.accountFinished(index: 0, result: AccountDeletionResult(itemCount: 24, credentialsDeleted: true)))
            progress?(.accountStarted(index: 1))
            progress?(.account(index: 1, .planned(self.githubPlan)))
            progress?(.account(index: 1, .step(.preparing, .done)))
            snapshots["second"] = sut.uiState
            progress?(.accountFinished(index: 1, result: AccountDeletionResult(itemCount: 38, webhookCount: 3, credentialsDeleted: true)))
            progress?(.wipeStarted)
            snapshots["reset"] = sut.uiState
            return AppDataReset(accountCount: 2, failedAccountCount: 0)
        }
        var afterResetCalls = 0

        let report = await sut.resetAllAccounts(using: resetter) { afterResetCalls += 1 }

        let first = try XCTUnwrap(snapshots["first"])
        XCTAssertEqual(first.scope, .all)
        XCTAssertEqual(first.eyebrow, AccountDeletionCopy.allAccountsEyebrow(1, of: 2))
        XCTAssertEqual(first.header.title, AccountDeletionCopy.deletingTitle("ICPlay"))
        XCTAssertEqual(first.accounts.map(\.status), [.running(step: 2, of: 6), .waiting])
        XCTAssertEqual(first.steps.map(\.id), ascPlan.steps.map(\.rawValue))

        let second = try XCTUnwrap(snapshots["second"])
        XCTAssertEqual(second.eyebrow, AccountDeletionCopy.allAccountsEyebrow(2, of: 2))
        XCTAssertEqual(second.accounts.map(\.status), [.deleted, .running(step: 1, of: 7)])
        XCTAssertEqual(second.accounts.first?.statusText, AccountDeletionCopy.accountDeleted)

        let reset = try XCTUnwrap(snapshots["reset"])
        XCTAssertEqual(reset.header.title, AccountDeletionCopy.resettingTitle)
        XCTAssertNil(reset.header.providerType)
        XCTAssertEqual(reset.steps.map(\.state), [.active, .pending])
        XCTAssertEqual(reset.accounts.map(\.status), [.deleted, .deleted])
        XCTAssertGreaterThan(reset.progress, second.progress)
        XCTAssertGreaterThan(second.progress, first.progress)

        XCTAssertEqual(afterResetCalls, 1)
        XCTAssertEqual(report.reset, AppDataReset(accountCount: 2, failedAccountCount: 0))
        XCTAssertEqual(sut.uiState.phase, .finished(.success))
        XCTAssertEqual(sut.uiState.steps.map(\.state), [.done, .done])
        XCTAssertEqual(sut.uiState.resultTitle, AccountDeletionCopy.allDeletedTitle)
        XCTAssertEqual(sut.uiState.summary.map(\.value), ["2", "62", "3", AccountDeletionCopy.deleted])
        XCTAssertEqual(sut.uiState.primaryButtonTitle, AccountDeletionCopy.startOver)
        XCTAssertTrue(analytics.trackedEvents.contains(.screenView(.accountDeletion, parameters: [
            AnalyticsParameterKey.scope: .string("all")
        ])))
    }

    func testDeleteAllWithALeftoverWebhookEndsWithAWarning() async {
        let sut = makeSUT()
        let resetter = ScriptedResetter()
        let leftover = AccountDeletionLeftover(name: "acme/app", settingsURL: nil, isDisconnected: true)
        resetter.script = { progress in
            progress?(.accountsListed([self.github]))
            progress?(.accountStarted(index: 0))
            progress?(.accountFinished(index: 0, result: AccountDeletionResult(webhookCount: 1, leftovers: [leftover])))
            progress?(.wipeStarted)
            return AppDataReset(accountCount: 1, failedAccountCount: 0)
        }

        let report = await sut.resetAllAccounts(using: resetter) {}

        XCTAssertEqual(report.warningCount, 1)
        XCTAssertEqual(sut.uiState.phase, .finished(.warning))
        XCTAssertEqual(sut.uiState.resultTitle, AccountDeletionCopy.allDeletedWithWarningTitle)
        XCTAssertEqual(sut.uiState.leftovers.map(\.leftover), [leftover])
    }

    func testDeleteAllWithNoAccountGoesStraightToTheReset() async {
        let sut = makeSUT()
        let resetter = ScriptedResetter()
        var snapshot: AccountDeletionUiState?
        resetter.script = { progress in
            progress?(.accountsListed([]))
            progress?(.wipeStarted)
            snapshot = sut.uiState
            return AppDataReset(accountCount: 0, failedAccountCount: 0)
        }

        _ = await sut.resetAllAccounts(using: resetter) {}

        XCTAssertNil(snapshot?.eyebrow)
        XCTAssertEqual(snapshot?.header.title, AccountDeletionCopy.resettingTitle)
        XCTAssertEqual(sut.uiState.phase, .finished(.success))
    }

    func testAFailedResetOffersTryAgainAndRunsTheResetAgain() async {
        let sut = makeSUT()
        let resetter = ScriptedResetter()
        resetter.script = { _ in
            if resetter.calls == 1 { throw TestError.failed }
            return AppDataReset(accountCount: 0, failedAccountCount: 0)
        }
        var afterResetCalls = 0

        let task = Task { await sut.resetAllAccounts(using: resetter) { afterResetCalls += 1 } }
        await AccountDeletionTestSupport.waitUntil { sut.uiState.showsTryAgain }
        XCTAssertEqual(sut.uiState.phase, .finished(.failed(.resetIncomplete)))
        XCTAssertEqual(sut.uiState.resultTitle, AccountDeletionCopy.resetFailedTitle)
        XCTAssertEqual(afterResetCalls, 0, "Not yet: the user may still try again")

        sut.tryAgain()
        let report = await task.value

        XCTAssertEqual(resetter.calls, 2)
        XCTAssertEqual(afterResetCalls, 1, "Regression: the UI starts over once, not once per attempt")
        XCTAssertNotNil(report.reset)
        XCTAssertEqual(sut.uiState.phase, .finished(.success))
    }

    func testClosingAFailedResetReportsIt() async {
        let sut = makeSUT()
        let resetter = ScriptedResetter()
        resetter.script = { _ in throw TestError.failed }
        var afterResetCalls = 0
        var presentedWhileRestarting: Bool?

        let task = Task {
            await sut.resetAllAccounts(using: resetter) {
                afterResetCalls += 1
                presentedWhileRestarting = sut.uiState.isPresented
            }
        }
        await AccountDeletionTestSupport.waitUntil { sut.uiState.showsTryAgain }
        sut.tryAgain()
        await AccountDeletionTestSupport.waitUntil { sut.uiState.showsTryAgain && resetter.calls == 2 }
        XCTAssertEqual(afterResetCalls, 0)
        sut.close()
        let report = await task.value

        XCTAssertNil(report.reset)
        XCTAssertFalse(report.wasIgnored)
        XCTAssertFalse(sut.uiState.isPresented)
        XCTAssertEqual(afterResetCalls, 1, "Close after failures: the UI starts over once, as before")
        XCTAssertEqual(presentedWhileRestarting, true, "Restarted under the cover, then the cover goes")
    }

    /// Regression: two accounts of the same provider leaving a webhook with
    /// the same name (Delete All) get distinct rows.
    func testLeftoversOfTwoAccountsWithTheSameNameHaveDistinctIds() async {
        let sut = makeSUT()
        let resetter = ScriptedResetter()
        let first = AccountModel(name: "Work", providerType: .github)
        let second = AccountModel(name: "Personal", providerType: .github)
        let sameName = { (hook: String) in
            AccountDeletionLeftover(name: "acme/app", settingsURL: nil, isDisconnected: true, itemId: hook)
        }
        resetter.script = { progress in
            progress?(.accountsListed([first, second]))
            progress?(.accountStarted(index: 0))
            progress?(.accountFinished(index: 0, result: AccountDeletionResult(webhookCount: 1, leftovers: [sameName("h1")])))
            progress?(.accountStarted(index: 1))
            progress?(.accountFinished(index: 1, result: AccountDeletionResult(webhookCount: 1, leftovers: [sameName("h1")])))
            progress?(.wipeStarted)
            return AppDataReset(accountCount: 2, failedAccountCount: 0)
        }

        _ = await sut.resetAllAccounts(using: resetter) {}

        XCTAssertEqual(sut.uiState.leftovers.count, 2)
        XCTAssertEqual(Set(sut.uiState.leftovers.map(\.id)).count, 2)
    }

    /// Regression: two apps of one account with the same name stay apart.
    func testLeftoversOfOneAccountWithTheSameNameHaveDistinctIds() {
        let one = AccountDeletionLeftover(name: "Checkout", settingsURL: nil, isDisconnected: false, itemId: "hook-1")
        let two = AccountDeletionLeftover(name: "Checkout", settingsURL: nil, isDisconnected: false, itemId: "hook-2")

        let ids = [one, two].map { AccountDeletionSession.leftoverRow($0, accountId: "acc", providerType: .apple).id }

        XCTAssertNotEqual(ids[0], ids[1])
    }

    // MARK: - Position

    func testPositionCountsFinishedStepsAndPointsAtTheRunningOne() {
        XCTAssertEqual(AccountDeletionSession.position(of: [.done, .warning, .active, .pending]).number, 3)
        XCTAssertEqual(AccountDeletionSession.position(of: [.done, .warning, .active, .pending]).finished, 2)
        XCTAssertEqual(AccountDeletionSession.position(of: [.done, .failed, .pending]).number, 2)
        XCTAssertEqual(AccountDeletionSession.position(of: [.done, .done]).number, 2)
        XCTAssertEqual(AccountDeletionSession.position(of: [.pending, .pending]).number, 0)
    }
}

/// A reset whose progress and outcome a test scripts.
@MainActor
private final class ScriptedResetter: AppDataResetting {
    var script: ((AppResetProgressHandler?) async throws -> AppDataReset)?
    private(set) var calls = 0

    func resetAll(progress: AppResetProgressHandler?) async throws -> AppDataReset {
        calls += 1
        return try await script?(progress) ?? AppDataReset(accountCount: 0, failedAccountCount: 0)
    }
}
