import SwiftUI

// MARK: - Factory

@MainActor
struct RootSplitViewFactory {
    /// The regular-width root (iPad full screen / wide multitasking, Mac
    /// windows). The objects are owned by `AppRootViewFactory`, so selection
    /// and stacks survive size-class changes.
    static func build(
        coordinator: RootSplitCoordinator,
        homeViewModel: HomeViewModel,
        sidebarViewModel: RootSidebarViewModel
    ) -> some View {
        RootSplitView(
            coordinator: coordinator,
            homeViewModel: homeViewModel,
            sidebarViewModel: sidebarViewModel
        )
    }
}

// MARK: - View

/// Sidebar → list → detail. Items that list things (accounts, queues, reviews,
/// settings) use three columns; the Dashboard uses two (sidebar + a wide
/// detail). In a narrow regular window or in portrait the sidebar collapses on
/// its own; compact width never gets here (`AppRootView`).
struct RootSplitView<HomeVM: HomeViewModelProtocol, SidebarVM: RootSidebarViewModelProtocol>: View {

    @ObservedObject var coordinator: RootSplitCoordinator
    @ObservedObject var homeViewModel: HomeVM
    @ObservedObject var sidebarViewModel: SidebarVM

    var body: some View {
        Group {
            if coordinator.selection.usesContentColumn {
                NavigationSplitView(columnVisibility: $coordinator.columnVisibility) {
                    buildSidebar()
                } content: {
                    buildContentColumn()
                } detail: {
                    buildDetailColumn()
                }
            } else {
                NavigationSplitView(columnVisibility: $coordinator.columnVisibility) {
                    buildSidebar()
                } detail: {
                    buildDetailColumn()
                }
            }
        }
        // Sidebar beside the columns (not over them) whenever it is shown.
        .navigationSplitViewStyle(.balanced)
        .environment(\.stackSearchRequest, coordinator.searchRequest)
        .task { await sidebarViewModel.load() }
        // Cheap local reload: picks up accounts added or removed from a column.
        .onChange(of: coordinator.selection) {
            Task { await sidebarViewModel.load() }
        }
        .onChange(of: coordinator.accountsRevision) {
            Task { await sidebarViewModel.load() }
        }
        // A flag change (Remote Config, live) removed the selected item: back
        // to the dashboard (with the projects reload below, in either order,
        // a project whose flag turned OFF ends on the dashboard too).
        .onChange(of: sidebarViewModel.uiState.features, initial: true) { _, features in
            coordinator.sidebarFeaturesDidChange(features)
        }
        // A selected project deleted meanwhile: back to the projects list.
        .onChange(of: sidebarViewModel.uiState.projects) { _, projects in
            coordinator.projectsDidReload(ids: Set(projects.map(\.id)))
        }
        .sheet(isPresented: $coordinator.isPresentingProjectWizard) {
            ProjectWizardViewFactory.build(mode: .create) { createdId in
                coordinator.projectWizardDidFinish(createdId: createdId)
            }
        }
        .homeDeepLinks(coordinator)
    }

    // MARK: - Sidebar

    private func buildSidebar() -> some View {
        RootSidebarView(
            viewModel: sidebarViewModel,
            selection: Binding(
                get: { coordinator.selection },
                set: { item in
                    if let item { coordinator.select(item, origin: .sidebar) }
                }
            ),
            onCreateProject: { coordinator.presentProjectWizard() }
        )
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
    }

    // MARK: - Content Column

    private func buildContentColumn() -> some View {
        buildContent(for: coordinator.selection)
            // A new selection is a new screen: fresh view models.
            .id(coordinator.selection)
            .environmentObject(coordinator.contentCoordinator)
            .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 480)
    }

    @ViewBuilder
    private func buildContent(for item: RootSidebarItem) -> some View {
        switch item {
        case .dashboard, .project:
            // Two-column layout: no content column.
            EmptyView()
        case .releaseQueue(let queue):
            RootReleaseQueueView(queue: queue, widget: sidebarViewModel.widget(for: queue)) {
                await sidebarViewModel.refresh(queue)
            }
        case .recentReviews:
            AllReviewsViewFactory.build(showsFilter: true)
        case .account(let id, let section):
            if let account = sidebarViewModel.account(id: id) {
                RootAccountContentView(account: account, section: section)
            } else if sidebarViewModel.uiState.hasLoaded {
                ContentUnavailableView(
                    String(localized: "Account Not Found", comment: "Split view: the selected account no longer exists."),
                    systemImage: "person.crop.circle.badge.questionmark"
                )
            } else {
                ProgressView()
            }
        case .addAccount(let provider):
            // The unified list, with the wizard opened on that store.
            AccountsListViewFactory.build(initialEntry: .kind(.provider(provider)))
        case .authenticator:
            AuthenticatorListViewFactory.build()
        case .projects:
            ProjectsListViewFactory.build()
        case .settings:
            SettingsViewFactory.build()
        }
    }

    // MARK: - Detail Column

    private func buildDetailColumn() -> some View {
        RootDetailStack(coordinator: coordinator.detailCoordinator) {
            buildDetailRoot()
        }
        // "All apps and accounts", pushed from Today, shares the Home's view model.
        .environment(\.homeViewModel, homeViewModel)
    }

    @ViewBuilder
    private func buildDetailRoot() -> some View {
        if coordinator.selection == .dashboard {
            if sidebarViewModel.uiState.showsToday {
                TodayViewFactory.buildDetailRoot(homeViewModel: homeViewModel)
            } else {
                RootDashboardView(viewModel: homeViewModel, sidebarViewModel: sidebarViewModel) { queue in
                    coordinator.select(.releaseQueue(queue), origin: .dashboardTile)
                }
            }
        } else if let projectId = coordinator.selection.projectId {
            ProjectHomeViewFactory.build(projectId: projectId)
                .id(projectId)
        } else if case let .account(id, .users) = coordinator.selection {
            if let account = sidebarViewModel.account(id: id) {
                UserAccessTableViewFactory.build(account: account)
                    .id(id)
            } else {
                ProgressView()
            }
        } else if let route = coordinator.detailRoute {
            HomeRouteView(route: route)
                .id(route)
        } else {
            ContentUnavailableView(
                String(localized: "Nothing Selected", comment: "Split view detail column placeholder title."),
                systemImage: "sidebar.squares.left",
                description: Text(String(localized: "Choose an item from the list.", comment: "Split view detail column placeholder message."))
            )
        }
    }
}

// MARK: - Detail Stack

/// The detail column's `NavigationStack`, bound to its own `HomeCoordinator`
/// so screens pushed from inside the detail keep working as on iPhone.
private struct RootDetailStack<Root: View>: View {

    @ObservedObject var coordinator: HomeCoordinator
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            root()
                .environmentObject(coordinator)
                .homeNavigationDestinations(coordinator: coordinator)
        }
        .environmentObject(coordinator)
    }
}
