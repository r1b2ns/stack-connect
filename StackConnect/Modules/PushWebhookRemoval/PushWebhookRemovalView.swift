import SwiftUI

// MARK: - Presentation

extension View {
    /// The webhook removal screen, full screen, while `request` is set: it
    /// can't be swiped away, only its own Done / Close closes it, which runs
    /// `onClosed` (the screen underneath clears `request` and reloads).
    func pushWebhookRemovalCover(_ request: PushWebhookRemovalRequest?, onClosed: @escaping () -> Void) -> some View {
        fullScreenCover(item: Binding(get: { request }, set: { _ in })) { request in
            PushWebhookRemovalViewFactory.build(request: request, onClose: onClosed)
        }
    }
}

// MARK: - Factory

@MainActor
struct PushWebhookRemovalViewFactory {
    static func build(request: PushWebhookRemovalRequest, onClose: @escaping () -> Void) -> some View {
        PushWebhookRemovalEntry(request: request, onClose: onClose)
    }
}

// MARK: - Entry

private struct PushWebhookRemovalEntry: View {
    @StateObject private var viewModel: PushWebhookRemovalViewModel

    init(request: PushWebhookRemovalRequest, onClose: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: PushWebhookRemovalViewModel(remover: request.remover, onClose: onClose))
    }

    var body: some View {
        PushWebhookRemovalView(viewModel: viewModel)
            .interactiveDismissDisabled()
            .task { await viewModel.start() }
    }
}

// MARK: - View

/// After the push subscription lapsed, "Remove Webhooks": the accounts gone
/// through one by one, then the result (all removed, some left with what to
/// check, or failed). Same look as the account deletion screen
/// (`StackBlockingTask*`).
struct PushWebhookRemovalView<ViewModel: PushWebhookRemovalViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var uiState: PushWebhookRemovalUiState { viewModel.uiState }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()
            if uiState.isFinished {
                buildResult()
                    .transition(.opacity)
            } else {
                buildRunning()
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: uiState.isFinished)
        .accessibilityIdentifier("pushWebhookRemoval.screen")
    }

    // MARK: - Running

    private func buildRunning() -> some View {
        StackBlockingTaskRunningLayout {
            StackBlockingTaskHeader(iconName: "bell.slash.fill", iconColor: .orange,
                                    title: PushWebhookRemovalCopy.title, subtitle: PushWebhookRemovalCopy.subtitle)
        } progress: {
            StackBlockingTaskProgress(progress: uiState.progress, counterText: uiState.counterText,
                                      percentText: uiState.percentText, accessibilityIdentifier: "pushWebhookRemoval.progress")
        } content: {
            ScrollView {
                if !uiState.accounts.isEmpty {
                    buildAccounts()
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        } footer: {
            StackBlockingTaskFooter(text: AccountDeletionCopy.lockedFooter)
        }
    }

    private func buildAccounts() -> some View {
        StackBlockingTaskCard {
            ForEach(uiState.accounts) { account in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    StackIconTile(systemName: account.providerType.iconName, color: account.providerType.color, size: 24, font: .caption)
                        .accessibilityHidden(true)
                    StackProgressStepRow(title: account.name, detail: account.detail, state: account.state,
                                         stateDescription: AccountDeletionCopy.stateDescription(account.state))
                }
                if account.id != uiState.accounts.last?.id {
                    Divider()
                        .padding(.leading, 34)
                }
            }
        }
        .accessibilityIdentifier("pushWebhookRemoval.accounts")
    }

    // MARK: - Result

    private func buildResult() -> some View {
        StackBlockingTaskResultLayout(outcome: uiState.resultOutcome, title: uiState.resultTitle, message: uiState.resultBody) {
            if !uiState.summary.isEmpty {
                StackBlockingTaskSummary(rows: uiState.summary)
            }
            ForEach(uiState.leftovers) { row in
                StackBlockingTaskLeftover(message: row.message, linkTitle: row.linkTitle, url: row.leftover.settingsURL,
                                          linkIdentifier: "pushWebhookRemoval.openWebhookSettings") {
                    viewModel.openLeftover(row)
                }
            }
        } actions: {
            StackBlockingTaskActions(showsTryAgain: uiState.showsTryAgain,
                                     tryAgainTitle: AccountDeletionCopy.tryAgain,
                                     tryAgainIdentifier: "pushWebhookRemoval.tryAgain",
                                     closeTitle: uiState.closeTitle,
                                     closeIdentifier: uiState.showsTryAgain ? "pushWebhookRemoval.close" : "pushWebhookRemoval.done",
                                     onTryAgain: { Task { await viewModel.tryAgain() } },
                                     onClose: { viewModel.close() })
        }
    }
}
