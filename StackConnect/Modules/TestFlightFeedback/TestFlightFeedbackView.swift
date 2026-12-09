import SwiftUI

// MARK: - Factory

@MainActor
struct TestFlightFeedbackViewFactory {
    static func build(kind: BetaFeedbackKind, appId: String, account: AccountModel) -> some View {
        TestFlightFeedbackEntryView(kind: kind, appId: appId, account: account)
    }
}

// MARK: - Entry

private struct TestFlightFeedbackEntryView: View {
    @StateObject private var viewModel: TestFlightFeedbackViewModel

    init(kind: BetaFeedbackKind, appId: String, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: TestFlightFeedbackViewModel(kind: kind, appId: appId, account: account))
    }

    var body: some View {
        TestFlightFeedbackView(viewModel: viewModel)
    }
}

// MARK: - View

/// The testers' crash or screenshot feedback of an app, newest first, like
/// App Store Connect's TestFlight "Crashes" / "Screenshots". Search, pull to
/// refresh, swipe to delete or share (zip like App Store Connect's
/// "Download", also in the row's context menu); a row opens the feedback
/// detail through `HomeCoordinator`.
struct TestFlightFeedbackView<ViewModel: TestFlightFeedbackViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var screen: AnalyticsScreen { viewModel.uiState.kind.listScreen }

    var body: some View {
        buildContent()
            .navigationTitle(viewModel.uiState.kind.title)
            .trackScreen(screen)
            .navigationBarTitleDisplayMode(.inline)
            .stackSearchable(
                text: $viewModel.uiState.searchQuery,
                prompt: String(localized: "Search by tester, comment, device or build", comment: "TestFlight feedback: search field prompt of the feedback list."),
                resultCount: viewModel.uiState.filteredItems.count,
                on: screen,
                isEnabled: !viewModel.uiState.items.isEmpty
            )
            .task {
                if !viewModel.uiState.hasLoaded {
                    await viewModel.load()
                }
            }
            .refreshable { await viewModel.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: .testFlightFeedbackDeleted)) { notification in
                if let id = notification.object as? String {
                    viewModel.remove(id: id)
                }
            }
            .toast(message: $viewModel.uiState.toastMessage)
            .stackFeedbackShare(
                item: viewModel.uiState.shareItem,
                shareError: $viewModel.uiState.shareError,
                isPreparing: viewModel.uiState.isPreparingShare,
                on: screen
            ) {
                viewModel.shareDidFinish()
            }
            .stackDeleteFeedbackAlerts(
                confirmFeedback: $viewModel.uiState.confirmDelete,
                deleteError: $viewModel.uiState.deleteError,
                isDeleting: viewModel.uiState.isDeleting,
                on: screen
            ) { feedback in
                Task { await viewModel.deleteFeedback(feedback) }
            }
    }

    // MARK: - Content

    private func buildContent() -> some View {
        List {
            if viewModel.uiState.isLoading && viewModel.uiState.items.isEmpty {
                buildLoadingRow()
            } else if viewModel.uiState.items.isEmpty {
                buildEmptyState()
            } else {
                buildRows()
            }
        }
    }

    private func buildLoadingRow() -> some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        Group {
            if viewModel.uiState.isUnavailable {
                ContentUnavailableView {
                    Label(String(localized: "Feedback Unavailable", comment: "TestFlight feedback: title when App Store Connect doesn't offer tester feedback to this account."), systemImage: "bubble.left.and.exclamationmark.bubble.right")
                } description: {
                    Text(String(localized: "App Store Connect doesn't share tester feedback with this account. Open TestFlight on the App Store Connect website, or add the team with an API key.", comment: "TestFlight feedback: description when App Store Connect doesn't offer tester feedback to this account."))
                }
            } else if let error = viewModel.uiState.error {
                StackErrorContentView(
                    message: error,
                    reportContext: ErrorReportContext(screen: viewModel.uiState.kind.title, account: viewModel.uiState.account),
                    onRetry: { Task { await viewModel.refresh() } }
                )
            } else if viewModel.uiState.hasLoaded {
                buildNoFeedbackState()
            }
        }
        .listRowBackground(Color.clear)
    }

    private func buildNoFeedbackState() -> some View {
        ContentUnavailableView {
            Label(
                viewModel.uiState.kind == .crash
                    ? String(localized: "No Crash Feedback", comment: "TestFlight feedback: empty crash feedback list title.")
                    : String(localized: "No Screenshot Feedback", comment: "TestFlight feedback: empty screenshot feedback list title."),
                systemImage: viewModel.uiState.kind.icon
            )
        } description: {
            Text(viewModel.uiState.kind == .crash
                 ? String(localized: "Crashes that testers choose to report from TestFlight appear here.", comment: "TestFlight feedback: empty crash feedback list description.")
                 : String(localized: "Screenshots that testers share from TestFlight appear here.", comment: "TestFlight feedback: empty screenshot feedback list description."))
        }
    }

    @ViewBuilder
    private func buildRows() -> some View {
        if viewModel.uiState.isSearching && viewModel.uiState.filteredItems.isEmpty {
            ContentUnavailableView.search(text: viewModel.uiState.searchQuery)
                .listRowBackground(Color.clear)
        }

        Section {
            ForEach(viewModel.uiState.filteredItems) { feedback in
                buildRow(feedback)
            }
        } footer: {
            if !viewModel.uiState.isSearching {
                Text("\(viewModel.uiState.items.count) feedback")
            }
        }
    }

    private func buildRow(_ feedback: BetaFeedbackModel) -> some View {
        StackTrackedButton(.feedbackItem, on: screen) {
            homeCoordinator.navigateToTestFlightFeedbackDetail(
                feedback: feedback,
                appId: viewModel.uiState.appId,
                account: viewModel.uiState.account
            )
        } label: {
            StackBetaFeedbackRow(feedback: feedback)
        }
        .stackDataRow()
        .swipeActions(edge: .leading) {
            if canShare(feedback) {
                Button {
                    share(feedback)
                } label: {
                    Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                }
                .tint(.blue)
            }
        }
        .swipeActions(edge: .trailing) {
            if viewModel.uiState.canDelete {
                StackTrackedButton(.delete, on: screen) {
                    viewModel.uiState.confirmDelete = feedback
                } label: {
                    Label(String(localized: "Delete"), systemImage: "trash")
                }
                .tint(.red)
            }
        }
        .contextMenu {
            if canShare(feedback) {
                Button {
                    share(feedback)
                } label: {
                    Label(
                        feedback.kind == .crash
                            ? String(localized: "Share Logs (.zip)", comment: "TestFlight feedback: shares the crash log and the feedback details as a zip file.")
                            : String(localized: "Share All (.zip)", comment: "TestFlight feedback: shares every screenshot and the feedback details as a zip file."),
                        systemImage: "doc.zipper"
                    )
                }
            }
            if viewModel.uiState.canDelete {
                StackTrackedButton(.delete, on: screen, role: .destructive) {
                    viewModel.uiState.confirmDelete = feedback
                } label: {
                    Label(String(localized: "Delete"), systemImage: "trash")
                }
            }
        }
    }

    /// A screenshot feedback without screenshots has nothing to share.
    private func canShare(_ feedback: BetaFeedbackModel) -> Bool {
        feedback.kind == .crash || !feedback.screenshots.isEmpty
    }

    private func share(_ feedback: BetaFeedbackModel) {
        Task { await viewModel.shareFeedback(feedback) }
    }
}
