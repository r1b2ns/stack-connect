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
    @Environment(\.openURL) private var openURL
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
        VStack(alignment: .leading, spacing: 20) {
            buildHeader()
            buildProgress()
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
            buildFooter()
        }
        .padding(.horizontal, 20)
        .padding(.top, 32)
        .padding(.bottom, 16)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private func buildHeader() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let providerType = uiState.header.providerType {
                StackIconTile(systemName: providerType.iconName, color: providerType.color, size: 56, font: .title)
                    .accessibilityHidden(true)
            } else {
                StackIconTile(systemName: "arrow.counterclockwise", color: Color(.systemGray), size: 56, font: .title)
                    .accessibilityHidden(true)
            }
            if let eyebrow = uiState.eyebrow {
                Text(eyebrow)
                    .font(.footnote.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.orange)
            }
            Text(uiState.header.title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Text(uiState.header.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func buildProgress() -> some View {
        VStack(spacing: 6) {
            ProgressView(value: uiState.progress)
                .tint(.accentColor)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: uiState.progress)
            HStack {
                Text(uiState.stepCounterText)
                Spacer()
                Text(uiState.percentText)
                    .monospacedDigit()
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(uiState.stepCounterText)
        .accessibilityValue(uiState.percentText)
        .accessibilityIdentifier("accountDeletion.progress")
    }

    private func buildAccounts() -> some View {
        VStack(spacing: 0) {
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
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func buildSteps() -> some View {
        VStack(spacing: 0) {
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
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("accountDeletion.steps")
    }

    private func buildFooter() -> some View {
        Label(AccountDeletionCopy.lockedFooter, systemImage: "lock.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    // MARK: - Result

    private func buildResult() -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    buildResultIcon()
                    Text(uiState.resultTitle)
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(uiState.resultBody)
                        .font(.body)
                        .foregroundStyle(.secondary)
                    if !uiState.summary.isEmpty {
                        buildSummary()
                    }
                    ForEach(uiState.leftovers) { row in
                        buildLeftover(row)
                    }
                }
                .padding(.top, 48)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if uiState.showsTryAgain {
                Button {
                    viewModel.tryAgain()
                } label: {
                    Text(AccountDeletionCopy.tryAgain)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("accountDeletion.tryAgain")
            }
            if uiState.showsTryAgain {
                Button {
                    viewModel.close()
                } label: {
                    Text(uiState.primaryButtonTitle)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("accountDeletion.close")
            } else {
                Button {
                    viewModel.done()
                } label: {
                    Text(uiState.primaryButtonTitle)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("accountDeletion.done")
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func buildResultIcon() -> some View {
        switch uiState.outcome {
        case .success:
            resultSymbol("checkmark.circle.fill", color: .green)
        case .warning:
            resultSymbol("exclamationmark.triangle.fill", color: .orange)
        case .failed:
            resultSymbol("xmark.circle.fill", color: .red)
        case nil:
            EmptyView()
        }
    }

    private func resultSymbol(_ name: String, color: Color) -> some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .frame(width: 64, height: 64)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    private func buildSummary() -> some View {
        VStack(spacing: 0) {
            ForEach(uiState.summary) { row in
                HStack(spacing: 12) {
                    Text(row.label)
                    Spacer()
                    Text(row.value)
                        .foregroundStyle(toneColor(row.tone))
                        .monospacedDigit()
                }
                .frame(minHeight: 40)
                .accessibilityElement(children: .combine)
                if row.id != uiState.summary.last?.id {
                    Divider()
                }
            }
        }
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func buildLeftover(_ row: AccountDeletionUiState.LeftoverRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            StackNoteBox(text: row.message, systemImage: "exclamationmark.triangle.fill", tint: .orange)
            if let linkTitle = row.linkTitle, let url = row.leftover.settingsURL {
                Button(linkTitle) {
                    viewModel.openLeftover(row)
                    openURL(url)
                }
                .accessibilityIdentifier("accountDeletion.openWebhookSettings")
            }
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

    private func toneColor(_ tone: AccountDeletionUiState.SummaryRow.Tone) -> Color {
        switch tone {
        case .normal: return .primary
        case .success: return .green
        case .warning: return .orange
        case .danger: return .red
        case .secondary: return .secondary
        }
    }
}
