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
/// crash log (on demand), build and device facts; delete from the toolbar.
struct TestFlightFeedbackDetailView<ViewModel: TestFlightFeedbackDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.dismiss) private var dismiss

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
                FeedbackScreenshotGallery(screenshots: feedback.screenshots, screen: screen)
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

    /// The copy / share actions, then the whole log in a monospaced block
    /// that scrolls horizontally (lines are never wrapped).
    @ViewBuilder
    private func buildCrashLog(_ log: String) -> some View {
        HStack(spacing: 20) {
            Button {
                UIPasteboard.general.string = log
                viewModel.trackCrashLogCopied()
            } label: {
                Label(String(localized: "Copy"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderless)

            ShareLink(item: log) {
                Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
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

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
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
}
