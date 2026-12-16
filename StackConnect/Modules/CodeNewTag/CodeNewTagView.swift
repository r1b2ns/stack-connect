import SwiftUI

// MARK: - Factory

@MainActor
struct CodeNewTagViewFactory {
    /// `kind` is the type chosen at first (Azure DevOps' "Create Annotated
    /// Tag" passes `.annotated`). `onCreateRelease` gets the new tag's name
    /// when "Create Release with This Tag" is tapped (the presenter closes
    /// the sheet and opens New Release).
    static func build(repository: CodeRepository, account: AccountModel, kind: CodeTagKind = .annotated,
                      onCreateRelease: @escaping (String) -> Void) -> some View {
        CodeNewTagEntry(repository: repository, account: account, kind: kind, onCreateRelease: onCreateRelease)
    }
}

// MARK: - Entry

private struct CodeNewTagEntry: View {
    @StateObject private var viewModel: CodeNewTagViewModel
    let onCreateRelease: (String) -> Void

    init(repository: CodeRepository, account: AccountModel, kind: CodeTagKind, onCreateRelease: @escaping (String) -> Void) {
        _viewModel = StateObject(wrappedValue: CodeNewTagViewModel(repository: repository, account: account, kind: kind))
        self.onCreateRelease = onCreateRelease
    }

    var body: some View {
        CodeNewTagView(viewModel: viewModel, onCreateRelease: onCreateRelease)
    }
}

// MARK: - View

/// New Tag (Code › Tags "+"): Cancel, the title, Create; the read-only
/// banner; the name with version chips; the source (branch or one of its
/// recent commits); lightweight or annotated with a message; why tags can't
/// be edited. Then "Tag v2.6.1 Created" with "Create Release with This Tag"
/// on GitHub and GitLab.
struct CodeNewTagView<ViewModel: CodeNewTagViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onCreateRelease: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analytics) private var analytics
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case name
        case message
    }

    private var state: CodeNewTagUiState { viewModel.uiState }
    private var host: CodeHostKind { state.host }

    var body: some View {
        NavigationStack {
            Group {
                if let created = state.created {
                    buildCreated(created)
                } else {
                    buildForm()
                }
            }
            .navigationTitle(CodeReleaseCreationCopy.newTag)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
        }
        .trackScreen(.codeNewTag)
        .task { await viewModel.load() }
        .interactiveDismissDisabled(state.isCreating)
        .alert(
            CodeReleaseCreationCopy.createTagFailed,
            isPresented: Binding(get: { state.errorMessage != nil }, set: { if !$0 { viewModel.dismissError() } }),
            presenting: state.errorMessage
        ) { _ in
            Button(String(localized: "OK")) { viewModel.dismissError() }
        } message: { message in
            Text(message)
        }
        .codeReadOnlyTokenFlow(
            state.tokenFlow, host: host, purpose: .tags, account: state.account, repository: state.repository,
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
                    .accessibilityIdentifier("codeNewTag.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                if state.isCreating {
                    ProgressView()
                        .accessibilityIdentifier("codeNewTag.creating")
                } else {
                    // Tracked by the write (`create_tag`).
                    Button(CodeReleaseCreationCopy.create) {
                        focusedField = nil
                        Task { await viewModel.create() }
                    }
                    .fontWeight(.semibold)
                    .disabled(!state.canCreate)
                    .accessibilityIdentifier("codeNewTag.create")
                }
            }
        } else {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Done")) { dismiss() }
                    .accessibilityIdentifier("codeNewTag.done")
            }
        }
    }

    // MARK: - Form

    private func buildForm() -> some View {
        Form {
            if state.isReadOnly {
                StackReadOnlyTokenBanner(title: CodeReleaseCreationCopy.readOnlyTitle, message: CodeReleaseCreationCopy.readOnlyTags(host),
                                         buttonTitle: CodeReleaseCreationCopy.updateToken, identifier: "codeNewTag.readOnly",
                                         buttonIdentifier: "codeNewTag.updateToken") {
                    viewModel.updateToken()
                }
            }
            if let error = state.loadError {
                StackInlineErrorSection(message: error, reportContext: ErrorReportContext(
                    screen: CodeReleaseCreationCopy.newTag, account: state.account, appName: state.repository.fullPath))
            }
            buildNameSection()
            if state.isBlocked {
                CodeTagBlockedSection(host: host)
            }
            buildSourceSection()
            buildTypeSection()
        }
        .disabled(state.isCreating)
    }

    private func buildNameSection() -> some View {
        Section {
            CodeTagNameField(name: state.form.name) { viewModel.setName($0) }
                .focused($focusedField, equals: .name)
        } header: {
            StackFormHeader(title: CodeReleaseCreationCopy.nameHeader) {
                if !state.form.suggestions.isEmpty {
                    CodeVersionChips(form: state.form, screen: .codeNewTag) { viewModel.pick($0) }
                }
            }
        } footer: {
            if state.form.issue != nil {
                CodeTagNameIssueText(form: state.form)
            } else if let latest = state.form.latest {
                Text(CodeReleaseCreationCopy.suggestionFooter(latest: latest.name))
            }
        }
    }

    private func buildSourceSection() -> some View {
        Section {
            CodeBranchPickerRow(title: CodeReleaseCreationCopy.branch, branches: state.branches, selection: state.branch,
                                identifier: "codeNewTag.branch") { name in
                Task { await viewModel.selectBranch(name) }
            }

            if state.source == .commit {
                buildCommits()
            }
        } header: {
            StackFormHeader(title: CodeReleaseCreationCopy.sourceHeader) {
                Picker(CodeReleaseCreationCopy.sourceHeader, selection: Binding(get: { state.source }, set: { source in
                    Task { await viewModel.setSource(source) }
                })) {
                    Text(CodeReleaseCreationCopy.branch).tag(CodeTagSource.branch)
                    Text(CodeReleaseCreationCopy.commit).tag(CodeTagSource.commit)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("codeNewTag.source")
            }
        } footer: {
            Text(state.source == .branch ? CodeReleaseCreationCopy.branchFooter
                                         : CodeReleaseCreationCopy.commitFooter(branch: state.branch))
        }
    }

    @ViewBuilder
    private func buildCommits() -> some View {
        if state.commits.isEmpty {
            if state.isLoadingCommits {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else {
                Text(CodeReleaseCreationCopy.noCommits)
                    .foregroundStyle(.secondary)
            }
        }
        ForEach(state.commits) { commit in
            Button {
                viewModel.selectCommit(commit.sha)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(commit.title)
                            .font(.subheadline)
                            .lineLimit(1)
                        Text(verbatim: [String(commit.sha.prefix(7)),
                                        commit.date?.formatted(.relative(presentation: .named).locale(.app))]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if commit.sha == state.selectedCommitSHA {
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityAddTraits(commit.sha == state.selectedCommitSHA ? .isSelected : [])
            .accessibilityIdentifier("codeNewTag.commit.\(commit.sha.prefix(7))")
        }
    }

    @ViewBuilder
    private func buildTypeSection() -> some View {
        Section {
            if state.kind == .annotated {
                TextField(CodeReleaseCreationCopy.messagePlaceholder,
                          text: Binding(get: { state.message }, set: { viewModel.setMessage($0) }), axis: .vertical)
                    .lineLimit(4...8)
                    .focused($focusedField, equals: .message)
                    .accessibilityIdentifier("codeNewTag.message")
            }
        } header: {
            StackFormHeader(title: CodeReleaseCreationCopy.typeHeader) {
                Picker(CodeReleaseCreationCopy.typeHeader, selection: Binding(get: { state.kind }, set: { viewModel.setKind($0) })) {
                    Text(CodeReleaseCreationCopy.lightweight).tag(CodeTagKind.lightweight)
                    Text(CodeReleaseCreationCopy.annotated).tag(CodeTagKind.annotated)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("codeNewTag.kind")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 12) {
                Text(CodeReleaseCreationCopy.typeFooter(host))
                Text(CodeReleaseCreationCopy.cannotEditFooter(host))
                    .accessibilityIdentifier("codeNewTag.cannotEdit")
            }
        }
    }

    // MARK: - Created

    @ViewBuilder
    private func buildCreated(_ tag: CodeTag) -> some View {
        let message = CodeReleaseCreationCopy.tagCreatedMessage(annotated: tag.message != nil || state.kind == .annotated,
                                                                 target: state.createdTarget ?? state.targetDescription)
        if state.offersRelease {
            StackDoneState(systemImage: "checkmark", tint: .green, title: CodeReleaseCreationCopy.tagCreated(tag.name),
                           message: message, buttonTitle: CodeReleaseCreationCopy.createReleaseWithTag,
                           identifier: "codeNewTag.created") {
                analytics.track(.buttonTap(.createReleaseWithTag, on: .codeNewTag))
                onCreateRelease(tag.name)
            }
        } else {
            StackDoneState(systemImage: "checkmark", tint: .green, title: CodeReleaseCreationCopy.tagCreated(tag.name),
                           message: message, buttonTitle: String(localized: "Done"), identifier: "codeNewTag.created") {
                dismiss()
            }
        }
    }
}
