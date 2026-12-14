import SwiftUI

/// The comment composer (Files board): the line commented (or the thread
/// answered), the text, and "Add to Review" (kept pending on the device) /
/// "Send Now, Without a Review"; "Save" for a pending comment; "Send Reply"
/// for a reply. A failed send keeps the sheet and its text, with an alert
/// or, when the token only reads, "This token only reads" over it.
struct CodeReviewComposerSheet<ViewModel: CodePullRequestReviewViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let composer: CodeReviewComposer

    @State private var text: String
    @FocusState private var isEditorFocused: Bool

    init(viewModel: ViewModel, composer: CodeReviewComposer) {
        self.viewModel = viewModel
        self.composer = composer
        _text = State(initialValue: composer.initialText)
    }

    private var state: CodePullRequestReviewUiState { viewModel.uiState }
    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                buildContext()
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                        .focused($isEditorFocused)
                        .accessibilityIdentifier("codeReview.composer.text")
                } header: {
                    Text(CodeReviewCopy.field)
                }
                buildButtons()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CodeReviewCopy.cancel) {
                        viewModel.cancelComposer()
                    }
                    .accessibilityIdentifier("codeReview.composer.cancel")
                }
            }
            .disabled(state.isSending)
        }
        .onAppear { isEditorFocused = true }
        // Text typed is never swiped away: Cancel closes on purpose.
        .interactiveDismissDisabled(state.isSending || hasText)
        .alert(
            CodeReviewCopy.errorTitle,
            isPresented: Binding(
                get: { state.errorMessage != nil },
                set: { if !$0 { viewModel.dismissError() } }
            ),
            presenting: state.errorMessage
        ) { _ in
            Button(String(localized: "OK")) { viewModel.dismissError() }
        } message: { message in
            Text(message)
        }
        .codeReadOnlyTokenFlow(
            state.tokenFlow, host: state.host, purpose: .pullRequests, account: state.account, repository: state.repository,
            onCloseSheet: { viewModel.closeReadOnlySheet(updateToken: $0) },
            onSheetDismiss: { viewModel.readOnlySheetDidDismiss() },
            onTokenUpdateFinished: { Task { await viewModel.tokenUpdateDidFinish() } }
        )
    }

    private var title: String {
        switch composer.mode {
        case .newComment:  return composer.lineNumber.map(CodeReviewCopy.line) ?? CodeReviewCopy.commentTitle
        case .editPending: return CodeReviewCopy.editTitle
        case .reply:       return CodeReviewCopy.replyTitle
        }
    }

    // MARK: - Context

    @ViewBuilder
    private func buildContext() -> some View {
        if case .reply(let thread) = composer.mode, let root = thread.root {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(CodeReviewCopy.replyTo(root.author ?? CodePullRequestCopy.someone))
                        .font(.subheadline.weight(.semibold))
                    Text(verbatim: thread.comments.last?.body ?? root.body)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                .accessibilityElement(children: .combine)
            }
        }
        if let line = composer.line {
            Section {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(line.number)")
                        .foregroundStyle(.secondary)
                    // The code's indentation says nothing here.
                    Text(verbatim: line.text.trimmingCharacters(in: .whitespaces))
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: CodeDiffMetrics.fontSize, design: .monospaced))
                .listRowBackground(lineBackground(line.kind))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CodeDiffRow.accessibilityText(of: CodeDiffRow(id: 0, kind: line.kind, oldNumber: line.number,
                                                                                    newNumber: line.number, text: line.text)))
                .accessibilityIdentifier("codeReview.composer.line")
            } header: {
                if case .newComment = composer.mode {
                    EmptyView()
                } else {
                    Text(CodeReviewCopy.line(line.number))
                }
            }
        }
    }

    private func lineBackground(_ kind: CodeDiffRow.Kind) -> Color {
        switch kind {
        case .added:   return StackDiffPalette.addedBackground
        case .removed: return StackDiffPalette.removedBackground
        case .hunk:    return StackDiffPalette.hunkBackground
        case .context: return Color(.secondarySystemGroupedBackground)
        }
    }

    // MARK: - Buttons

    private func buildButtons() -> some View {
        Section {
            VStack(spacing: 10) {
                switch composer.mode {
                case .newComment:
                    buildPrimary(CodeReviewCopy.addToReview, identifier: "codeReview.composer.addToReview") {
                        await viewModel.addToReview(text)
                    }
                    buildSecondary(CodeReviewCopy.sendNow, identifier: "codeReview.composer.sendNow") {
                        await viewModel.sendNow(text)
                    }
                case .editPending:
                    buildPrimary(CodeReviewCopy.save, identifier: "codeReview.composer.save") {
                        await viewModel.addToReview(text)
                    }
                    buildSecondary(CodeReviewCopy.sendNow, identifier: "codeReview.composer.sendNow") {
                        await viewModel.sendNow(text)
                    }
                case .reply:
                    buildPrimary(CodeReviewCopy.sendReply, identifier: "codeReview.composer.sendReply") {
                        await viewModel.sendNow(text)
                    }
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } footer: {
            Text(composer.canAddToReview ? CodeReviewCopy.pendingNote : CodeReviewCopy.replyNote)
                .padding(.top, 4)
        }
    }

    private func buildPrimary(_ title: String, identifier: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            ZStack {
                Text(title)
                    .fontWeight(.semibold)
                    .opacity(state.isSending && !composer.canAddToReview ? 0 : 1)
                if state.isSending && !composer.canAddToReview {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!hasText)
        .accessibilityIdentifier(identifier)
    }

    private func buildSecondary(_ title: String, identifier: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            ZStack {
                Text(title)
                    .fontWeight(.semibold)
                    .multilineTextAlignment(.center)
                    .opacity(state.isSending ? 0 : 1)
                if state.isSending {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(!hasText)
        .accessibilityIdentifier(identifier)
    }
}
