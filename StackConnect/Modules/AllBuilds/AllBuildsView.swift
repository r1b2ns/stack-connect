import SwiftUI

// MARK: - Factory

@MainActor
struct AllBuildsViewFactory {
    static func build(appId: String, account: AccountModel) -> some View {
        AllBuildsEntryView(appId: appId, account: account)
    }
}

// MARK: - Entry

private struct AllBuildsEntryView: View {
    @StateObject private var viewModel: AllBuildsViewModel

    init(appId: String, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: AllBuildsViewModel(appId: appId, account: account))
    }

    var body: some View {
        AllBuildsView(viewModel: viewModel)
    }
}

// MARK: - View

/// Every build of an app across platforms, grouped by version like App Store
/// Connect's TestFlight "All Builds", with a platform filter, version search
/// and infinite scroll. Navigation goes through `HomeCoordinator`.
struct AllBuildsView<ViewModel: AllBuildsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "All Builds"))
            .trackScreen(.allBuilds)
            .navigationBarTitleDisplayMode(.inline)
            .stackSearchable(
                text: $viewModel.uiState.searchQuery,
                prompt: String(localized: "Search by version or build"),
                resultCount: viewModel.uiState.filteredBuilds.count,
                on: .allBuilds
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
                on: .allBuilds
            ) { build in
                Task { await viewModel.expireBuild(build) }
            }
    }

    // MARK: - Content

    private func buildContent() -> some View {
        List {
            if !viewModel.uiState.platformFilters.isEmpty {
                buildPlatformFilter()
            }

            if viewModel.uiState.isLoading && viewModel.uiState.builds.isEmpty {
                buildLoadingRow()
            } else if viewModel.uiState.builds.isEmpty {
                buildEmptyState()
            } else {
                buildVersionSections()
            }
        }
    }

    private func buildPlatformFilter() -> some View {
        StackFilterChips(
            items: viewModel.uiState.platformFilters,
            selection: viewModel.uiState.selectedPlatform,
            title: { platform in
                platform.map { BuildPlatform.label(for: $0) } ?? String(localized: "All")
            }
        ) { platform in
            Task { await viewModel.selectPlatform(platform) }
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
                    Text("Builds you upload to App Store Connect appear here.")
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func buildVersionSections() -> some View {
        if viewModel.uiState.isSearching && viewModel.uiState.filteredBuilds.isEmpty {
            ContentUnavailableView.search(text: viewModel.uiState.searchQuery)
                .listRowBackground(Color.clear)
        }

        ForEach(viewModel.uiState.versionSections) { section in
            Section {
                ForEach(section.builds) { build in
                    buildBuildButton(build, groupedByVersion: section.version != nil)
                }
            } header: {
                buildSectionHeader(section)
            }
        }

        if viewModel.uiState.hasMorePages && !viewModel.uiState.isSearching {
            buildLoadMoreRow()
        }
    }

    private func buildSectionHeader(_ section: BuildVersionSection) -> some View {
        HStack {
            Text(section.version.map { String(localized: "Version \($0)") } ?? String(localized: "Other"))
            Spacer()
            Text("\(section.builds.count) builds")
                .textCase(nil)
        }
    }

    private func buildBuildButton(_ build: BuildModel, groupedByVersion: Bool) -> some View {
        StackTrackedButton(.build, on: .allBuilds) {
            homeCoordinator.navigateToBuildDetail(
                build: build,
                appId: viewModel.uiState.appId,
                account: viewModel.uiState.account
            )
        } label: {
            StackBuildRow(
                build: build,
                title: groupedByVersion ? build.version.map { String(localized: "Build \($0)") } : nil,
                showsPlatform: viewModel.uiState.showsPlatformInRows
            )
        }
        .foregroundStyle(.primary)
        .stackExpireBuildSwipeAction(
            build: build,
            account: viewModel.uiState.account,
            on: .allBuilds
        ) {
            viewModel.uiState.confirmExpireBuild = build
        }
    }

    /// The infinite-scroll trigger: a spinner row at the end of the list that
    /// loads the next page when it scrolls into view. Its id changes with the
    /// build count so it fires again when a page didn't push it off screen.
    private func buildLoadMoreRow() -> some View {
        HStack {
            Spacer()
            ProgressView()
            Spacer()
        }
        .listRowSeparator(.hidden)
        .id(viewModel.uiState.builds.count)
        .onAppear {
            Task { await viewModel.loadMore() }
        }
    }
}
