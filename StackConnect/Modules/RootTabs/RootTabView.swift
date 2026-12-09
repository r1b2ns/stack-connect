import SwiftUI

// MARK: - Factory

@MainActor
struct RootTabViewFactory {
    /// The compact-width root (iPhone, Slide Over, narrow iPad / Mac windows).
    /// The objects are owned by `AppRootViewFactory`, so the selected tab and
    /// both stacks survive size-class changes.
    static func build(coordinator: RootTabCoordinator, homeViewModel: HomeViewModel) -> some View {
        RootTabView(coordinator: coordinator, homeViewModel: homeViewModel)
    }
}

// MARK: - View

/// Apps (the Home stack; Today with flag `today`), Projects (flag `projects`), Authenticator
/// (flag `authenticator`) and Settings, in `RootTab.allCases` order.
/// Each tab has its own `NavigationStack` driven by its own `HomeCoordinator`.
struct RootTabView<HomeVM: HomeViewModelProtocol>: View {

    @ObservedObject var coordinator: RootTabCoordinator
    @ObservedObject var homeViewModel: HomeVM

    var body: some View {
        TabView(selection: buildSelection()) {
            buildFirstTabRoot()
                .tabItem { buildLabel(for: .accounts) }
                .tag(RootTab.accounts)

            if coordinator.tabs.contains(.projects) {
                ProjectsListViewFactory.buildTabRoot(coordinator: coordinator.projectsCoordinator)
                    .tabItem { buildLabel(for: .projects) }
                    .tag(RootTab.projects)
            }

            if coordinator.tabs.contains(.authenticator) {
                AuthenticatorListViewFactory.buildTabRoot(coordinator: coordinator.authenticatorCoordinator)
                    .tabItem { buildLabel(for: .authenticator) }
                    .tag(RootTab.authenticator)
            }

            SettingsViewFactory.buildTabRoot(coordinator: coordinator.settingsCoordinator)
                .tabItem { buildLabel(for: .settings) }
                .tag(RootTab.settings)
        }
    }

    /// Today with flag `today` ON (the Apps Home is pushed from it), the
    /// Apps Home otherwise.
    @ViewBuilder
    private func buildFirstTabRoot() -> some View {
        if coordinator.showsToday {
            TodayViewFactory.build(homeViewModel: homeViewModel, coordinator: coordinator.accountsCoordinator)
        } else {
            HomeViewFactory.build(viewModel: homeViewModel, coordinator: coordinator.accountsCoordinator)
        }
    }

    private func buildSelection() -> Binding<RootTab> {
        Binding(
            get: { coordinator.selection },
            set: { coordinator.select($0, origin: .tabBar) }
        )
    }

    private func buildLabel(for tab: RootTab) -> some View {
        Label(coordinator.title(for: tab), systemImage: coordinator.systemImage(for: tab))
    }
}
