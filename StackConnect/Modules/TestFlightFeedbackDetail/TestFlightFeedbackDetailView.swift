import SwiftUI

// MARK: - Factory

@MainActor
struct TestFlightFeedbackDetailViewFactory {
    static func build(feedback: BetaFeedbackModel, appId: String, account: AccountModel) -> some View {
        TestFlightFeedbackDetailEntryView(feedback: feedback, appId: appId, account: account)
    }
}

// MARK: - Entry

private struct TestFlightFeedbackDetailEntryView: View {
    @StateObject private var viewModel: TestFlightFeedbackDetailViewModel

    init(feedback: BetaFeedbackModel, appId: String, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: TestFlightFeedbackDetailViewModel(feedback: feedback, appId: appId, account: account))
    }

    var body: some View {
        TestFlightFeedbackDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// One TestFlight tester feedback: comment, tester, screenshots (gallery) or
/// crash log (on demand), build and device facts; share (zip like App Store
/// Connect's "Download", or one screenshot) and delete from the toolbar.
struct TestFlightFeedbackDetailView<ViewModel: TestFlightFeedbackDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.dismiss) private var dismiss
    /// The gallery page on screen.
    @State private var gallerySelection = 0
    /// The screenshot open full screen.
    @State private var viewerIndex: Int?

    private var feedback: BetaFeedbackModel { viewModel.uiState.feedback }
    private var screen: AnalyticsScreen { viewModel.uiState.screen }

    var body: some View {
        buildList()
            .navigationTitle(feedback.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .trackScreen(screen)
            .toolbar { buildToolbar() }
            .task { await viewModel.reloadIfScreenshotsExpired() }
            .toast(message: $viewModel.uiState.toastMessage)
            .stackFeedbackShare(
                item: viewModel.uiState.shareItem,
                shareError: $viewModel.uiState.shareError,
                isPreparing: viewModel.uiState.isPreparingShare,
                // The full-screen viewer shows the error while it is open.
                showsErrorAlert: viewerIndex == nil,
                on: screen
            ) {
                viewModel.shareDidFinish()
            }
            .stackDeleteFeedbackAlerts(
                confirmFeedback: $viewModel.uiState.confirmDelete,
                deleteError: $viewModel.uiState.deleteError,
                isDeleting: viewModel.uiState.isDeleting,
                on: screen
            ) { _ in
                Task { await viewModel.delete() }
            }
            .onChange(of: viewModel.uiState.didDelete) { _, didDelete in
                if didDelete { dismiss() }
            }
    }

    // MARK: - Content

    private func buildList() -> some View {
        List {
            buildHeaderSection()

            if feedback.kind == .screenshot {
                buildScreenshotsSection()
            }

            buildFactsSection(title: String(localized: "Build"), facts: BetaFeedbackFacts.build(feedback))
            buildFactsSection(title: String(localized: "Device", comment: "TestFlight feedback: section with the tester's device information."), facts: BetaFeedbackFacts.device(feedback))

            if feedback.kind == .crash {
                buildCrashLogSection()
            }
        }
    }

    private func buildHeaderSection() -> some View {
        Section {
            HStack(spacing: 12) {
                StackIconTile(systemName: feedback.kind.icon, color: feedback.kind == .crash ? .red : .blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(feedback.testerDisplayName)
                        .font(.headline)
                    if let email = feedback.email, email != feedback.testerDisplayName {
                        Text(email)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if let date = feedback.createdDate {
                        Text(StackBuildRow.formatDate(date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)

            if let comment = feedback.trimmedComment {
                Text(comment)
                    .font(.body)
                    .textSelection(.enabled)
            } else {
                Text(String(localized: "No comment", comment: "TestFlight feedback: shown in place of the comment when the tester left none."))
                    .italic()
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func buildScreenshotsSection() -> some View {
        Section {
            if viewModel.uiState.isReloading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else if feedback.screenshots.isEmpty {
                Text(String(localized: "No screenshots", comment: "TestFlight feedback: a screenshot feedback without any screenshot."))
                    .foregroundStyle(.secondary)
            } else {
                FeedbackScreenshotGallery(
                    screenshots: feedback.screenshots,
                    screen: screen,
                    selection: $gallerySelection,
                    viewerIndex: $viewerIndex,
                    isPreparingShare: viewModel.uiState.isPreparingShare,
                    shareError: $viewModel.uiState.shareError
                ) { index in
                    Task { await viewModel.shareScreenshot(at: index) }
                }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
        } header: {
            Text(String(localized: "Screenshots", comment: "TestFlight feedback: section with the screenshots a tester sent."))
        }
    }

    @ViewBuilder
    private func buildFactsSection(title: String, facts: [BetaFeedbackFact]) -> some View {
        if !facts.isEmpty {
            Section(title) {
                ForEach(facts) { fact in
                    LabeledContent(fact.label, value: fact.value)
                        .textSelection(.enabled)
                }
            }
        }
    }

    // MARK: - Crash log

    private func buildCrashLogSection() -> some View {
        Section {
            switch viewModel.uiState.crashLog {
            case .notLoaded:
                StackTrackedButton(.loadCrashLog, on: screen) {
                    Task { await viewModel.loadCrashLog() }
                } label: {
                    Label(String(localized: "Load Crash Log", comment: "TestFlight feedback: button that downloads the crash log of a crash feedback."), systemImage: "doc.text.magnifyingglass")
                }
            case .loading:
                HStack(spacing: 8) {
                    ProgressView()
                    Text(String(localized: "Loading crash log…", comment: "TestFlight feedback: shown while the crash log downloads."))
                        .foregroundStyle(.secondary)
                }
            case .loaded(let log):
                buildCrashLog(log)
            case .empty:
                Text(String(localized: "This feedback has no crash log.", comment: "TestFlight feedback: the crash feedback has no crash log."))
                    .foregroundStyle(.secondary)
            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .font(.subheadline)
                    Button(String(localized: "Retry")) {
                        Task { await viewModel.loadCrashLog() }
                    }
                    .buttonStyle(.borderless)
                }
            }
        } header: {
            Text(String(localized: "Crash Log", comment: "TestFlight feedback: section with the crash log of a crash feedback."))
        }
    }

    /// The copy / share actions (the log as text; the toolbar shares the zip
    /// with `feedback.json`), then the whole log in a monospaced block that
    /// scrolls horizontally (lines are never wrapped).
    @ViewBuilder
    private func buildCrashLog(_ log: String) -> some View {
        HStack(spacing: 20) {
            Button {
                copy(log)
            } label: {
                Label(String(localized: "Copy"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderless)

            ShareLink(item: log) {
                Label(String(localized: "Share Text", comment: "TestFlight feedback: shares the crash log as plain text (the toolbar shares it as a zip)."), systemImage: "text.alignleft")
            }
            .buttonStyle(.borderless)
        }
        .font(.subheadline)

        ScrollView(.horizontal) {
            Text(log)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: true)
                .padding(.vertical, 4)
        }
    }

    // MARK: - Toolbar

    private func copy(_ log: String) {
        UIPasteboard.general.string = log
        viewModel.trackCrashLogCopied()
    }

    /// "Copy Log" from the share menu: loads the log first when needed.
    private func copyCrashLog() async {
        await viewModel.ensureCrashLogLoaded()
        if case .loaded(let log) = viewModel.uiState.crashLog {
            copy(log)
        }
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            buildShareMenu()
        }
        if viewModel.uiState.canDelete {
            ToolbarItem(placement: .primaryAction) {
                StackTrackedButton(.delete, on: screen, role: .destructive) {
                    viewModel.uiState.confirmDelete = feedback
                } label: {
                    Label(String(localized: "Delete"), systemImage: "trash")
                }
                .disabled(viewModel.uiState.isDeleting)
            }
        }
    }

    /// Crash: "Share Logs (.zip)" and "Copy Log". Screenshot: "Share All
    /// (.zip)" and "Share Screenshot" (the gallery page on screen).
    private func buildShareMenu() -> some View {
        Menu {
            if feedback.kind == .crash {
                Button {
                    Task { await viewModel.shareLogs() }
                } label: {
                    Label(String(localized: "Share Logs (.zip)", comment: "TestFlight feedback: shares the crash log and the feedback details as a zip file."), systemImage: "doc.zipper")
                }
                Button {
                    Task { await copyCrashLog() }
                } label: {
                    Label(String(localized: "Copy Log", comment: "TestFlight feedback: copies the crash log to the clipboard."), systemImage: "doc.on.doc")
                }
            } else {
                Button {
                    Task { await viewModel.shareAllScreenshots() }
                } label: {
                    Label(String(localized: "Share All (.zip)", comment: "TestFlight feedback: shares every screenshot and the feedback details as a zip file."), systemImage: "doc.zipper")
                }
                if feedback.screenshots.indices.contains(gallerySelection) {
                    Button {
                        Task { await viewModel.shareScreenshot(at: gallerySelection) }
                    } label: {
                        Label(String(localized: "Share Screenshot", comment: "TestFlight feedback: button that shares the screenshot on screen."), systemImage: "photo")
                    }
                }
            }
        } label: {
            Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
        }
        .disabled(viewModel.uiState.isPreparingShare || viewModel.uiState.isDeleting)
        .accessibilityIdentifier("feedbackDetail.share")
    }
}
