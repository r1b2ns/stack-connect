import SwiftUI

// MARK: - Factory

@MainActor
struct RootTabViewFactory {
    /// The compact-width root (iPhone, Slide Over, narrow iPad / Mac windows).
    /// The objects are owned by `AppRootViewFactory`, so the selected tab and
    /// the stacks survive size-class changes.
    static func build(coordinator: RootTabCoordinator, homeViewModel: HomeViewModel) -> some View {
        RootTabView(coordinator: coordinator, homeViewModel: homeViewModel)
    }
}

// MARK: - View

/// Now, Projects, Authenticator and Settings, in `RootTab.allCases` order.
/// Each tab has its own `NavigationStack` driven by its own `HomeCoordinator`.
struct RootTabView<HomeVM: HomeViewModelProtocol>: View {

    @ObservedObject var coordinator: RootTabCoordinator
    @ObservedObject var homeViewModel: HomeVM

    var body: some View {
        TabView(selection: buildSelection()) {
            TodayViewFactory.build(homeViewModel: homeViewModel, coordinator: coordinator.accountsCoordinator)
                .tabItem { buildLabel(for: .accounts) }
                .tag(RootTab.accounts)

            ProjectsListViewFactory.buildTabRoot(coordinator: coordinator.projectsCoordinator)
                .tabItem { buildLabel(for: .projects) }
                .tag(RootTab.projects)

            AuthenticatorListViewFactory.buildTabRoot(coordinator: coordinator.authenticatorCoordinator)
                .tabItem { buildLabel(for: .authenticator) }
                .tag(RootTab.authenticator)

            SettingsViewFactory.buildTabRoot(coordinator: coordinator.settingsCoordinator)
                .tabItem { buildLabel(for: .settings) }
                .tag(RootTab.settings)
        }
    }

    private func buildSelection() -> Binding<RootTab> {
        Binding(
            get: { coordinator.selection },
            set: { coordinator.select($0, origin: .tabBar) }
        )
    }

    private func buildLabel(for tab: RootTab) -> some View {
        Label(tab.title, systemImage: tab.systemImage)
    }
}
