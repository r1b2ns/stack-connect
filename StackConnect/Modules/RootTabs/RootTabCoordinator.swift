import SwiftUI
import StackProtocols

// MARK: - Tabs

/// The tabs of the compact-width root (`RootTabView`).
enum RootTab: String, CaseIterable, Hashable {
    /// The Home stack: banners, the provider mosaic and the widgets.
    case accounts
    /// The projects list (flag `projects`).
    case projects
    /// The Authenticator's codes list (flag `authenticator`).
    case authenticator
    /// The Settings screen as a tab root.
    case settings

    var title: String {
        switch self {
        case .accounts:      return String(localized: "Apps")
        case .authenticator: return String(localized: "Authenticator", comment: "Authenticator tab title and screen title.")
        case .projects:      return String(localized: "Projects", comment: "Projects tab title and screen title.")
        case .settings:      return String(localized: "Settings")
        }
    }

    var systemImage: String {
        switch self {
        case .accounts:      return "apps.iphone"
        case .authenticator: return "lock.shield"
        case .projects:      return "square.grid.2x2"
        case .settings:      return "gearshape"
        }
    }

    /// The tabs shown, in `allCases` order (Apps, Projects, Authenticator,
    /// Settings): Projects and the Authenticator only while their flags are ON.
    static func available(featureFlags: FeatureFlags = .shared) -> [RootTab] {
        allCases.filter { tab in
            switch tab {
            case .authenticator: return featureFlags.isEnabled(.authenticator)
            case .projects:      return featureFlags.isEnabled(.projects)
            case .accounts, .settings: return true
            }
        }
    }

    /// `destination` of the `navigate` action. The Apps tab is the
    /// iPhone Home, the compact counterpart of the split view's dashboard.
    var analyticsDestination: AnalyticsSidebarDestination {
        switch self {
        case .accounts:      return .dashboard
        case .authenticator: return .authenticator
        case .projects:      return .projects
        case .settings:      return .settings
        }
    }
}

// MARK: - Coordinator

/// Navigation state of the compact-width root: the selected tab and one
/// `HomeCoordinator` per tab, each driving its own `NavigationStack`. Every
/// screen keeps navigating through the `HomeCoordinator` it reads from the
/// environment, so screens reached from Settings (account management, tip
/// jar, license…) push on the Settings stack without knowing about tabs.
///
/// Owned by `AppRootViewFactory`, so the tab and both stacks survive
/// size-class changes.
@MainActor
final class RootTabCoordinator: ObservableObject {

    @Published private(set) var selection: RootTab = .accounts

    let accountsCoordinator: HomeCoordinator
    let authenticatorCoordinator: HomeCoordinator
    let projectsCoordinator: HomeCoordinator
    let settingsCoordinator: HomeCoordinator
    /// The tabs shown (`RootTab.available`), read once: flags don't change mid-session.
    let tabs: [RootTab]

    private let analytics: AnalyticsTracking

    init(
        accountsCoordinator: HomeCoordinator = HomeCoordinator(),
        authenticatorCoordinator: HomeCoordinator = HomeCoordinator(),
        projectsCoordinator: HomeCoordinator = HomeCoordinator(),
        settingsCoordinator: HomeCoordinator = HomeCoordinator(),
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared
    ) {
        self.accountsCoordinator = accountsCoordinator
        self.authenticatorCoordinator = authenticatorCoordinator
        self.projectsCoordinator = projectsCoordinator
        self.settingsCoordinator = settingsCoordinator
        self.tabs = RootTab.available(featureFlags: featureFlags)
        self.analytics = analytics
        // Deleting an account (Manage Account) or every account (Settings)
        // asks to pop to the root: unwind both stacks, so neither tab keeps
        // showing screens of an account that is gone.
        accountsCoordinator.popToRootHandler = { [weak self] in
            self?.resetStacks()
        }
        settingsCoordinator.popToRootHandler = { [weak self] in
            self?.resetStacks()
        }
        authenticatorCoordinator.popToRootHandler = { [weak self] in
            self?.resetStacks()
        }
        projectsCoordinator.popToRootHandler = { [weak self] in
            self?.resetStacks()
        }
    }

    /// User tab selection (the tab bar). Sends one `navigate` action per
    /// actual change; reselecting the current tab sends nothing. Programmatic
    /// moves (deep links) don't come through here and are not tracked.
    func select(_ tab: RootTab, origin: AnalyticsNavigationOrigin = .tabBar) {
        guard tab != selection, tabs.contains(tab) else { return }
        selection = tab
        analytics.track(.navigate(to: tab.analyticsDestination, from: origin))
    }

    private func resetStacks() {
        accountsCoordinator.path = NavigationPath()
        authenticatorCoordinator.path = NavigationPath()
        projectsCoordinator.path = NavigationPath()
        settingsCoordinator.path = NavigationPath()
    }
}

// MARK: - Deep Links

/// Every deep link opens in the Apps tab, on top of the Home, as before
/// the tab bar existed — except the network audit, which lives in Settings
/// and opens on the Settings stack (Back returns to Settings), and project
/// links, which open in the Projects tab (Back returns to the list).
extension RootTabCoordinator: HomeRootNavigating {
    func showHome() {
        selection = .accounts
        accountsCoordinator.showHome()
    }

    func showAllReviews() {
        selection = .accounts
        accountsCoordinator.showAllReviews()
    }

    func showNetworkAudit() {
        selection = .settings
        settingsCoordinator.showNetworkAudit()
    }

    func show(_ route: HomeRoute) {
        selection = .accounts
        accountsCoordinator.show(route)
    }

    func showAccount(_ account: AccountModel, section: RootAccountSection, routes: [HomeRoute]) {
        selection = .accounts
        accountsCoordinator.showAccount(account, section: section, routes: routes)
    }

    /// The project on the Projects tab's stack, over the list. Without the
    /// tab (flag OFF at launch), the Home.
    func showProject(id: UUID) {
        guard tabs.contains(.projects) else {
            showHome()
            return
        }
        selection = .projects
        projectsCoordinator.show(.project(id: id))
    }

    func showProjects() {
        guard tabs.contains(.projects) else {
            showHome()
            return
        }
        selection = .projects
        projectsCoordinator.showHome()
    }
}
