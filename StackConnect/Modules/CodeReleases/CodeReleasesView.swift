import SwiftUI

// MARK: - Factory

@MainActor
struct CodeReleasesViewFactory {
    static func build(repository: CodeRepository, account: AccountModel) -> some View {
        CodeReleasesEntry(repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodeReleasesEntry: View {
    @StateObject private var viewModel: CodeReleasesViewModel

    init(repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeReleasesViewModel(repository: repository, account: account))
    }

    var body: some View {
        CodeReleasesView(viewModel: viewModel)
    }
}

// MARK: - View

/// A repository's releases, pushed from the repository home's Releases row
/// (GitHub, GitLab): newest first, paged; a row opens the release.
struct CodeReleasesView<ViewModel: CodeReleasesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var state: CodeReleasesUiState { viewModel.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeDiscoveryCopy.releases, account: state.account, appName: state.repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: state.isLoading,
            hasContent: !state.releases.isEmpty,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(CodeDiscoveryCopy.releases)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codeReleases)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            if let error = state.error {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildReleasesSection()
            buildPagingSection()
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
    }

    @ViewBuilder
    private func buildReleasesSection() -> some View {
        if state.releases.isEmpty {
            if state.hasLoaded, state.error == nil {
                Section {
                    Text(CodeDiscoveryCopy.noReleases)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeReleases.empty")
                }
            }
        } else {
            Section {
                ForEach(state.releases) { release in
                    buildRow(release)
                        .task { await viewModel.loadMoreIfNeeded(after: release) }
                }
            }
        }
    }

    private func buildRow(_ release: CodeRelease) -> some View {
        StackTrackedButton(.codeRelease, on: .codeReleases) {
            coordinator.navigateToCodeReleaseDetail(release: release, repository: state.repository, account: state.account)
        } label: {
            CodeReleaseRow(release: release)
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("codeRelease.row")
    }

    @ViewBuilder
    private func buildPagingSection() -> some View {
        if state.isLoadingMore {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } else if let error = state.loadMoreError {
            Section {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                StackTrackedButton(.loadMore, on: .codeReleases) {
                    Task { await viewModel.loadMore() }
                } label: {
                    Text(CodeBrowsingCopy.retry)
                }
                .accessibilityIdentifier("codeReleases.retryMore")
            }
        }
    }
}
