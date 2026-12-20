import SwiftUI

// MARK: - Palette

/// The merge's purple: Merge's fill (white title at 4.5:1 or more in light
/// and dark) and the merged symbol.
enum CodeMergePalette {
    static let fill = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x73 / 255, green: 0x57 / 255, blue: 0xC9 / 255, alpha: 1)
            : UIColor(red: 0x6B / 255, green: 0x4F / 255, blue: 0xBB / 255, alpha: 1)
    })
}

// MARK: - Diagram

extension CodeMergeMethod {
    /// The merge sheet's diagram for the method. Azure DevOps' "rebase and
    /// fast-forward" draws as a rebase (the replayed commits are what moves).
    var diagramKind: StackMergeDiagramKind {
        switch self {
        case .merge:       return .mergeCommit
        case .squash:      return .squash
        case .rebase:      return .rebase
        case .rebaseMerge: return .semiLinear
        case .fastForward: return .fastForward
        }
    }
}

// MARK: - Presentation

extension View {
    /// Presents `merge`'s sheet. `onBackToList` is the success state's
    /// "Back to Pull Requests": the sheet is closing, the screen pops.
    func codeMergeSheet<Merge: CodePullRequestMergeViewModelProtocol>(
        merge: Merge?,
        onBackToList: @escaping () -> Void
    ) -> some View {
        sheet(isPresented: Binding(
            get: { merge?.uiState.sheet.isPresented == true },
            set: { if !$0 { merge?.dismiss() } }
        )) {
            if let merge {
                CodePullRequestMergeSheet(viewModel: merge) {
                    merge.dismiss()
                    onBackToList()
                }
                .presentationDetents([.large])
            }
        }
    }
}

// MARK: - Sheet

/// The merge sheet (Merge board): the readiness list (Checks, Approvals,
/// Conflicts, Up to date, and any other block), the merge method the
/// repository allows with its help, the commit title / message where the
/// host takes one, "Delete Branch", the reason Merge is off, and Merge
/// (purple). Where the host lets the viewer bypass the requirements, a red
/// switch merges without them (red Merge, confirmed first). A failure keeps everything; "This token only reads" opens over
/// it; once merged, "Pull Request #47 Merged" with "Back to Pull Requests".
struct CodePullRequestMergeSheet<ViewModel: CodePullRequestMergeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onBackToList: () -> Void

    @FocusState private var isEditing: Bool

    private var state: CodePullRequestMergeUiState { viewModel.uiState }
    private var sheet: CodeMergeSheetState { state.sheet }
    private var host: CodeHostKind { state.host }
    private var detail: CodePullRequestDetail { state.detail }

    var body: some View {
        NavigationStack {
            Group {
                if let result = sheet.result {
                    buildDone(result)
                } else {
                    buildForm()
                }
            }
            .navigationTitle(CodeMergeCopy.sheetTitle(state.reference, host: host))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if sheet.result == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(CodeReviewCopy.cancel) {
                            viewModel.dismiss()
                        }
                        .disabled(sheet.isMerging)
                        .accessibilityIdentifier("codeMerge.sheet.cancel")
                    }
                }
            }
        }
        .interactiveDismissDisabled(sheet.isMerging)
        .trackScreen(.codePullRequestMerge)
        .alert(
            CodeReviewCopy.errorTitle,
            isPresented: Binding(
                get: { sheet.errorMessage != nil },
                set: { if !$0 { viewModel.dismissError() } }
            ),
            presenting: sheet.errorMessage
        ) { _ in
            if sheet.offersReload {
                Button(CodeReviewCopy.reload) {
                    Task { await viewModel.reloadAfterHeadChange() }
                }
            }
            Button(String(localized: "OK"), role: sheet.offersReload ? .cancel : nil) { viewModel.dismissError() }
        } message: { message in
            Text(message)
        }
        .codeReadOnlyTokenFlow(
            sheet.tokenFlow, host: host, purpose: .merge, account: state.account, repository: state.repository,
            onCloseSheet: { viewModel.closeReadOnlySheet(updateToken: $0) },
            onSheetDismiss: { viewModel.readOnlySheetDidDismiss() },
            onTokenUpdateFinished: { Task { await viewModel.tokenUpdateDidFinish() } }
        )
    }

    // MARK: - Form

    private func buildForm() -> some View {
        Form {
            buildReadinessSection()
            if state.offersBypass {
                buildBypassSection()
            }
            buildMethodSection()
            if state.takesMessage {
                buildCommitSection()
            }
            if state.canDeleteSourceBranch {
                buildDeleteBranchSection()
            }
        }
        .disabled(sheet.isMerging)
        .scrollDismissesKeyboard(.interactively)
        // Before the bar: set after it, the identifier would replace the
        // Merge button's and the reason's.
        .accessibilityIdentifier("codeMerge.sheet")
        .safeAreaInset(edge: .bottom) { buildMergeBar() }
    }

    private func buildReadinessSection() -> some View {
        Section {
            ForEach(state.readiness) { item in
                let copy = CodeMergeCopy.readiness(item, host: host, source: detail.sourceBranch, target: detail.targetBranch)
                StackChecklistRow(title: copy.title, detail: copy.detail, mark: Self.mark(item.mark),
                                  markLabel: CodeMergeCopy.markLabel(item.mark))
                    .accessibilityIdentifier("codeMerge.sheet.ready.\(Self.identifier(of: item.kind))")
            }
        }
    }

    /// "Merge without waiting for requirements to be met" (red), its
    /// warning once on and, on Azure DevOps, the required reason.
    @ViewBuilder
    private func buildBypassSection() -> some View {
        Section {
            StackToggleRow(icon: "exclamationmark.shield.fill", iconColor: .red, title: CodeMergeCopy.bypassToggle(host),
                           isOn: Binding(get: { sheet.bypassRules }, set: { viewModel.setBypassRules($0) }))
                .tint(.red)
                .accessibilityIdentifier("codeMerge.sheet.bypass")
            if state.isBypassing {
                StackNoteBox(text: CodeMergeCopy.bypassWarning(host), systemImage: "exclamationmark.triangle.fill", tint: .red)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .accessibilityIdentifier("codeMerge.sheet.bypassWarning")
            }
        }
        if state.requiresBypassReason {
            Section {
                TextField(CodeMergeCopy.bypassReasonPlaceholder, text: Binding(get: { sheet.bypassReason }, set: { viewModel.setBypassReason($0) }),
                          axis: .vertical)
                    .lineLimit(1...4)
                    .focused($isEditing)
                    .accessibilityIdentifier("codeMerge.sheet.bypassReason")
            } header: {
                Text(CodeMergeCopy.bypassReasonHeader)
            }
        }
    }

    @ViewBuilder
    private func buildMethodSection() -> some View {
        let methods = state.methods
        Section {
            if methods.count > 1 {
                Picker(selection: Binding(get: { sheet.method }, set: { viewModel.selectMethod($0) })) {
                    ForEach(methods, id: \.self) { method in
                        Text(CodeMergeCopy.methodTitle(method, host: host))
                            .tag(method)
                    }
                } label: {
                    Text(CodeMergeCopy.methodHeader)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .accessibilityIdentifier("codeMerge.sheet.method")
            } else {
                Text(CodeMergeCopy.methodTitle(sheet.method, host: host))
                    .accessibilityIdentifier("codeMerge.sheet.method")
            }
        } header: {
            Text(CodeMergeCopy.methodHeader)
        }
        .listSectionSpacing(8)
        // Its own card under the picker: what the method does to the
        // history, drawn; the help below says it in words (the diagram is
        // hidden from VoiceOver).
        Section {
            StackMergeMethodDiagram(kind: sheet.method.diagramKind, targetBranch: detail.targetBranch,
                                    sourceBranch: detail.sourceBranch)
                .accessibilityIdentifier("codeMerge.sheet.methodDiagram")
        } footer: {
            Text(CodeMergeCopy.methodHelp(sheet.method, host: host, target: detail.targetBranch))
                .accessibilityIdentifier("codeMerge.sheet.methodHelp")
        }
    }

    private func buildCommitSection() -> some View {
        Section {
            if state.takesTitle {
                TextField(CodeMergeCopy.commitTitlePlaceholder, text: Binding(get: { sheet.title }, set: { viewModel.setTitle($0) }))
                    .focused($isEditing)
                    .accessibilityIdentifier("codeMerge.sheet.commitTitle")
                TextField(CodeMergeCopy.commitBodyPlaceholder, text: Binding(get: { sheet.message }, set: { viewModel.setMessage($0) }),
                          axis: .vertical)
                    .lineLimit(2...6)
                    .focused($isEditing)
                    .accessibilityIdentifier("codeMerge.sheet.commitMessage")
            } else {
                TextField(CodeMergeCopy.commitMessagePlaceholder, text: Binding(get: { sheet.message }, set: { viewModel.setMessage($0) }),
                          axis: .vertical)
                    .lineLimit(2...8)
                    .focused($isEditing)
                    .accessibilityIdentifier("codeMerge.sheet.commitMessage")
            }
        } header: {
            Text(CodeMergeCopy.commitHeader)
        }
    }

    private func buildDeleteBranchSection() -> some View {
        Section {
            Toggle(isOn: Binding(get: { sheet.deleteSourceBranch || state.isDeletionHostManaged },
                                 set: { viewModel.setDeleteSourceBranch($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CodeMergeCopy.deleteBranch)
                    Text(verbatim: detail.sourceBranch)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .disabled(state.isDeletionHostManaged)
            .accessibilityIdentifier("codeMerge.sheet.deleteBranch")
        } footer: {
            if state.isDeletionHostManaged {
                Text(CodeMergeCopy.deleteBranchHostManaged)
            }
        }
    }

    /// The reason Merge is off (or that the token only reads), then Merge
    /// (red while bypassing the rules, behind a confirmation).
    private func buildMergeBar() -> some View {
        let isBypassing = state.isBypassing
        let color = isBypassing ? Color.red : CodeMergePalette.fill
        let title = isBypassing ? CodeMergeCopy.bypassConfirmTitle(host) : CodeMergeCopy.confirmTitle(sheet.method, host: host)
        return StackActionBar {
            VStack(spacing: 8) {
                if isBypassing {
                    EmptyView()
                } else if let reason = CodeMergeCopy.blockedReason(state.blocks, host: host, source: detail.sourceBranch, target: detail.targetBranch) {
                    StackNoteBox(text: reason)
                        .accessibilityIdentifier("codeMerge.sheet.reason")
                } else if state.isKnownReadOnly {
                    StackNoteBox(text: CodeMergeCopy.readOnlyNote, systemImage: "lock.fill", tint: .blue)
                        .accessibilityIdentifier("codeMerge.sheet.readOnlyNote")
                }
                Button {
                    isEditing = false
                    Task { await viewModel.merge() }
                } label: {
                    StackActionButtonLabel(title: title, color: color,
                                           style: state.canMerge || sheet.isMerging ? .filled : .disabled)
                        .opacity(sheet.isMerging ? 0 : 1)
                        .overlay {
                            if sheet.isMerging {
                                ProgressView()
                                    .tint(.white)
                            }
                        }
                        .background(sheet.isMerging ? color : .clear, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(StackActionButtonStyle())
                .disabled(!state.canMerge)
                .accessibilityIdentifier("codeMerge.sheet.merge")
                .stackConfirmationDialog(
                    CodeMergeCopy.bypassConfirmation(state.reference, target: detail.targetBranch, host: host),
                    isPresented: Binding(get: { sheet.isConfirmingBypass },
                                         set: { if !$0 { viewModel.cancelBypassConfirmation() } }),
                    onConfirm: { Task { await viewModel.confirmBypassMerge() } }
                )
            }
        }
    }

    // MARK: - Done

    private func buildDone(_ result: CodeMergeResult) -> some View {
        StackDoneState(
            systemImage: "arrow.triangle.merge",
            tint: CodeMergePalette.fill,
            title: CodeMergeCopy.doneTitle(result),
            message: CodeMergeCopy.doneMessage(result),
            buttonTitle: CodeMergeCopy.backToList(result.host),
            buttonTint: CodeMergePalette.fill,
            identifier: "codeMerge.sheet.done",
            onButton: onBackToList
        )
    }

    // MARK: - Helpers

    static func mark(_ mark: CodeMergeReadinessItem.Mark) -> StackChecklistRow.Mark {
        switch mark {
        case .ok:       return .done
        case .warning:  return .attention
        case .blocking: return .blocking
        case .unknown:  return .unknown
        case .neutral:  return .neutral
        }
    }

    static func identifier(of kind: CodeMergeReadinessItem.Kind) -> String {
        switch kind {
        case .checks:            return "checks"
        case .noChecks:          return "noChecks"
        case .checksFailing:     return "checksFailing"
        case .checksPending:     return "checksPending"
        case .approvals:         return "approvals"
        case .approvalsMissing:  return "approvalsMissing"
        case .changesRequested:  return "changesRequested"
        case .noConflicts:       return "noConflicts"
        case .conflicts:         return "conflicts"
        case .upToDate:          return "upToDate"
        case .behindTarget:      return "behindTarget"
        case .draft:             return "draft"
        case .unresolvedThreads: return "unresolvedThreads"
        case .policy:            return "policy"
        case .other:             return "other"
        case .unknown:           return "unknown"
        }
    }
}
