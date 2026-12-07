import SwiftUI

// MARK: - Factory

@MainActor
struct AuthenticatorImportPreviewViewFactory {
    /// `presentation`: `.pushed` (system Back, no Cancel) or `.stackRoot`
    /// (Cancel).
    static func build(
        result: AuthenticatorImportResult,
        source: AuthenticatorImportSource,
        presentation: AuthenticatorImportPreviewPresentation
    ) -> some View {
        AuthenticatorImportPreviewEntry(result: result, source: source, presentation: presentation)
    }
}

// MARK: - Entry

private struct AuthenticatorImportPreviewEntry: View {
    @StateObject private var viewModel: AuthenticatorImportPreviewViewModel

    init(result: AuthenticatorImportResult, source: AuthenticatorImportSource, presentation: AuthenticatorImportPreviewPresentation) {
        _viewModel = StateObject(wrappedValue: AuthenticatorImportPreviewViewModel(
            result: result,
            source: source,
            presentation: presentation
        ))
    }

    var body: some View {
        AuthenticatorImportPreviewView(viewModel: viewModel)
    }
}

// MARK: - View

/// The codes an import found (Google Authenticator export or Bitwarden file):
/// pick the ones to add; codes already saved and unsupported entries are
/// listed but can't be picked.
struct AuthenticatorImportPreviewView<ViewModel: AuthenticatorImportPreviewViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: AuthenticatorAddCoordinator

    var body: some View {
        List {
            buildCodesSection()
            if !viewModel.uiState.skipped.isEmpty {
                buildSkippedSection()
            }
        }
        .navigationTitle(viewModel.uiState.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if viewModel.uiState.showsCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { coordinator.finish() }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            buildImportButton()
        }
        .alert(
            viewModel.uiState.title,
            isPresented: buildErrorBinding(),
            presenting: viewModel.uiState.errorMessage
        ) { _ in
            Button(String(localized: "OK")) {}
        } message: { message in
            Text(message)
        }
        .onAppear { viewModel.load() }
        .trackScreen(.authenticatorImportPreview)
    }

    // MARK: - Sections

    @ViewBuilder
    private func buildCodesSection() -> some View {
        Section {
            if viewModel.uiState.candidates.isEmpty {
                Text(String(localized: "No codes can be imported.", comment: "Authenticator import preview: every entry found was skipped."))
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.uiState.candidates) { candidate in
                StackTrackedButton(.select, on: .authenticatorImportPreview) {
                    viewModel.toggle(candidate.id)
                } label: {
                    StackSelectableRow(
                        title: candidate.title,
                        subtitle: candidate.subtitle,
                        isSelected: candidate.isSelected,
                        note: candidate.isDuplicate ? String(localized: "Already added") : nil
                    ) {
                        StackIssuerIcon(name: candidate.title, size: 32)
                    }
                }
                .disabled(candidate.isDuplicate)
                .accessibilityIdentifier("authenticator.import.row.\(candidate.title)")
            }
        } header: {
            HStack {
                Text(String(localized: "Codes found", comment: "Authenticator import preview: section of the codes that can be imported."))
                Spacer()
                if viewModel.uiState.selectableCount > 1 {
                    Button(viewModel.uiState.areAllSelected ? String(localized: "Select None") : String(localized: "Select All")) {
                        viewModel.setAllSelected(!viewModel.uiState.areAllSelected)
                    }
                    .font(.footnote)
                    .textCase(nil)
                }
            }
        } footer: {
            Text(String(localized: "Imported codes go to Other services. Link one to an account later with Edit.", comment: "Authenticator import preview: where imported codes land."))
        }
    }

    private func buildSkippedSection() -> some View {
        Section {
            ForEach(Array(viewModel.uiState.skipped.enumerated()), id: \.offset) { _, skip in
                StackChecklistRow(title: skip.title, detail: skip.message, isSatisfied: false)
            }
        } header: {
            Text(String(localized: "Skipped", comment: "Authenticator import preview: section of the entries that can't be imported."))
        }
    }

    private func buildImportButton() -> some View {
        StackTrackedButton(.confirmImport, on: .authenticatorImportPreview) {
            Task {
                if let count = await viewModel.importSelected() {
                    coordinator.finishImport(count: count)
                }
            }
        } label: {
            Group {
                if viewModel.uiState.isImporting {
                    ProgressView()
                } else {
                    Text(viewModel.uiState.importButtonTitle)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!viewModel.uiState.canImport)
        .padding()
        .background(.bar)
        .accessibilityIdentifier("authenticator.import.confirm")
    }

    private func buildErrorBinding() -> Binding<Bool> {
        Binding(
            get: { viewModel.uiState.errorMessage != nil },
            set: { if !$0 { viewModel.uiState.errorMessage = nil } }
        )
    }
}
