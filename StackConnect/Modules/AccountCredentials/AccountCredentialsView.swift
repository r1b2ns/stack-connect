import SwiftUI

// MARK: - Factory

@MainActor
struct AccountCredentialsViewFactory {
    static func build(account: AccountModel) -> some View {
        AccountCredentialsEntry(account: account)
    }
}

// MARK: - Entry

private struct AccountCredentialsEntry: View {
    @StateObject private var coordinator = AccountCredentialsCoordinator()
    @StateObject private var viewModel: AccountCredentialsViewModel

    init(account: AccountModel) {
        _viewModel = StateObject(wrappedValue: AccountCredentialsViewModel(account: account))
    }

    var body: some View {
        AccountCredentialsView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Settings › Accounts › an account › Credentials: the values saved in the
/// Keychain for the account. Secrets stay masked until the device owner
/// authenticates; they mask again when the user leaves or the app goes to
/// the background (the view model listens for it).
struct AccountCredentialsView<ViewModel: AccountCredentialsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "Credentials", comment: "Account wizard: short name of the credentials step."))
            .navigationBarTitleDisplayMode(.inline)
            .trackScreen(.accountCredentials)
            .onAppear { viewModel.load() }
            .onDisappear { viewModel.lock() }
            .toast(message: $viewModel.uiState.toastMessage, duration: 2)
            .alert(
                String(localized: "Passcode Required", comment: "Account credentials: alert title when the device has no passcode."),
                isPresented: $viewModel.uiState.showsPasscodeRequired
            ) {
                Button(String(localized: "OK", comment: "A button that dismisses an alert."), role: .cancel) {}
            } message: {
                Text(String(localized: "Set a device passcode in the Settings app to show or copy secret keys.",
                            comment: "Account credentials: why secrets can't be revealed on a device without a passcode."))
            }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch viewModel.uiState.content {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            buildFailure(error)
        case .loaded:
            buildList()
        }
    }

    private func buildFailure(_ error: AccountCredentialsReadError) -> some View {
        ContentUnavailableView {
            Label(String(localized: "Credentials", comment: "Account wizard: short name of the credentials step."),
                  systemImage: "key.slash")
        } description: {
            Text(error.message)
        } actions: {
            StackTrackedButton(.tryAgain, on: .accountCredentials) {
                viewModel.load()
            } label: {
                Text(String(localized: "Try Again"))
            }
            .buttonStyle(.bordered)
        }
    }

    private func buildList() -> some View {
        List {
            if let notice = viewModel.uiState.notice {
                Section {
                    Label(notice.message, systemImage: "info.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if !viewModel.uiState.items.isEmpty {
                Section {
                    ForEach(viewModel.uiState.items) { item in
                        buildRow(item)
                    }
                } footer: {
                    if viewModel.uiState.hasSecrets {
                        Text(String(localized: "Secret values are hidden. Showing or copying them asks for Face ID, Touch ID or your passcode. Copied values stay on this device and clear after 2 minutes.",
                                    comment: "Account credentials: footer explaining the masking, the authentication and the clipboard."))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func buildRow(_ item: AccountCredentialItem) -> some View {
        if item.isSecret {
            StackSecretRow(
                label: item.field.title,
                revealedValue: viewModel.uiState.isRevealed(item) ? item.value : nil,
                isMultiline: item.isMultiline,
                isBusy: viewModel.uiState.isAuthenticating,
                onToggleReveal: { Task { await viewModel.toggleReveal(item.field) } },
                onCopy: { Task { await viewModel.copy(item.field) } }
            )
        } else if item.isCopyable {
            StackCopyableRow(label: item.field.title, value: item.value, isMonospaced: true, isStacked: true) {
                Task { await viewModel.copy(item.field) }
            }
        } else {
            LabeledContent(item.field.title, value: item.value)
        }
    }
}
