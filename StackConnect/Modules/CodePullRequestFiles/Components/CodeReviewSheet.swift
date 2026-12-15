import SwiftUI

// MARK: - Presentation

extension View {
    /// Presents `review`'s review sheet when the screen `presenterId` opened
    /// it (the detail, the files and the diffs share one review state in one
    /// navigation stack: only the screen that asked presents it).
    /// `onOpenComment` is a pending comment tapped: the sheet is closing,
    /// the screen opens its file.
    func codeReviewSheet<Review: CodePullRequestReviewViewModelProtocol>(
        review: Review?,
        presenterId: UUID,
        onOpenComment: @escaping (CodeReviewDraftComment) -> Void
    ) -> some View {
        sheet(isPresented: Binding(
            get: { review?.uiState.submit.presenterId == presenterId },
            set: { if !$0 { review?.dismissReview() } }
        )) {
            if let review {
                CodeReviewSheet(viewModel: review) { comment in
                    review.dismissReview()
                    onOpenComment(comment)
                }
                .presentationDetents([.large])
            }
        }
    }
}

// MARK: - Palette

/// The verdicts' colours: text and radio (`tint`, readable on the grouped
/// background in light and dark), Submit's fill (`fill`, white text on it
/// at 4.5:1 or more).
enum CodeReviewPalette {

    static func tint(_ verdict: CodeReviewSubmissionVerdict) -> Color {
        switch verdict {
        case .comment:        return .accentColor
        case .approve, .approveWithSuggestions: return StackDiffPalette.addedText
        case .waitForAuthor:  return .orange
        case .requestChanges: return StackDiffPalette.removedText
        }
    }

    /// The Sent state's symbol: Approve a check, Comment a speech bubble,
    /// Request Changes / Reject an exclamation mark (never a green check).
    static func sentSymbol(_ verdict: CodeReviewSubmissionVerdict) -> String {
        switch verdict {
        case .comment:        return "text.bubble.fill"
        case .approve, .approveWithSuggestions: return "checkmark"
        case .waitForAuthor:  return "clock"
        case .requestChanges: return "exclamationmark"
        }
    }

    static func fill(_ verdict: CodeReviewSubmissionVerdict) -> Color {
        switch verdict {
        case .comment:        return .accentColor
        case .approve, .approveWithSuggestions: return dynamic(light: 0x0B7A43, dark: 0x17804A)
        // White text at 4.5:1 or more on both.
        case .waitForAuthor:  return dynamic(light: 0x9A4D00, dark: 0xA35200)
        case .requestChanges: return dynamic(light: 0xB42318, dark: 0xC4342A)
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                           blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        })
    }
}

// MARK: - Sheet

/// The review sheet (Review board): the pending comments (a tap opens the
/// file, a swipe deletes), the summary (kept on the device as it's typed),
/// the verdict Comment / Approve / Request Changes (Azure DevOps: Reject)
/// with its help and the host's note, and Submit coloured by the verdict.
/// A failure keeps everything in the sheet; "This token only reads" opens
/// over it; once sent, "Review Sent".
struct CodeReviewSheet<ViewModel: CodePullRequestReviewViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onOpenComment: (CodeReviewDraftComment) -> Void

    @State private var summary: String
    @FocusState private var isSummaryFocused: Bool

    init(viewModel: ViewModel, onOpenComment: @escaping (CodeReviewDraftComment) -> Void) {
        self.viewModel = viewModel
        self.onOpenComment = onOpenComment
        _summary = State(initialValue: viewModel.uiState.draft.summary)
    }

    private var state: CodePullRequestReviewUiState { viewModel.uiState }
    private var submit: CodeReviewSubmitState { state.submit }
    private var host: CodeHostKind { state.host }

    var body: some View {
        NavigationStack {
            Group {
                if let result = submit.result {
                    buildSent(result)
                } else {
                    buildForm()
                }
            }
            .navigationTitle(CodeReviewCopy.sheetTitle(host.pullRequestReference(state.detail.number)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if submit.result == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(CodeReviewCopy.cancel) {
                            viewModel.dismissReview()
                        }
                        .disabled(submit.isSubmitting)
                        .accessibilityIdentifier("codeReview.sheet.cancel")
                    }
                }
            }
        }
        .interactiveDismissDisabled(submit.isSubmitting)
        .trackScreen(.codePullRequestReview)
        .alert(
            CodeReviewCopy.errorTitle,
            isPresented: Binding(
                get: { submit.errorMessage != nil },
                set: { if !$0 { viewModel.dismissReviewError() } }
            ),
            presenting: submit.errorMessage
        ) { _ in
            if submit.offersReload {
                Button(CodeReviewCopy.reload) {
                    Task { await viewModel.reloadAfterHeadChange() }
                }
            }
            Button(String(localized: "OK"), role: submit.offersReload ? .cancel : nil) { viewModel.dismissReviewError() }
        } message: { message in
            Text(message)
        }
        .codeReadOnlyTokenFlow(
            submit.tokenFlow, host: host, purpose: .review, account: state.account, repository: state.repository,
            onCloseSheet: { viewModel.closeReadOnlySheet(.review, updateToken: $0) },
            onSheetDismiss: { viewModel.readOnlySheetDidDismiss(.review) },
            onTokenUpdateFinished: { Task { await viewModel.tokenUpdateDidFinish(.review) } }
        )
    }

    // MARK: - Form

    private func buildForm() -> some View {
        Form {
            buildPendingSection()
            buildSummarySection()
            buildVerdictSection()
        }
        .disabled(submit.isSubmitting)
        .scrollDismissesKeyboard(.interactively)
        // Before the bar: set after it, the identifier would replace the
        // Submit button's.
        .accessibilityIdentifier("codeReview.sheet")
        .safeAreaInset(edge: .bottom) { buildSubmitBar() }
    }

    @ViewBuilder
    private func buildPendingSection() -> some View {
        let comments = state.sortedPendingComments
        Section {
            if comments.isEmpty {
                Text(CodeReviewCopy.noPending)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codeReview.sheet.noPending")
            }
            ForEach(comments) { comment in
                buildPendingRow(comment)
            }
        } header: {
            if !comments.isEmpty {
                Text(CodeReviewCopy.pendingHeader(comments.count))
            }
        }
    }

    private func buildPendingRow(_ comment: CodeReviewDraftComment) -> some View {
        Button {
            onOpenComment(comment)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: CodeReviewCopy.pendingLocation(comment.position))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: comment.body)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                Task { await viewModel.deletePending(comment, on: .codePullRequestReview) }
            } label: {
                Label(CodeReviewCopy.delete, systemImage: "trash")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: CodeReviewCopy.delete) {
            Task { await viewModel.deletePending(comment, on: .codePullRequestReview) }
        }
        .accessibilityIdentifier("codeReview.sheet.pending.\(comment.id)")
    }

    private func buildSummarySection() -> some View {
        Section {
            TextField(CodeReviewCopy.summaryPlaceholder(host), text: $summary, axis: .vertical)
                .lineLimit(3...8)
                .focused($isSummaryFocused)
                .onChange(of: summary) { _, text in viewModel.setSummary(text) }
                .accessibilityIdentifier("codeReview.sheet.summary")
        } header: {
            Text(CodeReviewCopy.summaryHeader)
        }
    }

    private func buildVerdictSection() -> some View {
        let selected = state.selectedVerdict
        return Section {
            ForEach(CodeReviewSubmissionVerdict.sheetOrder(for: host), id: \.self) { verdict in
                let isAvailable = state.isAvailable(verdict)
                StackRadioRow(
                    title: CodeReviewCopy.verdictTitle(verdict, host: host),
                    help: CodeReviewCopy.verdictHelp(verdict, host: host, isAvailable: isAvailable),
                    tint: CodeReviewPalette.tint(verdict),
                    isSelected: selected == verdict,
                    isEnabled: isAvailable
                ) {
                    viewModel.selectVerdict(verdict)
                }
                .accessibilityIdentifier("codeReview.sheet.verdict.\(verdict.rawValue)")
            }
        } header: {
            Text(CodeReviewCopy.verdictHeader)
        } footer: {
            if let note = CodeReviewCopy.hostNote(host, verdict: selected) {
                Text(note)
                    .accessibilityIdentifier("codeReview.sheet.hostNote")
            }
        }
    }

    private func buildSubmitBar() -> some View {
        let verdict = state.selectedVerdict
        return StackActionBar {
            Button {
                isSummaryFocused = false
                Task { await viewModel.submitReview() }
            } label: {
                // Off: a readable grey (not a faded fill), as Merge.
                StackActionButtonLabel(title: CodeReviewCopy.submitTitle(verdict, host: host), color: CodeReviewPalette.fill(verdict),
                                       style: state.canSubmit || submit.isSubmitting ? .filled : .disabled)
                    .opacity(submit.isSubmitting ? 0 : 1)
                    .overlay {
                        if submit.isSubmitting {
                            ProgressView()
                                .tint(.white)
                        }
                    }
                    .background(submit.isSubmitting ? CodeReviewPalette.fill(verdict) : .clear, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(StackActionButtonStyle())
            .disabled(!state.canSubmit)
            .accessibilityIdentifier("codeReview.sheet.submit")
        }
    }

    // MARK: - Sent

    /// "Review Sent" with the verdict's symbol and colour (a check for
    /// Approve, a speech bubble for Comment, an exclamation mark for Request
    /// Changes / Reject).
    private func buildSent(_ result: CodeReviewSubmitResult) -> some View {
        StackDoneState(
            systemImage: CodeReviewPalette.sentSymbol(result.verdict),
            tint: CodeReviewPalette.tint(result.verdict),
            title: CodeReviewCopy.sentTitle,
            message: CodeReviewCopy.sentMessage(result),
            buttonTitle: CodeReviewCopy.done,
            identifier: "codeReview.sheet.sent"
        ) {
            viewModel.dismissReview()
        }
    }
}
