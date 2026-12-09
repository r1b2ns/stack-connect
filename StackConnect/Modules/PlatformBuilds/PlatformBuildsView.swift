import SwiftUI

// MARK: - Factory

@MainActor
struct PlatformBuildsViewFactory {
    static func build(appId: String, platform: String, account: AccountModel) -> some View {
        PlatformBuildsEntryView(appId: appId, platform: platform, account: account)
    }
}

// MARK: - Entry

private struct PlatformBuildsEntryView: View {
    let appId: String
    let platform: String
    let account: AccountModel

    @StateObject private var viewModel: PlatformBuildsViewModel

    init(appId: String, platform: String, account: AccountModel) {
        self.appId = appId
        self.platform = platform
        self.account = account
        _viewModel = StateObject(wrappedValue: PlatformBuildsViewModel(appId: appId, platform: platform, account: account))
    }

    var body: some View {
        PlatformBuildsView(viewModel: viewModel)
    }
}

// MARK: - View

struct PlatformBuildsView<ViewModel: PlatformBuildsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        buildContent()
            .navigationTitle(BuildPlatform.label(for: viewModel.uiState.platform))
            .trackScreen(.platformBuilds)
            .navigationBarTitleDisplayMode(.inline)
            .stackSearchable(
                text: $viewModel.uiState.searchQuery,
                prompt: String(localized: "Search builds"),
                resultCount: viewModel.uiState.filteredBuilds.count,
                on: .platformBuilds
            )
            .task {
                if viewModel.uiState.builds.isEmpty {
                    await viewModel.load()
                }
            }
            .refreshable { await viewModel.refresh() }
            .toast(message: $viewModel.uiState.toastMessage)
            .stackExpireBuildAlerts(
                confirmBuild: $viewModel.uiState.confirmExpireBuild,
                expireError: $viewModel.uiState.expireError,
                isExpiring: viewModel.uiState.isExpiringBuild,
                on: .platformBuilds
            ) { build in
                Task { await viewModel.expireBuild(build) }
            }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && viewModel.uiState.builds.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.uiState.builds.isEmpty {
            buildEmptyState()
        } else {
            buildList()
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if let error = viewModel.uiState.error {
            ContentUnavailableView {
                Label(String(localized: "Error"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            }
        } else {
            ContentUnavailableView {
                Label(String(localized: "No Builds"), systemImage: "hammer")
            } description: {
                Text("There are no builds for this platform yet.")
            }
        }
    }

    private func buildList() -> some View {
        List {
            Section {
                if viewModel.uiState.isSearching && viewModel.uiState.filteredBuilds.isEmpty {
                    ContentUnavailableView.search(text: viewModel.uiState.searchQuery)
                        .listRowBackground(Color.clear)
                }

                ForEach(viewModel.uiState.filteredBuilds) { build in
                    StackTrackedButton(.build, on: .platformBuilds) {
                        homeCoordinator.navigateToBuildDetail(
                            build: build,
                            appId: viewModel.uiState.appId,
                            account: viewModel.uiState.account
                        )
                    } label: {
                        StackBuildRow(build: build)
                    }
                    .foregroundStyle(.primary)
                    .stackExpireBuildSwipeAction(
                        build: build,
                        account: viewModel.uiState.account,
                        on: .platformBuilds
                    ) {
                        viewModel.uiState.confirmExpireBuild = build
                    }
                    .onAppear { handleAppear(build) }
                }

                if viewModel.uiState.isLoadingMore {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowSeparator(.hidden)
                }
            } header: {
                Label(
                    BuildPlatform.label(for: viewModel.uiState.platform),
                    systemImage: BuildPlatform.icon(for: viewModel.uiState.platform)
                )
            }
        }
    }

    // MARK: - Helpers

    private func handleAppear(_ build: BuildModel) {
        // Search only narrows the loaded pages.
        guard !viewModel.uiState.isSearching, let last = viewModel.uiState.builds.last else { return }
        if build.id == last.id {
            Task { await viewModel.loadMore() }
        }
    }
}
