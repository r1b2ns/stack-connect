import SwiftUI

// MARK: - Factory

@MainActor
struct CodeNewIssueViewFactory {
    /// `onOpen` gets the issue created when "Open Issue" is tapped (the
    /// presenter closes the sheet and opens it).
    static func build(repository: CodeRepository, account: AccountModel, onOpen: @escaping (CodeIssue) -> Void) -> some View {
        CodeNewIssueEntry(repository: repository, account: account, onOpen: onOpen)
    }
}

// MARK: - Entry

private struct CodeNewIssueEntry: View {
    @StateObject private var viewModel: CodeNewIssueViewModel
    let onOpen: (CodeIssue) -> Void

    init(repository: CodeRepository, account: AccountModel, onOpen: @escaping (CodeIssue) -> Void) {
        _viewModel = StateObject(wrappedValue: CodeNewIssueViewModel(repository: repository, account: account))
        self.onOpen = onOpen
    }

    var body: some View {
        CodeNewIssueView(viewModel: viewModel, onOpen: onOpen)
    }
}

// MARK: - View

/// The New Issue / New Work Item sheet (New Issue board): Cancel, the
/// title, Create; the read-only banner when the token only reads; the
/// repository, the title, the body with Write / Preview and the Markdown
/// toolbar; labels; the assignee; the type on Azure DevOps. Then "Issue
/// #118 Created" with "Open Issue".
struct CodeNewIssueView<ViewModel: CodeNewIssueViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onOpen: (CodeIssue) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analytics) private var analytics
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case title
        case body
    }

    private var state: CodeNewIssueUiState { viewModel.uiState }
    private var host: CodeHostKind { state.repository.host }

    var body: some View {
        NavigationStack {
            Group {
                if let created = state.created {
                    buildCreated(created)
                } else {
                    buildForm()
                }
            }
            .navigationTitle(CodeIssuesCopy.newTitle(host))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
        }
        .trackScreen(.codeNewIssue)
        .task { await viewModel.load() }
        .interactiveDismissDisabled(state.isCreating)
        .alert(
            CodeIssuesCopy.createFailed,
            isPresented: Binding(get: { state.errorMessage != nil }, set: { if !$0 { viewModel.dismissError() } }),
            presenting: state.errorMessage
        ) { _ in
            Button(String(localized: "OK")) { viewModel.dismissError() }
        } message: { message in
            Text(message)
        }
        .codeReadOnlyTokenFlow(
            state.tokenFlow, host: host, purpose: .issues, account: state.account, repository: state.repository,
            onCloseSheet: { _ in },
            onSheetDismiss: {},
            onTokenUpdateFinished: { viewModel.tokenUpdateDidFinish() }
        )
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if state.created == nil {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Cancel")) { dismiss() }
                    .disabled(state.isCreating)
                    .accessibilityIdentifier("codeNewIssue.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                if state.isCreating {
                    ProgressView()
                        .accessibilityIdentifier("codeNewIssue.creating")
                } else {
                    // Tracked by the write (`create_issue`).
                    Button(CodeIssuesCopy.create) {
                        focusedField = nil
                        Task { await viewModel.create() }
                    }
                    .fontWeight(.semibold)
                    .disabled(!state.canCreate)
                    .accessibilityIdentifier("codeNewIssue.create")
                }
            }
        } else {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Done")) { dismiss() }
                    .accessibilityIdentifier("codeNewIssue.done")
            }
        }
    }

    // MARK: - Form

    private func buildForm() -> some View {
        Form {
            if state.isReadOnly {
                buildReadOnlySection()
            }
            buildMainSection()
            if state.offersLabels {
                buildLabelsSection()
            }
            buildDetailsSection()
        }
        .disabled(state.isCreating)
    }

    private func buildReadOnlySection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(CodeIssuesCopy.readOnlyTitle)
                    .font(.headline)
                Text(CodeIssuesCopy.readOnlyBanner(host))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Button(CodeIssuesCopy.updateToken) { viewModel.updateToken() }
                    .fontWeight(.semibold)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("codeNewIssue.updateToken")
            }
            .padding(.vertical, 4)
            .listRowBackground(Color.orange.opacity(0.14))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("codeNewIssue.readOnly")
        }
    }

    private func buildMainSection() -> some View {
        Section {
            LabeledContent(CodeIssuesCopy.repository) {
                Text(state.repository.fullPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .accessibilityIdentifier("codeNewIssue.repository")

            VStack(alignment: .leading, spacing: 4) {
                Text(CodeIssuesCopy.titleField)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(CodeIssuesCopy.titlePlaceholder, text: Binding(get: { state.title }, set: { viewModel.setTitle($0) }),
                          axis: .vertical)
                    .font(.headline)
                    .focused($focusedField, equals: .title)
                    .accessibilityIdentifier("codeNewIssue.title")
            }

            buildBodyToolbar()

            switch state.mode {
            case .write:
                TextEditor(text: Binding(get: { state.body }, set: { viewModel.setBody($0) }))
                    .font(.callout.monospaced())
                    .frame(minHeight: 180)
                    .focused($focusedField, equals: .body)
                    .overlay(alignment: .topLeading) {
                        if state.body.isEmpty {
                            Text(CodeIssuesCopy.description)
                                .font(.callout.monospaced())
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel(CodeIssuesCopy.description)
                    .accessibilityIdentifier("codeNewIssue.body")
            case .preview:
                Group {
                    if state.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(CodeIssuesCopy.nothingToPreview)
                            .foregroundStyle(.secondary)
                    } else {
                        StackMarkdownText(markdown: state.body, font: .body)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("codeNewIssue.preview")
            }
        }
    }

    /// Write / Preview, then Bold, Code, Task List.
    private func buildBodyToolbar() -> some View {
        HStack(spacing: 12) {
            Picker(CodeIssuesCopy.description, selection: Binding(get: { state.mode }, set: { mode in
                viewModel.setMode(mode)
                if mode == .preview { focusedField = nil }
            })) {
                Text(CodeIssuesCopy.write).tag(CodeNewIssueBodyMode.write)
                Text(CodeIssuesCopy.preview).tag(CodeNewIssueBodyMode.preview)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("codeNewIssue.mode")

            Spacer(minLength: 0)

            buildTool(.bold, systemImage: "bold", title: CodeIssuesCopy.bold, button: .issueMarkdownBold, identifier: "bold")
            buildTool(.code, systemImage: "chevron.left.forwardslash.chevron.right", title: CodeIssuesCopy.code,
                      button: .issueMarkdownCode, identifier: "code")
            buildTool(.taskList, systemImage: "checklist", title: CodeIssuesCopy.taskList, button: .issueMarkdownTaskList,
                      identifier: "taskList")
        }
        .buttonStyle(.borderless)
    }

    private func buildTool(_ tool: CodeMarkdownTool, systemImage: String, title: String, button: AnalyticsButton,
                           identifier: String) -> some View {
        StackTrackedButton(button, on: .codeNewIssue) {
            viewModel.insert(tool)
            focusedField = .body
        } label: {
            Image(systemName: systemImage)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier("codeNewIssue.\(identifier)")
    }

    private func buildLabelsSection() -> some View {
        Section {
            if state.labelOptions.isEmpty {
                if state.hasLoadedLabels {
                    Text(CodeIssuesCopy.noLabels)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            } else {
                StackFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(state.labelOptions, id: \.self) { label in
                        buildLabelChip(label)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text(CodeIssuesCopy.labels)
        }
    }

    private func buildLabelChip(_ label: CodeLabel) -> some View {
        let isSelected = state.selectedLabels.contains(label.name)
        return Button {
            viewModel.toggleLabel(label.name)
        } label: {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                }
                Text(label.name)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? label.color : .primary)
            .background(isSelected ? label.color.opacity(0.15) : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? label.color : Color(.separator)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("codeNewIssue.label.\(label.name)")
    }

    private func buildDetailsSection() -> some View {
        Section {
            if host == .azureDevOps {
                Picker(CodeIssuesCopy.type, selection: Binding(get: { state.workItemType }, set: { viewModel.setWorkItemType($0) })) {
                    ForEach(state.workItemTypes, id: \.self) { type in
                        Text(verbatim: type).tag(type)
                    }
                }
                .accessibilityIdentifier("codeNewIssue.type")
            }
            Picker(CodeIssuesCopy.assignee, selection: Binding(get: { state.assignToMe }, set: { viewModel.setAssignToMe($0) })) {
                Text(CodeIssuesCopy.noOne).tag(false)
                if let name = state.viewerName {
                    Text(CodeIssuesCopy.me(name)).tag(true)
                }
            }
            .accessibilityIdentifier("codeNewIssue.assignee")
        }
    }

    // MARK: - Created

    private func buildCreated(_ issue: CodeIssue) -> some View {
        StackDoneState(
            systemImage: "checkmark",
            tint: .green,
            title: CodeIssuesCopy.created(issue, host: host),
            message: issue.title,
            buttonTitle: CodeIssuesCopy.open(host),
            identifier: "codeNewIssue.created"
        ) {
            analytics.track(.buttonTap(.openCreatedIssue, on: .codeNewIssue))
            onOpen(issue)
        }
    }
}
