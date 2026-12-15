import SwiftUI

/// The fork sheet (Main board): Destination (account, organizations /
/// groups / projects; the owner disabled on GitHub), Fork (name, "Default
/// Branch Only"), Create Fork; then "Creating Fork…", "Fork Created" with
/// "Open Fork", or the failure with Try Again.
struct CodeForkSheet<ViewModel: CodeForkViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onClose: () -> Void
    let onOpenFork: (CodeRepository) -> Void

    @FocusState private var isEditingName: Bool

    private var state: CodeForkUiState { viewModel.uiState }

    var body: some View {
        NavigationStack {
            buildContent()
                .navigationTitle(CodeRepositoryActionsCopy.forkTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        buildCloseButton()
                    }
                }
        }
        .interactiveDismissDisabled(state.isBusy)
        .task { await viewModel.load() }
        .trackScreen(.codeFork)
        .codeReadOnlyTokenFlow(
            state.tokenFlow, host: state.host, purpose: .discovery, account: viewModel.account,
            repository: state.repository,
            onCloseSheet: { viewModel.closeReadOnlySheet(updateToken: $0) },
            onSheetDismiss: { viewModel.readOnlySheetDidDismiss() },
            onTokenUpdateFinished: { viewModel.tokenUpdateDidFinish() }
        )
    }

    @ViewBuilder
    private func buildCloseButton() -> some View {
        switch state.phase {
        case .done:
            Button(String(localized: "OK"), action: onClose)
                .accessibilityIdentifier("codeFork.close")
        default:
            Button(CodeCIActionsCopy.cancel, action: onClose)
                .disabled(state.isBusy)
                .accessibilityIdentifier("codeFork.cancel")
        }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch state.phase {
        case .form:
            buildForm()
        case .creating:
            buildCreating()
        case .done(let fork):
            StackDoneState(systemImage: "checkmark", tint: .green, title: CodeRepositoryActionsCopy.doneTitle,
                           message: fork.fullPath, buttonTitle: CodeRepositoryActionsCopy.openFork,
                           identifier: "codeFork.done") {
                viewModel.trackOpenFork()
                onOpenFork(fork)
            }
        case .failed(let message):
            buildFailed(message)
        }
    }

    // MARK: - Form

    private func buildForm() -> some View {
        Form {
            buildDestinationSection()
            buildForkSection()
            buildCreateSection()
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("codeFork.sheet")
    }

    @ViewBuilder
    private func buildDestinationSection() -> some View {
        Section {
            if let error = state.destinationsError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("codeFork.destinationsError")
                Button(CodeRepositoryActionsCopy.tryAgain) {
                    Task { await viewModel.load() }
                }
                .accessibilityIdentifier("codeFork.destinationsRetry")
            } else if !state.hasLoadedDestinations || state.isLoadingDestinations {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if state.destinations.isEmpty {
                Text(CodeRepositoryActionsCopy.noDestinations)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.destinations) { destination in
                    buildDestinationRow(destination)
                }
            }
        } header: {
            Text(CodeRepositoryActionsCopy.destination)
        } footer: {
            if let footer = CodeRepositoryActionsCopy.destinationsFooter(state.host, hasDisabled: state.hasDisabledDestination) {
                Text(footer)
                    .accessibilityIdentifier("codeFork.note")
            }
        }
    }

    private func buildDestinationRow(_ destination: CodeForkDestination) -> some View {
        let isSelected = state.selectedId == destination.id
        return Button {
            viewModel.trackDestination(destination)
            viewModel.select(destination)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: destination.name)
                        .foregroundStyle(destination.isDisabled ? .secondary : .primary)
                    Text(CodeRepositoryActionsCopy.destinationNote(destination, host: state.host))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(destination.isDisabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("codeFork.destination.\(destination.name)")
    }

    private func buildForkSection() -> some View {
        Section {
            LabeledContent(CodeRepositoryActionsCopy.name) {
                TextField(CodeRepositoryActionsCopy.name, text: Binding(get: { state.name }, set: { viewModel.setName($0) }))
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isEditingName)
                    .submitLabel(.done)
                    .accessibilityIdentifier("codeFork.name")
            }
            if state.supportsDefaultBranchOnly {
                Toggle(isOn: Binding(get: { state.defaultBranchOnly }, set: { isOn in
                    viewModel.trackDefaultBranchOnly(isOn)
                    viewModel.setDefaultBranchOnly(isOn)
                })) {
                    Text(CodeRepositoryActionsCopy.defaultBranchOnly)
                }
                .accessibilityIdentifier("codeFork.defaultBranchOnly")
            }
        } header: {
            Text(CodeRepositoryActionsCopy.forkSection)
        } footer: {
            if let path = state.forkPath {
                Text(CodeRepositoryActionsCopy.createsPath(path))
                    .accessibilityIdentifier("codeFork.path")
            }
        }
    }

    private func buildCreateSection() -> some View {
        Section {
            Button {
                isEditingName = false
                viewModel.trackCreate()
                viewModel.create()
            } label: {
                Text(CodeRepositoryActionsCopy.forkTitle)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!state.canCreate)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("codeFork.create")
        } footer: {
            Text(CodeRepositoryActionsCopy.needsWrites)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Creating

    private func buildCreating() -> some View {
        VStack(spacing: 12) {
            Spacer()
            ProgressView()
                .controlSize(.large)
            Text(CodeRepositoryActionsCopy.creatingTitle)
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            Text(CodeRepositoryActionsCopy.creatingMessage(state.host))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("codeFork.creating")
    }

    // MARK: - Failed

    private func buildFailed(_ message: String) -> some View {
        ContentUnavailableView {
            Label(CodeRepositoryActionsCopy.failedTitle, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
                .accessibilityIdentifier("codeFork.failedMessage")
        } actions: {
            Button {
                viewModel.trackCreate()
                viewModel.create()
            } label: {
                Text(CodeRepositoryActionsCopy.tryAgain)
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("codeFork.retry")
            Button(CodeRepositoryActionsCopy.editFork) {
                viewModel.editAfterFailure()
            }
            .accessibilityIdentifier("codeFork.edit")
        }
        .background(Color(.systemGroupedBackground))
        .accessibilityIdentifier("codeFork.failed")
    }
}
