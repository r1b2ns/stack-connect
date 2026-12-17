import SwiftUI

/// Repository Settings' "This Account" section, after the Danger Zone:
/// "Stop Importing" (with the list's confirmation) for a repository of the
/// account's list, "Import" for one the token reaches but the list leaves
/// out. Local to StackConnect: nothing changes on the host. Owns its view
/// model (the scope is the account's, not the repository settings').
struct CodeRepositoryImportSection: View {

    @StateObject private var viewModel: CodeRepositoryImportStatusViewModel
    @Binding private var toastMessage: ToastMessage?
    @State private var isConfirming = false

    init(repository: CodeRepository, account: AccountModel, toastMessage: Binding<ToastMessage?>) {
        _viewModel = StateObject(wrappedValue: CodeRepositoryImportStatusViewModel(repository: repository, account: account))
        _toastMessage = toastMessage
    }

    private var state: CodeRepositoryImportStatusUiState { viewModel.uiState }

    var body: some View {
        Group {
            switch state.status {
            case .unknown:
                EmptyView()
            case .imported:
                buildSection {
                    buildStopImportingRow()
                }
            case .notImported:
                buildSection {
                    buildImportRow()
                }
            }
        }
        .task { await viewModel.load() }
        .onChange(of: state.toastMessage) {
            guard let message = state.toastMessage else { return }
            toastMessage = message
            viewModel.uiState.toastMessage = nil
        }
    }

    private func buildSection<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Section {
            content()
        } header: {
            Text(CodeRepositorySettingsImportCopy.header)
        } footer: {
            Text(state.status == .imported ? CodeRepositorySettingsImportCopy.importedFooter : CodeRepositorySettingsImportCopy.notImportedFooter)
        }
    }

    private func buildStopImportingRow() -> some View {
        StackTrackedButton(.stopImportingRepository, on: .codeRepositorySettings) {
            isConfirming = true
        } label: {
            buildRowLabel(NotImportedCodeRepositoriesCopy.stopImportingTitle,
                          systemImage: NotImportedCodeRepositoriesCopy.stopImportingSystemImage, tint: .red)
        }
        .disabled(state.isBusy)
        .accessibilityIdentifier("codeRepositorySettings.stopImporting")
        .alert(NotImportedCodeRepositoriesCopy.stopImportingConfirmTitle(state.repository), isPresented: $isConfirming) {
            Button(NotImportedCodeRepositoriesCopy.stopImportingTitle, role: .destructive) {
                Task { await viewModel.stopImporting() }
            }
            .accessibilityIdentifier("codeRepositorySettings.stopImportingConfirm")
            Button(NotImportedCodeRepositoriesCopy.cancel, role: .cancel) {}
        } message: {
            Text(NotImportedCodeRepositoriesCopy.stopImportingConfirmMessage)
        }
    }

    private func buildImportRow() -> some View {
        StackTrackedButton(.importRepository, on: .codeRepositorySettings) {
            Task { await viewModel.importRepository() }
        } label: {
            buildRowLabel(NotImportedCodeRepositoriesCopy.importTitle,
                          systemImage: NotImportedCodeRepositoriesCopy.systemImage, tint: .accentColor)
        }
        .disabled(state.isBusy)
        .accessibilityIdentifier("codeRepositorySettings.import")
    }

    private func buildRowLabel(_ title: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Label(title, systemImage: systemImage)
                .foregroundStyle(tint)
            Spacer(minLength: 8)
            if state.isBusy {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .contentShape(Rectangle())
    }
}

/// The section's own copy.
enum CodeRepositorySettingsImportCopy {
    static var header: String {
        String(localized: "codeRepositorySettings.import.header", defaultValue: "This Account",
               comment: "Repository Settings: header of the section about the repository in this StackConnect account's list (local, not on the host).")
    }

    static var importedFooter: String {
        String(localized: "codeRepositorySettings.import.importedFooter",
               defaultValue: "Stop Importing takes it out of this account's list and its alerts. Nothing changes on the host.",
               comment: "Repository Settings: footer under Stop Importing.")
    }

    static var notImportedFooter: String {
        String(localized: "codeRepositorySettings.import.notImportedFooter",
               defaultValue: "This repository isn't in this account's list. Import it to see it there and get its alerts.",
               comment: "Repository Settings: footer under Import, for a repository left out of this account's list.")
    }
}
