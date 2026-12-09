import SwiftUI

// MARK: - Environment

private struct HomeViewModelKey: EnvironmentKey {
    /// Computed, so no main-actor state sits in a nonisolated static.
    static var defaultValue: (any HomeViewModelProtocol)? { nil }
}

extension EnvironmentValues {
    /// The app's Home view model (owned by `AppRootViewFactory`), handed to
    /// the stacks that push "All apps and accounts" (Today, flag `today`),
    /// so the pushed Home shares its widgets, accounts and sync state.
    var homeViewModel: (any HomeViewModelProtocol)? {
        get { self[HomeViewModelKey.self] }
        set { self[HomeViewModelKey.self] = newValue }
    }
}

// MARK: - Factory

@MainActor
struct AllAppsAndAccountsViewFactory {
    /// "All apps and accounts": the Apps Home without its banners, pushed
    /// from Today. Uses the Home view model of the environment; without one,
    /// a view model of its own.
    static func build() -> some View {
        AllAppsAndAccountsEntry()
    }
}

// MARK: - Entry

private struct AllAppsAndAccountsEntry: View {

    @Environment(\.homeViewModel) private var homeViewModel

    var body: some View {
        if let homeViewModel {
            Self.build(homeViewModel)
        } else {
            AllAppsAndAccountsOwnedEntry()
        }
    }

    /// Opens the existential so the view observes the concrete view model.
    private static func build<ViewModel: HomeViewModelProtocol>(_ viewModel: ViewModel) -> AnyView {
        AnyView(AllAppsAndAccountsView(viewModel: viewModel))
    }
}

/// Fallback when no stack handed a Home view model down.
private struct AllAppsAndAccountsOwnedEntry: View {
    @StateObject private var viewModel = HomeViewModel()

    var body: some View {
        AllAppsAndAccountsView(viewModel: viewModel)
    }
}

// MARK: - View

/// The Apps Home, unchanged (accounts card and customizable widgets), as a
/// pushed screen. Its banners stay on Today.
struct AllAppsAndAccountsView<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @State private var isCustomizingWidgets = false

    var body: some View {
        HomeContentList(viewModel: viewModel, showsBanners: false, isCustomizingWidgets: $isCustomizingWidgets)
            .navigationTitle(TodayCopy.allAppsAndAccounts)
            .navigationBarTitleDisplayMode(.inline)
            .trackScreen(.home)
            .toolbar { HomeCustomizeWidgetsToolbarItem(isCustomizingWidgets: $isCustomizingWidgets) }
            .refreshable { await viewModel.refresh() }
            .task { await viewModel.loadDashboard() }
            .sheet(isPresented: $isCustomizingWidgets) {
                CustomizeWidgetsView(viewModel: viewModel)
            }
    }
}
