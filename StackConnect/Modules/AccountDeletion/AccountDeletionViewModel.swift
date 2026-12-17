import Combine
import Foundation
import StackProtocols

// MARK: - Seams

/// The device effects of a running deletion, behind a seam so the session
/// is unit testable (`LiveAccountDeletionSystem`).
@MainActor
protocol AccountDeletionSystemControlling: AnyObject {
    /// The screen stays on while the deletion runs.
    func setIdleTimerDisabled(_ disabled: Bool)
    /// Asks for background execution time, so the deletion finishes when
    /// the user leaves the app. Idempotent.
    func beginBackgroundWork()
    func endBackgroundWork()
    /// A VoiceOver announcement (step changes, the result).
    func announce(_ message: String)
}

/// One account's cascade, reporting its progress.
typealias AccountDeletionCascade = @MainActor (AccountDeletionProgressHandler?) async throws -> AccountDeletionResult

/// What a caller learns once an account deletion ended.
struct AccountDeletionReport: Equatable, Sendable {
    /// The account is gone (with or without warnings).
    var succeeded: Bool
    /// Webhooks left on the provider.
    var warningCount: Int
    /// From the confirmation to the last attempt's end.
    var duration: TimeInterval
    var attempts: Int
    /// Another deletion was running: this one never started (no cover, no
    /// deletion). Not a failure: callers neither track nor log it.
    var wasIgnored = false

    static let ignored = AccountDeletionReport(succeeded: false, warningCount: 0, duration: 0, attempts: 0, wasIgnored: true)
}

/// What Settings learns once "Delete All Accounts" ended.
struct AppResetReport {
    /// `nil` when the store could not be emptied (last attempt).
    var reset: AppDataReset?
    var warningCount: Int
    var duration: TimeInterval
    /// Another deletion was running: the reset never started. Not a
    /// failure: callers neither track nor log it.
    var wasIgnored = false

    static let ignored = AppResetReport(reset: nil, warningCount: 0, duration: 0, wasIgnored: true)
}

/// Account deletion goes through this (the accounts list's swipe, an
/// account's settings, Settings › "Delete All Accounts"), always after the
/// caller's own confirmation: it shows the app-blocking cover
/// (`AccountDeletionSceneCover`) while the work runs and until the user
/// closes the result.
@MainActor
protocol AccountDeletionPresenting: AnyObject {
    /// Deletes one account behind the cover. Returns once it is gone (the
    /// cover then shows the result until "Done"), or once the user closed a
    /// failure ("Try Again" runs `cascade` again).
    func deleteAccount(_ account: AccountModel, cascade: @escaping AccountDeletionCascade) async -> AccountDeletionReport
    /// Settings › "Delete All Accounts" behind the cover: every account,
    /// then the rest of the reset, then `afterReset` (the UI starts over).
    func resetAllAccounts(using resetter: AppDataResetting, afterReset: @escaping @MainActor () async -> Void) async -> AppResetReport
}

// MARK: - Protocol

@MainActor
protocol AccountDeletionViewModelProtocol: ObservableObject {
    var uiState: AccountDeletionUiState { get }
    /// "Done" / "Start Over": closes the cover after a success.
    func done()
    /// "Try Again" after a failure.
    func tryAgain()
    /// "Close" after a failure: the cover goes, nothing more is tried.
    func close()
    /// A leftover webhook's link tapped: tracked; the View opens the URL.
    func openLeftover(_ row: AccountDeletionUiState.LeftoverRow)
}

// MARK: - UiState

struct AccountDeletionUiState: Equatable {

    enum Scope: String, Equatable {
        case one
        case all
    }

    enum Failure: Equatable {
        /// A read failed: nothing was deleted.
        case nothingDeleted
        /// The `AccountModel` couldn't be deleted: caches went, the account
        /// and its credentials stay.
        case accountKept
        /// "Delete All Accounts": the store couldn't be emptied.
        case resetIncomplete
    }

    enum Outcome: Equatable {
        case success
        /// Done, with webhooks left on a provider.
        case warning
        case failed(Failure)
    }

    enum Phase: Equatable {
        case idle
        case running
        case finished(Outcome)
    }

    struct Header: Equatable {
        var title = ""
        var subtitle = ""
        /// `nil`: the reset phase ("Resetting StackConnect").
        var providerType: ProviderType?
    }

    struct StepRow: Equatable, Identifiable {
        let id: String
        var title: String
        var detail: String?
        var state: AccountDeletionStepState
    }

    struct AccountRow: Equatable, Identifiable {
        enum Status: Equatable {
            case waiting
            case running(step: Int, of: Int)
            case deleted
        }

        let id: String
        let name: String
        let providerType: ProviderType
        var status: Status

        var statusText: String {
            switch status {
            case .waiting: return AccountDeletionCopy.accountWaiting
            case .running(let step, let total): return AccountDeletionCopy.stepCounter(step, of: total)
            case .deleted: return AccountDeletionCopy.accountDeleted
            }
        }
    }

    struct SummaryRow: Equatable, Identifiable {
        enum Tone: Equatable {
            case normal
            case success
            case warning
            case danger
            case secondary
        }

        var id: String { label }
        let label: String
        let value: String
        var tone: Tone = .normal
    }

    struct LeftoverRow: Equatable, Identifiable {
        /// Unique across the accounts of Delete All: the account, then the
        /// hook (when known) and the name.
        var id: String { "\(accountId)|\(leftover.itemId ?? "")|\(leftover.name)" }
        let leftover: AccountDeletionLeftover
        let accountId: String
        let providerType: ProviderType
        let message: String
        /// "Open owner/repo on GitHub", with `leftover.settingsURL`.
        let linkTitle: String?
    }

    var isPresented = false
    var scope: Scope = .one
    var phase: Phase = .idle
    var header = Header()
    /// "Deleting all accounts · 2 of 3" (Delete All Accounts only).
    var eyebrow: String?
    /// Delete All Accounts only.
    var accounts: [AccountRow] = []
    var steps: [StepRow] = []
    /// 1-based, within the current account (or the reset phase).
    var stepNumber = 0
    var stepCount = 0
    /// 0…1, over everything the cover runs.
    var progress: Double = 0

    // Result
    var resultTitle = ""
    var resultBody = ""
    var summary: [SummaryRow] = []
    var leftovers: [LeftoverRow] = []

    var isRunning: Bool { phase == .running }

    var isFinished: Bool {
        if case .finished = phase { return true }
        return false
    }

    var outcome: Outcome? {
        if case .finished(let outcome) = phase { return outcome }
        return nil
    }

    var showsTryAgain: Bool {
        if case .failed = outcome { return true }
        return false
    }

    /// "Done", "Start Over" (Delete All Accounts) or "Close" (failure).
    var primaryButtonTitle: String {
        if showsTryAgain { return AccountDeletionCopy.close }
        return scope == .all ? AccountDeletionCopy.startOver : AccountDeletionCopy.done
    }

    var stepCounterText: String {
        guard stepCount > 0 else { return "" }
        return AccountDeletionCopy.stepCounter(max(stepNumber, 1), of: stepCount)
    }

    var percentText: String {
        progress.formatted(.percent.precision(.fractionLength(0)))
    }
}

// MARK: - Implementation

/// The app-wide account deletion session: runs a deletion (or the factory
/// reset) behind the cover and publishes what the cover shows. Shared,
/// like `AppResetSession`: the cover window (`AccountDeletionSceneCover`)
/// observes `shared`, and every caller goes through it.
@MainActor
final class AccountDeletionSession: AccountDeletionViewModelProtocol, AccountDeletionPresenting {

    static let shared = AccountDeletionSession(
        system: LiveAccountDeletionSystem(),
        minimumDisplay: defaultMinimumDisplay
    )

    /// A unit-test host never waits for the cover; the fake data mode can
    /// hold it longer for the UI tests (`-StackFakeAccountDeletionHold`).
    private static var defaultMinimumDisplay: TimeInterval {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return 0
        }
        #if DEBUG
        if let hold = FakeDataMode.current.accountDeletionHold {
            return hold
        }
        #endif
        return 1
    }

    @Published private(set) var uiState = AccountDeletionUiState()

    private enum Decision {
        case retry
        case close
    }

    private let analytics: AnalyticsTracking
    private let system: AccountDeletionSystemControlling
    private let now: @MainActor () -> Date
    private let sleep: @MainActor (TimeInterval) async -> Void
    /// The cover stays at least this long, even when the work is instant:
    /// no flash. Never fake per-step delays.
    private let minimumDisplay: TimeInterval

    private var isBusy = false
    private var decision: CheckedContinuation<Decision, Never>?

    // One account
    private var account: AccountModel?
    private var plan: AccountDeletionPlan?
    private var stepStates: [AccountDeletionStep: AccountDeletionStepState] = [:]

    // Delete All Accounts
    private var resetAccounts: [AccountModel] = []
    private var resetPlans: [AccountDeletionPlan] = []
    private var resetCurrentIndex: Int?
    private var finishedAccountCount = 0
    private var resetResults: [AccountDeletionResult] = []
    private var resetLeftovers: [AccountDeletionUiState.LeftoverRow] = []
    private var clearingState: AccountDeletionStepState = .pending
    private var restartingState: AccountDeletionStepState = .pending

    init(
        analytics: AnalyticsTracking = AnalyticsService.shared,
        system: AccountDeletionSystemControlling,
        now: @escaping @MainActor () -> Date = { Date() },
        sleep: @escaping @MainActor (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
        minimumDisplay: TimeInterval = 1
    ) {
        self.analytics = analytics
        self.system = system
        self.now = now
        self.sleep = sleep
        self.minimumDisplay = minimumDisplay
    }

    // MARK: Buttons

    func done() {
        guard uiState.isFinished, !uiState.showsTryAgain else { return }
        analytics.track(.buttonTap(.done, on: .accountDeletion))
        Log.print.info("[AccountDeletion] Closed after a deletion")
        hide()
    }

    func tryAgain() {
        guard uiState.showsTryAgain else { return }
        analytics.track(.buttonTap(.tryAgain, on: .accountDeletion))
        resume(.retry)
    }

    func close() {
        guard uiState.showsTryAgain else { return }
        analytics.track(.buttonTap(.close, on: .accountDeletion))
        resume(.close)
    }

    func openLeftover(_ row: AccountDeletionUiState.LeftoverRow) {
        analytics.track(.buttonTap(
            .openWebhookSettings,
            on: .accountDeletion,
            parameters: [AnalyticsParameterKey.kind: .string(row.providerType.rawValue)]
        ))
    }

    // MARK: One account

    func deleteAccount(_ account: AccountModel, cascade: @escaping AccountDeletionCascade) async -> AccountDeletionReport {
        guard !isBusy else {
            Log.print.notice("[AccountDeletion] A deletion is already running: ignored")
            return .ignored
        }
        isBusy = true
        defer { isBusy = false }

        let started = now()
        self.account = account
        uiState = AccountDeletionUiState(isPresented: true, scope: .one)
        uiState.header = AccountDeletionUiState.Header(
            title: AccountDeletionCopy.deletingTitle(account.name),
            subtitle: account.providerType.displayName,
            providerType: account.providerType
        )
        analytics.track(.screenView(.accountDeletion, parameters: [
            AnalyticsParameterKey.kind: .string(account.providerType.rawValue),
            AnalyticsParameterKey.scope: .string(AccountDeletionUiState.Scope.one.rawValue)
        ]))
        Log.print.notice("[AccountDeletion] Deleting one account (\(account.providerType.rawValue, privacy: .public))")

        var attempts = 0
        while true {
            attempts += 1
            let attemptStarted = now()
            beginWork()
            plan = nil
            stepStates = [:]
            uiState.phase = .running
            rebuildOneAccount()

            var outcome: AccountDeletionUiState.Outcome
            var warnings = 0
            do {
                let result = try await cascade { [weak self] event in self?.handle(event) }
                warnings = result.leftovers.count
                outcome = warnings == 0 ? .success : .warning
                applyOneAccountResult(result, account: account)
            } catch {
                Log.print.error("[AccountDeletion] Deletion failed: \(error.localizedDescription, privacy: .public)")
                let failure: AccountDeletionUiState.Failure = stepStates[.removingAccount] == .failed ? .accountKept : .nothingDeleted
                outcome = .failed(failure)
                applyOneAccountFailure(failure, account: account)
            }
            await holdMinimumDisplay(since: attemptStarted)
            endWork()
            uiState.phase = .finished(outcome)
            system.announce(uiState.resultTitle)

            let report = AccountDeletionReport(
                succeeded: outcome == .success || outcome == .warning,
                warningCount: warnings,
                duration: now().timeIntervalSince(started),
                attempts: attempts
            )
            if report.succeeded {
                return report
            }
            if await waitForDecision() == .close {
                hide()
                return report
            }
        }
    }

    private func handle(_ event: AccountDeletionEvent) {
        switch event {
        case .planned(let plan):
            self.plan = plan
        case .step(let step, let state):
            stepStates[step] = state
            if state == .active, (plan ?? provisionalPlan()).steps.contains(step), let account {
                system.announce(AccountDeletionCopy.title(of: step, providerType: account.providerType, signOut: plan?.signOut))
            }
        }
        rebuildOneAccount()
    }

    private func provisionalPlan() -> AccountDeletionPlan {
        AccountDeletionPlan.provisional(for: account?.providerType ?? .apple)
    }

    private func rebuildOneAccount() {
        guard let account else { return }
        let plan = self.plan ?? provisionalPlan()
        uiState.steps = Self.rows(for: plan, known: self.plan != nil, states: stepStates, providerType: account.providerType)
        let position = Self.position(of: plan.steps.map { stepStates[$0] ?? .pending })
        uiState.stepNumber = position.number
        uiState.stepCount = plan.steps.count
        uiState.progress = plan.steps.isEmpty ? 0 : Double(position.finished) / Double(plan.steps.count)
    }

    private func applyOneAccountResult(_ result: AccountDeletionResult, account: AccountModel) {
        uiState.progress = 1
        uiState.resultTitle = result.leftovers.isEmpty
            ? AccountDeletionCopy.deletedTitle(account.name)
            : AccountDeletionCopy.deletedWithWarningTitle(account.name)
        uiState.resultBody = AccountDeletionCopy.deletedBody(provider: account.providerType.displayName)
        var summary: [AccountDeletionUiState.SummaryRow] = []
        switch account.providerType {
        case .github, .gitlab, .azureDevOps:
            summary.append(.init(label: AccountDeletionCopy.repositoriesRemoved, value: "\(result.itemCount)"))
        case .apple, .googlePlay:
            summary.append(.init(label: AccountDeletionCopy.appsRemoved, value: "\(result.itemCount)"))
        case .firebase:
            break
        }
        summary.append(.init(label: AccountDeletionCopy.projectLinksRemoved, value: "\(result.projectLinksRemoved)"))
        if result.webhookCount > 0 {
            summary.append(Self.webhooksRow(removed: result.webhooksRemoved, total: result.webhookCount))
        }
        summary.append(.init(label: AccountDeletionCopy.credentials, value: AccountDeletionCopy.deleted))
        uiState.summary = summary
        uiState.leftovers = result.leftovers.map { Self.leftoverRow($0, accountId: account.id, providerType: account.providerType) }
    }

    private func applyOneAccountFailure(_ failure: AccountDeletionUiState.Failure, account: AccountModel) {
        uiState.resultTitle = AccountDeletionCopy.failedTitle(account.name)
        uiState.leftovers = []
        switch failure {
        case .accountKept:
            uiState.resultBody = AccountDeletionCopy.accountKeptBody
            uiState.summary = [
                .init(label: AccountDeletionCopy.cachedData, value: AccountDeletionCopy.cleared, tone: .success),
                .init(label: AccountDeletionCopy.account, value: AccountDeletionCopy.stillHere, tone: .danger),
                .init(label: AccountDeletionCopy.credentials, value: AccountDeletionCopy.kept, tone: .secondary)
            ]
        case .nothingDeleted, .resetIncomplete:
            uiState.resultBody = AccountDeletionCopy.nothingDeletedBody
            uiState.summary = []
        }
    }

    // MARK: Delete All Accounts

    func resetAllAccounts(using resetter: AppDataResetting, afterReset: @escaping @MainActor () async -> Void) async -> AppResetReport {
        guard !isBusy else {
            Log.print.notice("[AccountDeletion] A deletion is already running: reset ignored")
            return .ignored
        }
        isBusy = true
        defer { isBusy = false }

        let started = now()
        account = nil
        uiState = AccountDeletionUiState(isPresented: true, scope: .all)
        analytics.track(.screenView(.accountDeletion, parameters: [
            AnalyticsParameterKey.scope: .string(AccountDeletionUiState.Scope.all.rawValue)
        ]))
        Log.print.notice("[AccountDeletion] Deleting all accounts")

        while true {
            let attemptStarted = now()
            beginWork()
            resetAccounts = []
            resetPlans = []
            resetCurrentIndex = nil
            finishedAccountCount = 0
            resetResults = []
            resetLeftovers = []
            clearingState = .pending
            restartingState = .pending
            uiState.phase = .running
            rebuildReset()

            var reset: AppDataReset?
            do {
                reset = try await resetter.resetAll { [weak self] event in self?.handle(event) }
                clearingState = .done
            } catch {
                Log.print.error("[AccountDeletion] Reset incomplete: \(error.localizedDescription, privacy: .public)")
                clearingState = .failed
            }
            // The UI starts over (`AppResetSession`) once, after the final
            // outcome: now on success; after a failure only once the user
            // closes it (Try Again must not restart it again).
            if reset != nil {
                await restartUI(afterReset)
            }

            let warnings = resetLeftovers.count
            let outcome: AccountDeletionUiState.Outcome
            if reset == nil {
                outcome = .failed(.resetIncomplete)
            } else {
                outcome = warnings == 0 ? .success : .warning
            }
            applyResetResult(outcome: outcome)
            await holdMinimumDisplay(since: attemptStarted)
            endWork()
            uiState.phase = .finished(outcome)
            system.announce(uiState.resultTitle)

            let report = AppResetReport(reset: reset, warningCount: warnings, duration: now().timeIntervalSince(started))
            if reset != nil {
                return report
            }
            if await waitForDecision() == .close {
                // Whatever is left, the UI shows it, as before the cover.
                await restartUI(afterReset)
                hide()
                return report
            }
        }
    }

    private func restartUI(_ afterReset: @MainActor () async -> Void) async {
        restartingState = .active
        rebuildReset()
        await afterReset()
        restartingState = .done
        rebuildReset()
    }

    private func handle(_ event: AppResetProgressEvent) {
        switch event {
        case .accountsListed(let accounts):
            resetAccounts = accounts
            resetPlans = accounts.map { AccountDeletionPlan.provisional(for: $0.providerType) }
            stepStates = [:]
        case .accountStarted(let index):
            resetCurrentIndex = index
            stepStates = [:]
        case .account(let index, let event):
            guard resetPlans.indices.contains(index) else { return }
            switch event {
            case .planned(let plan):
                resetPlans[index] = plan
            case .step(let step, let state):
                stepStates[step] = state
                if state == .active, resetPlans[index].steps.contains(step) {
                    system.announce(AccountDeletionCopy.title(of: step, providerType: resetAccounts[index].providerType,
                                                              signOut: resetPlans[index].signOut))
                }
            }
        case .accountFinished(let index, let result):
            finishedAccountCount = max(finishedAccountCount, index + 1)
            if let result, resetAccounts.indices.contains(index) {
                resetResults.append(result)
                let account = resetAccounts[index]
                resetLeftovers += result.leftovers.map { Self.leftoverRow($0, accountId: account.id, providerType: account.providerType) }
            }
        case .wipeStarted:
            resetCurrentIndex = nil
            finishedAccountCount = resetAccounts.count
            clearingState = .active
            system.announce(AccountDeletionCopy.resettingTitle)
        }
        rebuildReset()
    }

    private var isInResetPhase: Bool {
        resetCurrentIndex == nil && (clearingState != .pending || resetAccounts.isEmpty)
    }

    private func rebuildReset() {
        let total = resetAccounts.count
        uiState.accounts = resetAccounts.enumerated().map { index, account in
            let status: AccountDeletionUiState.AccountRow.Status
            if index < finishedAccountCount {
                status = .deleted
            } else if index == resetCurrentIndex {
                let steps = resetPlans[index].steps
                status = .running(step: max(Self.position(of: steps.map { stepStates[$0] ?? .pending }).number, 1), of: steps.count)
            } else {
                status = .waiting
            }
            return AccountDeletionUiState.AccountRow(id: account.id, name: account.name, providerType: account.providerType, status: status)
        }

        let resetStates = [clearingState, restartingState]
        if !isInResetPhase, let index = resetCurrentIndex ?? (total > 0 ? 0 : nil) {
            let account = resetAccounts[index]
            let plan = resetPlans[index]
            uiState.eyebrow = AccountDeletionCopy.allAccountsEyebrow(index + 1, of: total)
            uiState.header = .init(title: AccountDeletionCopy.deletingTitle(account.name),
                                   subtitle: account.providerType.displayName, providerType: account.providerType)
            let states = resetCurrentIndex == nil ? [:] : stepStates
            uiState.steps = Self.rows(for: plan, known: true, states: states, providerType: account.providerType)
            let position = Self.position(of: plan.steps.map { states[$0] ?? .pending })
            uiState.stepNumber = position.number
            uiState.stepCount = plan.steps.count
        } else {
            uiState.eyebrow = total > 0 ? AccountDeletionCopy.allAccountsEyebrow(total, of: total) : nil
            uiState.header = .init(title: AccountDeletionCopy.resettingTitle, subtitle: AccountDeletionCopy.resettingSubtitle, providerType: nil)
            uiState.steps = [
                .init(id: "reset.clearing", title: AccountDeletionCopy.resetClearingTitle, detail: nil, state: clearingState),
                .init(id: "reset.restarting", title: AccountDeletionCopy.resetRestartingTitle, detail: nil, state: restartingState)
            ]
            let position = Self.position(of: resetStates)
            uiState.stepNumber = position.number
            uiState.stepCount = 2
        }

        // Overall progress: every account's steps, then the reset phase's two.
        let allSteps = resetPlans.reduce(0) { $0 + $1.steps.count } + 2
        var finished = 0
        for (index, plan) in resetPlans.enumerated() {
            if index < finishedAccountCount {
                finished += plan.steps.count
            } else if index == resetCurrentIndex {
                finished += Self.position(of: plan.steps.map { stepStates[$0] ?? .pending }).finished
            }
        }
        finished += Self.position(of: resetStates).finished
        uiState.progress = Double(finished) / Double(allSteps)
    }

    private func applyResetResult(outcome: AccountDeletionUiState.Outcome) {
        uiState.leftovers = resetLeftovers
        switch outcome {
        case .failed:
            uiState.resultTitle = AccountDeletionCopy.resetFailedTitle
            uiState.resultBody = AccountDeletionCopy.resetFailedBody
            uiState.summary = []
        case .success, .warning:
            uiState.progress = 1
            uiState.resultTitle = outcome == .success ? AccountDeletionCopy.allDeletedTitle : AccountDeletionCopy.allDeletedWithWarningTitle
            uiState.resultBody = AccountDeletionCopy.allDeletedBody
            let items = resetResults.reduce(0) { $0 + $1.itemCount }
            let webhooks = resetResults.reduce(0) { $0 + $1.webhookCount }
            let removed = resetResults.reduce(0) { $0 + $1.webhooksRemoved }
            var summary: [AccountDeletionUiState.SummaryRow] = [
                .init(label: AccountDeletionCopy.accountsDeleted, value: "\(resetAccounts.count)"),
                .init(label: AccountDeletionCopy.appsAndRepositoriesRemoved, value: "\(items)")
            ]
            if webhooks > 0 {
                summary.append(Self.webhooksRow(removed: removed, total: webhooks))
            }
            summary.append(.init(label: AccountDeletionCopy.credentials, value: AccountDeletionCopy.deleted))
            uiState.summary = summary
        }
    }

    // MARK: Shared helpers

    private func beginWork() {
        system.setIdleTimerDisabled(true)
        system.beginBackgroundWork()
    }

    private func endWork() {
        system.setIdleTimerDisabled(false)
        system.endBackgroundWork()
    }

    private func hide() {
        uiState.isPresented = false
        uiState.phase = .idle
    }

    private func holdMinimumDisplay(since start: Date) async {
        let remaining = minimumDisplay - now().timeIntervalSince(start)
        if remaining > 0 {
            await sleep(remaining)
        }
    }

    private func waitForDecision() async -> Decision {
        await withCheckedContinuation { continuation in
            decision = continuation
        }
    }

    private func resume(_ value: Decision) {
        let continuation = decision
        decision = nil
        continuation?.resume(returning: value)
    }

    /// The rows of `plan` with their states. While the plan is provisional
    /// (`known` false) no counts are shown.
    static func rows(
        for plan: AccountDeletionPlan,
        known: Bool,
        states: [AccountDeletionStep: AccountDeletionStepState],
        providerType: ProviderType
    ) -> [AccountDeletionUiState.StepRow] {
        plan.steps.map { step in
            let state = states[step] ?? .pending
            var detail = AccountDeletionCopy.detail(of: step, providerType: providerType, plan: known ? plan : nil)
            if step == .turningOffPush, state == .warning {
                detail = AccountDeletionCopy.pushWarningDetail(host: AccountDeletionCopy.pushHostName(for: providerType))
            }
            return AccountDeletionUiState.StepRow(
                id: step.rawValue,
                title: AccountDeletionCopy.title(of: step, providerType: providerType, signOut: plan.signOut),
                detail: detail,
                state: state
            )
        }
    }

    /// The 1-based number of the step running (or the last one reached),
    /// and how many steps are finished.
    static func position(of states: [AccountDeletionStepState]) -> (number: Int, finished: Int) {
        let finished = states.filter { $0 == .done || $0 == .warning }.count
        if let active = states.firstIndex(where: { $0 == .active || $0 == .failed }) {
            return (active + 1, finished)
        }
        return (min(finished, states.count), finished)
    }

    private static func webhooksRow(removed: Int, total: Int) -> AccountDeletionUiState.SummaryRow {
        AccountDeletionUiState.SummaryRow(
            label: AccountDeletionCopy.pushWebhooksRemoved,
            value: removed == total ? "\(total)" : AccountDeletionCopy.partialCount(removed, of: total),
            tone: removed == total ? .normal : .warning
        )
    }

    static func leftoverRow(_ leftover: AccountDeletionLeftover, accountId: String, providerType: ProviderType) -> AccountDeletionUiState.LeftoverRow {
        let host = AccountDeletionCopy.pushHostName(for: providerType)
        let isCodeHost = providerType.codeHost != nil
        return AccountDeletionUiState.LeftoverRow(
            leftover: leftover,
            accountId: accountId,
            providerType: providerType,
            message: AccountDeletionCopy.leftoverMessage(leftover, host: host, isCodeHost: isCodeHost),
            linkTitle: leftover.settingsURL == nil ? nil : AccountDeletionCopy.openLeftover(leftover.name, host: host)
        )
    }
}
