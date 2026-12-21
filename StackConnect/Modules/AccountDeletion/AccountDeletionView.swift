import SwiftUI

// MARK: - Factory

@MainActor
struct AccountDeletionViewFactory {
    /// The cover window's content (`AccountDeletionSceneCover`), over the
    /// shared session.
    static func build(session: AccountDeletionSession = .shared) -> some View {
        AccountDeletionView(viewModel: session)
            // Same language as the rest of the app (`AppLocale`).
            .environment(\.locale, .app)
    }
}

// MARK: - View

/// The app-blocking account deletion screen: the running steps, then the
/// result (done, done with something to check, or failed). It takes the
/// whole scene; nothing underneath can be reached until it closes.
struct AccountDeletionView<ViewModel: AccountDeletionViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var uiState: AccountDeletionUiState { viewModel.uiState }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()
            if uiState.isFinished {
                buildResult()
                    .transition(.opacity)
            } else if uiState.isPresented {
                buildRunning()
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: uiState.isFinished)
        .accessibilityIdentifier("accountDeletion.screen")
    }

    // MARK: - Running

    private func buildRunning() -> some View {
        // Header + progress pinned at the top and the footer at the bottom;
        // the accounts and the steps scroll together in between, so a long
        // account list never squeezes the steps out of the screen.
        StackBlockingTaskRunningLayout {
            StackBlockingTaskHeader(iconName: uiState.header.providerType?.iconName ?? "arrow.counterclockwise",
                                    iconColor: uiState.header.providerType?.color ?? Color(.systemGray),
                                    eyebrow: uiState.eyebrow,
                                    title: uiState.header.title,
                                    subtitle: uiState.header.subtitle)
        } progress: {
            StackBlockingTaskProgress(progress: uiState.progress, counterText: uiState.stepCounterText,
                                      percentText: uiState.percentText, accessibilityIdentifier: "accountDeletion.progress")
        } content: {
            StackBlockingTaskScroll(scrollTarget: runningAccountId) {
                if uiState.scope == .all, !uiState.accounts.isEmpty {
                    StackBlockingTaskAccountsCard(rows: uiState.accounts.map(Self.row))
                }
                StackBlockingTaskStepsCard(
                    steps: uiState.steps.map { StackBlockingTaskStep(id: $0.id, title: $0.title, detail: $0.detail, state: $0.state) },
                    showsPendingDetail: uiState.scope == .one,
                    accessibilityIdentifier: "accountDeletion.steps"
                )
            }
        } footer: {
            StackBlockingTaskFooter(text: AccountDeletionCopy.lockedFooter)
        }
    }

    private static func row(_ account: AccountDeletionUiState.AccountRow) -> StackBlockingTaskAccountRow {
        let tone: StackBlockingTaskAccountRow.Tone
        switch account.status {
        case .deleted: tone = .success
        case .running: tone = .running
        case .waiting: tone = .waiting
        }
        return StackBlockingTaskAccountRow(id: account.id, name: account.name, iconName: account.providerType.iconName,
                                           iconColor: account.providerType.color, statusText: account.statusText, tone: tone)
    }

    // MARK: - Result

    private func buildResult() -> some View {
        StackBlockingTaskResultLayout(outcome: resultOutcome, title: uiState.resultTitle, message: uiState.resultBody) {
            if !uiState.summary.isEmpty {
                StackBlockingTaskSummary(rows: uiState.summary)
            }
            ForEach(uiState.leftovers) { row in
                StackBlockingTaskLeftover(message: row.message, linkTitle: row.linkTitle, url: row.leftover.settingsURL,
                                          linkIdentifier: "accountDeletion.openWebhookSettings") {
                    viewModel.openLeftover(row)
                }
            }
        } actions: {
            StackBlockingTaskActions(showsTryAgain: uiState.showsTryAgain,
                                     tryAgainTitle: AccountDeletionCopy.tryAgain,
                                     tryAgainIdentifier: "accountDeletion.tryAgain",
                                     closeTitle: uiState.primaryButtonTitle,
                                     closeIdentifier: uiState.showsTryAgain ? "accountDeletion.close" : "accountDeletion.done",
                                     onTryAgain: { viewModel.tryAgain() },
                                     onClose: { uiState.showsTryAgain ? viewModel.close() : viewModel.done() })
        }
    }

    private var resultOutcome: StackBlockingTaskOutcome? {
        switch uiState.outcome {
        case .success: return .success
        case .warning: return .warning
        case .failed:  return .failed
        case nil:      return nil
        }
    }

    // MARK: - Helpers

    /// The account being deleted right now (Delete All Accounts), kept in
    /// view while the list scrolls.
    private var runningAccountId: String? {
        uiState.accounts.first { account in
            if case .running = account.status { return true }
            return false
        }?.id
    }
}
