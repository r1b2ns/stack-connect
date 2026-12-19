import Combine
import Foundation

// MARK: - Request

/// "Remove Webhooks" answered in the lapse prompt: the removal screen shows
/// while a screen's `uiState.webhookRemoval` holds one.
struct PushWebhookRemovalRequest: Identifiable, Equatable {
    let id = UUID()
    let remover: any PushWebhooksRemoving

    static func == (lhs: PushWebhookRemovalRequest, rhs: PushWebhookRemovalRequest) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Protocol

@MainActor
protocol PushWebhookRemovalViewModelProtocol: ObservableObject {
    var uiState: PushWebhookRemovalUiState { get }
    /// Runs the removal once (the screen's first appearance).
    func start() async
    /// "Try Again" after a failure or with webhooks left.
    func tryAgain() async
    /// "Done" / "Close": the screen goes; the screen underneath reloads.
    func close()
    /// A leftover webhook's link tapped (the View opens the URL).
    func openLeftover(_ row: AccountDeletionUiState.LeftoverRow)
}

// MARK: - UiState

struct PushWebhookRemovalUiState: Equatable {

    enum Outcome: Equatable {
        /// Every webhook was removed (or there was none).
        case removed
        /// Some webhooks stayed on a provider.
        case someLeft
        /// The accounts couldn't be read: nothing was removed.
        case failed
    }

    enum Phase: Equatable {
        case idle
        case running
        case finished(Outcome)
    }

    struct AccountRow: Equatable, Identifiable {
        let id: String
        let name: String
        let providerType: ProviderType
        var state: StackStepState
        /// Where its webhooks are ("GitHub", "Google Cloud"), or what stayed.
        var detail: String
    }

    var phase: Phase = .idle
    var accounts: [AccountRow] = []
    /// 0…1: the accounts gone through.
    var progress: Double = 0
    var summary: [StackBlockingTaskSummaryRow] = []
    var leftovers: [AccountDeletionUiState.LeftoverRow] = []

    var isRunning: Bool { phase == .running }

    var isFinished: Bool {
        if case .finished = phase { return true }
        return false
    }

    var outcome: Outcome? {
        if case .finished(let outcome) = phase { return outcome }
        return nil
    }

    var showsTryAgain: Bool { outcome == .someLeft || outcome == .failed }

    var resultOutcome: StackBlockingTaskOutcome? {
        switch outcome {
        case .removed:  return .success
        case .someLeft: return .warning
        case .failed:   return .failed
        case nil:       return nil
        }
    }

    var resultTitle: String {
        switch outcome {
        case .removed:  return PushWebhookRemovalCopy.removedTitle
        case .someLeft: return PushWebhookRemovalCopy.someLeftTitle
        case .failed:   return PushWebhookRemovalCopy.failedTitle
        case nil:       return ""
        }
    }

    var resultBody: String {
        switch outcome {
        case .removed:  return PushWebhookRemovalCopy.removedBody
        case .someLeft: return PushWebhookRemovalCopy.someLeftBody
        case .failed:   return PushWebhookRemovalCopy.failedBody
        case nil:       return ""
        }
    }

    /// "Done" after a full removal, "Close" next to "Try Again".
    var closeTitle: String { showsTryAgain ? AccountDeletionCopy.close : AccountDeletionCopy.done }

    /// "Account 2 of 3" (the one running, or the last one gone through);
    /// "Reading your accounts…" before they are known.
    var counterText: String {
        guard !accounts.isEmpty else { return PushWebhookRemovalCopy.preparing }
        let finished = accounts.filter { $0.state != .pending && $0.state != .active }.count
        let current = accounts.contains { $0.state == .active } ? finished + 1 : max(finished, 1)
        return PushWebhookRemovalCopy.accountCounter(min(current, accounts.count), of: accounts.count)
    }

    var percentText: String {
        progress.formatted(.percent.precision(.fractionLength(0)))
    }
}

// MARK: - Implementation

/// The webhook removal screen after the push subscription lapsed: goes
/// through `PushWebhooksRemoving` account by account, then shows what was
/// removed and what stayed (the relay drops its own hooks 30 days after the
/// lapse). Keeps the screen on and asks for background time while it runs
/// (the account deletion's `AccountDeletionSystemControlling`).
@MainActor
final class PushWebhookRemovalViewModel: PushWebhookRemovalViewModelProtocol {

    @Published private(set) var uiState = PushWebhookRemovalUiState()

    private let remover: any PushWebhooksRemoving
    private let system: any AccountDeletionSystemControlling
    private let onClose: () -> Void
    /// What stayed on the providers so far: the services forget a webhook
    /// once they tried it, so a later run can't reach it and it still shows.
    private var knownLeftovers: [AccountDeletionUiState.LeftoverRow] = []
    private var removedCount = 0
    private var totalCount = 0

    init(remover: any PushWebhooksRemoving, system: (any AccountDeletionSystemControlling)? = nil,
         onClose: @escaping () -> Void) {
        self.remover = remover
        self.system = system ?? LiveAccountDeletionSystem()
        self.onClose = onClose
    }

    func start() async {
        guard uiState.phase == .idle else { return }
        await run()
    }

    func tryAgain() async {
        guard uiState.showsTryAgain else { return }
        Log.print.info("[PushWebhookRemoval] Try Again")
        await run()
    }

    func close() {
        guard uiState.isFinished else { return }
        Log.print.info("[PushWebhookRemoval] Closed")
        onClose()
    }

    func openLeftover(_ row: AccountDeletionUiState.LeftoverRow) {
        Log.print.info("[PushWebhookRemoval] Leftover webhook page opened")
    }

    // MARK: - Run

    private func run() async {
        uiState.phase = .running
        uiState.accounts = []
        uiState.progress = 0
        uiState.summary = []
        uiState.leftovers = []
        system.setIdleTimerDisabled(true)
        system.beginBackgroundWork()
        defer {
            system.setIdleTimerDisabled(false)
            system.endBackgroundWork()
        }
        do {
            let report = try await remover.removeEveryWebhook { [weak self] event in
                self?.apply(event)
            }
            finish(report)
        } catch {
            Log.print.error("[PushWebhookRemoval] Removal failed: accounts not read")
            uiState.phase = .finished(.failed)
        }
        system.announce(uiState.resultTitle)
    }

    private func apply(_ event: PushWebhookRemovalEvent) {
        switch event {
        case .planned(let accounts):
            uiState.accounts = accounts.map {
                PushWebhookRemovalUiState.AccountRow(id: $0.id, name: $0.name, providerType: $0.providerType, state: .pending,
                                                     detail: AccountDeletionCopy.pushHostName(for: $0.providerType))
            }
        case .started(let accountId):
            update(accountId) { $0.state = .active }
            system.announce(uiState.counterText)
        case .finished(let accountId, let report):
            guard let row = uiState.accounts.first(where: { $0.id == accountId }) else { return }
            let host = AccountDeletionCopy.pushHostName(for: row.providerType)
            update(accountId) {
                $0.state = report.leftovers.isEmpty ? .done : .warning
                if !report.leftovers.isEmpty { $0.detail = AccountDeletionCopy.pushWarningDetail(host: host) }
            }
            let rows = report.leftovers.map { AccountDeletionSession.leftoverRow($0, accountId: accountId, providerType: row.providerType) }
            for leftover in rows where !knownLeftovers.contains(where: { $0.id == leftover.id }) {
                knownLeftovers.append(leftover)
            }
            removedCount += report.total - report.leftovers.count
            totalCount += report.total
            let done = uiState.accounts.filter { $0.state == .done || $0.state == .warning }.count
            uiState.progress = Double(done) / Double(max(uiState.accounts.count, 1))
        }
    }

    private func update(_ accountId: String, _ change: (inout PushWebhookRemovalUiState.AccountRow) -> Void) {
        guard let index = uiState.accounts.firstIndex(where: { $0.id == accountId }) else { return }
        change(&uiState.accounts[index])
    }

    private func finish(_ report: PushHookRemovalReport) {
        uiState.progress = 1
        uiState.leftovers = knownLeftovers
        // Across tries: everything tried, and what still stays.
        let total = max(totalCount, removedCount + knownLeftovers.count)
        uiState.summary = [StackBlockingTaskSummaryRow(
            label: AccountDeletionCopy.pushWebhooksRemoved,
            value: knownLeftovers.isEmpty ? "\(removedCount)" : AccountDeletionCopy.partialCount(removedCount, of: total),
            tone: knownLeftovers.isEmpty ? .normal : .warning
        )]
        uiState.phase = .finished(knownLeftovers.isEmpty ? .removed : .someLeft)
        Log.print.info("[PushWebhookRemoval] Finished: \(report.total - report.leftovers.count) of \(report.total) removed, \(self.knownLeftovers.count) left")
    }
}
