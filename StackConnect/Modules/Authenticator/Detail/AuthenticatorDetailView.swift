import SwiftUI

// MARK: - Factory

@MainActor
struct AuthenticatorDetailViewFactory {
    static func build(accountId: UUID) -> some View {
        AuthenticatorDetailEntry(accountId: accountId)
    }
}

// MARK: - Entry

private struct AuthenticatorDetailEntry: View {
    @StateObject private var viewModel: AuthenticatorDetailViewModel
    @StateObject private var ticker = AuthenticatorTicker()

    init(accountId: UUID) {
        _viewModel = StateObject(wrappedValue: AuthenticatorDetailViewModel(accountId: accountId))
    }

    var body: some View {
        AuthenticatorDetailView(viewModel: viewModel, ticker: ticker)
    }
}

// MARK: - View

struct AuthenticatorDetailView<ViewModel: AuthenticatorDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @ObservedObject var ticker: AuthenticatorTicker
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        buildContent()
            .navigationTitle(viewModel.uiState.account?.displayTitle ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if viewModel.uiState.account != nil, !viewModel.uiState.isLocked {
                    ToolbarItem(placement: .primaryAction) {
                        Button(String(localized: "Edit")) {
                            viewModel.uiState.isEditing = true
                        }
                    }
                }
            }
            .overlay {
                if viewModel.uiState.isLocked {
                    AuthenticatorLockOverlay {
                        Task { await viewModel.unlock() }
                    }
                }
            }
            .sheet(isPresented: $viewModel.uiState.isEditing) {
                if let account = viewModel.uiState.account {
                    AuthenticatorEntryViewFactory.buildEditSheet(account: account) {
                        viewModel.uiState.isEditing = false
                    }
                }
            }
            .confirmationDialog(
                String(localized: "Delete this code?", comment: "Authenticator: delete confirmation title."),
                isPresented: $viewModel.uiState.isConfirmingDelete,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Delete Code", comment: "Authenticator: destructive button that deletes a code."), role: .destructive) {
                    Task {
                        if await viewModel.delete() {
                            dismiss()
                        }
                    }
                }
                Button(String(localized: "Cancel"), role: .cancel) {}
            } message: {
                buildDeleteMessage()
            }
            .toast(message: $viewModel.uiState.toastMessage, duration: 2)
            .task { await viewModel.load() }
            .onAppear { ticker.start() }
            .onDisappear { ticker.stop() }
            .trackScreen(.authenticatorDetail)
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if let account = viewModel.uiState.account {
            List {
                buildCodeSection(account)
                if let linked = viewModel.uiState.linkedAccount {
                    buildLinkedSection(linked)
                }
                buildDetailsSection(account)
                buildDeleteSection()
            }
        } else if viewModel.uiState.hasLoaded {
            ContentUnavailableView(
                String(localized: "Code Not Found", comment: "Authenticator detail: the code was deleted."),
                systemImage: "lock.shield"
            )
        } else {
            ProgressView()
        }
    }

    private func buildCodeSection(_ account: AuthenticatorAccount) -> some View {
        let state = account.codeState(at: ticker.now)
        return Section {
            VStack(spacing: 12) {
                StackIssuerIcon(name: account.displayTitle, size: 56)
                VStack(spacing: 2) {
                    Text(account.displayTitle)
                        .font(.headline)
                    if !account.accountName.isEmpty, !account.issuer.isEmpty {
                        Text(account.accountName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                StackOTPCodeText(
                    code: state.formattedCode,
                    isWarning: state.isExpiring,
                    isMasked: viewModel.uiState.isLocked,
                    font: .system(size: 44, weight: .semibold, design: .rounded)
                )
                ProgressView(value: state.progress)
                    .tint(state.isExpiring ? .red : .accentColor)
                    .animation(.linear(duration: 1), value: state.progress)
                Text(String(localized: "New code in \(state.secondsRemaining) s", comment: "Authenticator detail: seconds before the code changes."))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(state.isExpiring ? .red : .secondary)
                Button {
                    viewModel.copyCode()
                } label: {
                    Label(String(localized: "Copy Code", comment: "Authenticator: copy the current code."), systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private func buildLinkedSection(_ linked: AccountModel) -> some View {
        Section {
            HStack(spacing: 12) {
                StackIconTile(systemName: linked.providerType.iconName, color: linked.providerType.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(linked.name)
                    Text(linked.providerType.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(String(localized: "Linked Account", comment: "Authenticator detail: section with the connected account a code is linked to."))
        }
    }

    private func buildDetailsSection(_ account: AuthenticatorAccount) -> some View {
        Section {
            LabeledContent(
                String(localized: "Type", comment: "Authenticator: the kind of one-time password."),
                value: String(localized: "Time-based (TOTP)", comment: "Authenticator: TOTP type name.")
            )
            LabeledContent(String(localized: "Algorithm", comment: "Authenticator: HMAC algorithm."), value: account.algorithm.displayName)
            LabeledContent(String(localized: "Digits", comment: "Authenticator: number of digits of a code."), value: "\(account.digits)")
            LabeledContent(String(localized: "Period", comment: "Authenticator: how long a code lasts."), value: String(localized: "\(Int(account.period)) seconds", comment: "Authenticator: a code period, e.g. 30 seconds."))
            LabeledContent(String(localized: "Date Added", comment: "Authenticator detail: when the code was added."), value: account.createdAt.formatted(date: .abbreviated, time: .shortened))
        } header: {
            Text(String(localized: "Details", comment: "Authenticator list: swipe action that opens a code's detail."))
        }
    }

    private func buildDeleteMessage() -> Text {
        let title = viewModel.uiState.account?.displayTitle ?? ""
        return Text(String(localized: "You won't be able to sign in to \(title) with this code anymore. Make sure two-factor authentication is turned off there or set up elsewhere.", comment: "Authenticator: delete confirmation message."))
    }

    private func buildDeleteSection() -> some View {
        Section {
            Button(role: .destructive) {
                viewModel.uiState.isConfirmingDelete = true
            } label: {
                Text(String(localized: "Delete Code", comment: "Authenticator: destructive button that deletes a code."))
                    .frame(maxWidth: .infinity)
            }
        }
    }
}
