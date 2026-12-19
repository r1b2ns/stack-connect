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
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if uiState.scope == .all, !uiState.accounts.isEmpty {
                            buildAccounts()
                        }
                        buildSteps()
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: runningAccountId) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        proxy.scrollTo(id)
                    }
                }
            }
        } footer: {
            StackBlockingTaskFooter(text: AccountDeletionCopy.lockedFooter)
        }
    }

    private func buildAccounts() -> some View {
        StackBlockingTaskCard {
            ForEach(uiState.accounts) { account in
                HStack(spacing: 10) {
                    StackIconTile(systemName: account.providerType.iconName, color: account.providerType.color, size: 24, font: .caption)
                        .accessibilityHidden(true)
                    Text(account.name)
                        .fontWeight(isRunning(account) ? .semibold : .regular)
                        .lineLimit(1)
                    Spacer()
                    Text(account.statusText)
                        .font(.footnote)
                        .foregroundStyle(statusColor(account.status))
                }
                .frame(minHeight: 40)
                .accessibilityElement(children: .combine)
                .id(account.id)
                if account.id != uiState.accounts.last?.id {
                    Divider()
                }
            }
        }
    }

    private func buildSteps() -> some View {
        StackBlockingTaskCard {
            ForEach(uiState.steps) { step in
                StackProgressStepRow(
                    title: step.title,
                    detail: step.detail,
                    state: step.state,
                    stateDescription: AccountDeletionCopy.stateDescription(step.state),
                    showsPendingDetail: uiState.scope == .one
                )
                if step.id != uiState.steps.last?.id {
                    Divider()
                        .padding(.leading, 34)
                }
            }
        }
        .accessibilityIdentifier("accountDeletion.steps")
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
    private var runningAccountId: AccountDeletionUiState.AccountRow.ID? {
        uiState.accounts.first(where: isRunning)?.id
    }

    private func isRunning(_ account: AccountDeletionUiState.AccountRow) -> Bool {
        if case .running = account.status { return true }
        return false
    }

    private func statusColor(_ status: AccountDeletionUiState.AccountRow.Status) -> Color {
        switch status {
        case .deleted: return .green
        case .running: return .accentColor
        case .waiting: return .secondary
        }
    }
}
