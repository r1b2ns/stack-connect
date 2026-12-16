import SwiftUI

// MARK: - Factory

@MainActor
struct CodeNewReleaseViewFactory {
    /// `prefilledTag` picks that existing tag (New Tag's "Create Release
    /// with This Tag"). `onOpen` gets the release when "Open Release" is
    /// tapped; `onCreateTag` is Azure DevOps' "Create Annotated Tag" (the
    /// presenter closes the sheet and opens them).
    static func build(repository: CodeRepository, account: AccountModel, prefilledTag: String? = nil,
                      onOpen: @escaping (CodeRelease) -> Void, onCreateTag: @escaping () -> Void) -> some View {
        CodeNewReleaseEntry(repository: repository, account: account, prefilledTag: prefilledTag, onOpen: onOpen,
                            onCreateTag: onCreateTag)
    }
}

// MARK: - Entry

private struct CodeNewReleaseEntry: View {
    @StateObject private var viewModel: CodeNewReleaseViewModel
    let onOpen: (CodeRelease) -> Void
    let onCreateTag: () -> Void

    init(repository: CodeRepository, account: AccountModel, prefilledTag: String?, onOpen: @escaping (CodeRelease) -> Void,
         onCreateTag: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: CodeNewReleaseViewModel(repository: repository, account: account,
                                                                       prefilledTag: prefilledTag))
        self.onOpen = onOpen
        self.onCreateTag = onCreateTag
    }

    var body: some View {
        CodeNewReleaseView(viewModel: viewModel, onOpen: onOpen, onCreateTag: onCreateTag)
    }
}

// MARK: - View

/// New Release: Cancel / Back, "New Release" over "Step 2 of 4 · Notes";
/// the step bar, the read-only banner, the step, its primary button. Then
/// "Release v2.6.1 Published" with "Open Release". Azure DevOps: the "no
/// releases" empty state with "Create Annotated Tag".
struct CodeNewReleaseView<ViewModel: CodeNewReleaseViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onOpen: (CodeRelease) -> Void
    let onCreateTag: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analytics) private var analytics

    private var state: CodeNewReleaseUiState { viewModel.uiState }
    private var host: CodeHostKind { state.host }

    var body: some View {
        NavigationStack {
            Group {
                if state.isUnsupportedHost {
                    buildAzureEmptyState()
                } else if let release = state.published {
                    buildPublished(release)
                } else {
                    buildStep()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
        }
        .trackScreen(.codeNewRelease)
        .task { await viewModel.load() }
        .interactiveDismissDisabled(state.isPublishing)
        .alert(
            state.errorTitle,
            isPresented: Binding(get: { state.errorMessage != nil }, set: { if !$0 { viewModel.dismissError() } }),
            presenting: state.errorMessage
        ) { _ in
            Button(String(localized: "OK")) { viewModel.dismissError() }
        } message: { message in
            Text(message)
        }
        .codeReadOnlyTokenFlow(
            state.tokenFlow, host: host, purpose: .releases, account: state.account, repository: state.repository,
            onCloseSheet: { _ in },
            onSheetDismiss: {},
            onTokenUpdateFinished: { viewModel.tokenUpdateDidFinish() }
        )
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(CodeReleaseCreationCopy.newRelease)
                    .font(.headline)
                if !state.isUnsupportedHost, state.published == nil {
                    Text(CodeReleaseCreationCopy.stepLabel(state.step))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeNewRelease.stepLabel")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
        if state.published != nil {
            ToolbarItem(placement: .confirmationAction) {
                Button(String(localized: "Done")) { dismiss() }
                    .accessibilityIdentifier("codeNewRelease.done")
            }
        } else if state.step != .tag, !state.isUnsupportedHost {
            ToolbarItem(placement: .cancellationAction) {
                Button(CodeReleaseCreationCopy.back) { viewModel.back() }
                    .disabled(state.isPublishing)
                    .accessibilityIdentifier("codeNewRelease.back")
            }
        } else {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Cancel")) { dismiss() }
                    .accessibilityIdentifier("codeNewRelease.cancel")
            }
        }
    }

    // MARK: - Steps

    private func buildStep() -> some View {
        Form {
            if state.isReadOnly {
                StackReadOnlyTokenBanner(title: CodeReleaseCreationCopy.readOnlyTitle,
                                         message: CodeReleaseCreationCopy.readOnlyReleases(host),
                                         buttonTitle: CodeReleaseCreationCopy.updateToken, identifier: "codeNewRelease.readOnly",
                                         buttonIdentifier: "codeNewRelease.updateToken") {
                    viewModel.updateToken()
                }
            }
            if let error = state.loadError {
                StackInlineErrorSection(message: error, reportContext: ErrorReportContext(
                    screen: CodeReleaseCreationCopy.newRelease, account: state.account, appName: state.repository.fullPath))
            }
            switch state.step {
            case .tag:     CodeNewReleaseTagStep(viewModel: viewModel)
            case .notes:   CodeNewReleaseNotesStep(viewModel: viewModel)
            case .options: CodeNewReleaseOptionsStep(viewModel: viewModel)
            case .review:  CodeNewReleaseReviewStep(viewModel: viewModel)
            }
        }
        .contentMargins(.top, 8, for: .scrollContent)
        .safeAreaInset(edge: .top, spacing: 0) {
            StackStepProgressBar(current: state.step.rawValue, total: CodeNewReleaseStep.allCases.count,
                                 accessibilityText: CodeReleaseCreationCopy.stepProgress(state.step), segmentWidth: nil)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .accessibilityIdentifier("codeNewRelease.progress")
        }
        .disabled(state.isPublishing)
        .animation(.default, value: state.step)
    }

    // MARK: - Done

    private func buildPublished(_ release: CodeRelease) -> some View {
        let draft = state.publishedDraft
        let isDraft = draft?.isDraft ?? release.isDraft
        let message: String
        if isDraft {
            message = CodeReleaseCreationCopy.doneDraftMessage
        } else if let date = draft?.releasedAt, date > Date() {
            message = CodeReleaseCreationCopy.doneScheduledMessage(date: date.formatted(.dateTime.day().month(.abbreviated).locale(.app)))
        } else if let target = draft?.newTagTarget {
            message = CodeReleaseCreationCopy.doneNewTagMessage(tag: release.tagName, branch: target)
        } else {
            message = CodeReleaseCreationCopy.doneExistingTagMessage(tag: release.tagName)
        }
        return StackDoneState(systemImage: "checkmark", tint: .green,
                              title: CodeReleaseCreationCopy.doneTitle(release.title, isDraft: isDraft),
                              message: message, buttonTitle: CodeReleaseCreationCopy.openRelease,
                              identifier: "codeNewRelease.published") {
            analytics.track(.buttonTap(.openCreatedRelease, on: .codeNewRelease))
            onOpen(release)
        }
    }

    // MARK: - Azure DevOps

    private func buildAzureEmptyState() -> some View {
        VStack(spacing: 16) {
            StackEmptyStateView(systemImage: "shippingbox", title: CodeReleaseCreationCopy.azureTitle,
                                message: CodeReleaseCreationCopy.azureMessage, actionTitle: CodeReleaseCreationCopy.azureButton,
                                identifier: "codeNewRelease.azure", buttonIdentifier: "codeNewRelease.azure.createTag") {
                analytics.track(.buttonTap(.createAnnotatedTag, on: .codeNewRelease))
                onCreateTag()
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(CodeReleaseCreationCopy.azureFooter)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }
}
