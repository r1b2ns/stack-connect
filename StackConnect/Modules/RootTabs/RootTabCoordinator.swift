import SwiftUI
import StackProtocols

// MARK: - Tabs

/// The tabs of the compact-width root (`RootTabView`): Now | Projects |
/// Authenticator | Settings.
enum RootTab: String, CaseIterable, Hashable {
    /// The Now board (the Apps Home is pushed from it as "All apps and
    /// accounts"). The raw value never changes (saved selection, analytics).
    case accounts
    /// The projects list as a tab root.
    case projects
    /// The Authenticator's codes list.
    case authenticator
    /// The Settings screen as a tab root.
    case settings

    /// The tab's title.
    var title: String {
        switch self {
        case .accounts:
            return String(localized: "today.tab.title", defaultValue: "Now", comment: "Now tab title and screen title: the board of widgets with what is live, what needs attention and the numbers of every account. Kept as \"Now\" in every language (product name).")
        case .projects:      return StackProjectCopy.title
        case .authenticator: return String(localized: "Authenticator", comment: "Authenticator tab title and screen title.")
        case .settings:      return String(localized: "Settings")
        }
    }

    /// The tab's SF Symbol.
    var systemImage: String {
        switch self {
        case .accounts:      return "dot.radiowaves.left.and.right"
        case .projects:      return "square.stack.3d.up"
        case .authenticator: return "lock.shield"
        case .settings:      return "gearshape"
        }
    }

    /// `destination` of the `navigate` action. The Now tab is the compact
    /// counterpart of the split view's dashboard; the Projects tab, of its
    /// Projects item.
    var analyticsDestination: AnalyticsSidebarDestination {
        switch self {
        case .accounts:      return .dashboard
        case .projects:      return .projects
        case .authenticator: return .authenticator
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
/// Owned by `AppRootViewFactory`, so the tab and the stacks survive
/// size-class changes.
@MainActor
final class RootTabCoordinator: ObservableObject {

    @Published private(set) var selection: RootTab = .accounts

    let accountsCoordinator: HomeCoordinator
    let projectsCoordinator: HomeCoordinator
    let authenticatorCoordinator: HomeCoordinator
    let settingsCoordinator: HomeCoordinator
    private let analytics: AnalyticsTracking

    init(
        accountsCoordinator: HomeCoordinator = HomeCoordinator(),
        projectsCoordinator: HomeCoordinator = HomeCoordinator(),
        authenticatorCoordinator: HomeCoordinator = HomeCoordinator(),
        settingsCoordinator: HomeCoordinator = HomeCoordinator(),
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        self.accountsCoordinator = accountsCoordinator
        self.projectsCoordinator = projectsCoordinator
        self.authenticatorCoordinator = authenticatorCoordinator
        self.settingsCoordinator = settingsCoordinator
        self.analytics = analytics
        // Deleting an account (its settings) or every account (Settings)
        // asks to pop to the root: unwind every stack, so no tab keeps
        // showing screens of an account that is gone.
        for coordinator in [accountsCoordinator, projectsCoordinator, authenticatorCoordinator, settingsCoordinator] {
            coordinator.popToRootHandler = { [weak self] in
                self?.resetStacks()
            }
        }
    }

    /// User tab selection (the tab bar). Sends one `navigate` action per
    /// actual change; reselecting the current tab sends nothing. Programmatic
    /// moves (deep links) don't come through here and are not tracked.
    func select(_ tab: RootTab, origin: AnalyticsNavigationOrigin = .tabBar) {
        guard tab != selection else { return }
        selection = tab
        analytics.track(.navigate(to: tab.analyticsDestination, from: origin))
    }

    private func resetStacks() {
        accountsCoordinator.path = NavigationPath()
        projectsCoordinator.path = NavigationPath()
        authenticatorCoordinator.path = NavigationPath()
        settingsCoordinator.path = NavigationPath()
    }
}

// MARK: - Deep Links

/// Every deep link opens in the Now tab — except the network audit and
/// Settings › Push, which live in Settings and open on the Settings stack
/// (Back returns to Settings), and the projects list / a project, which open in the Projects
/// tab (Back returns to the list).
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
        switch route {
        case .projectsList:
            selection = .projects
            projectsCoordinator.showHome()
            return
        case .stackProject:
            selection = .projects
            projectsCoordinator.show(route)
            return
        default:
            break
        }
        selection = .accounts
        accountsCoordinator.show(route)
    }

    func showAccount(_ account: AccountModel, section: RootAccountSection, routes: [HomeRoute]) {
        selection = .accounts
        accountsCoordinator.showAccount(account, section: section, routes: routes)
    }

    /// On the Settings stack, as reached by hand (Settings › Push).
    func showPushSettings() {
        selection = .settings
        settingsCoordinator.showPushSettings()
    }

    /// Over the Now tab (its root presents the flow,
    /// `pushSubscriptionGate`), left as it was underneath.
    func showPushSubscription() async {
        if await accountsCoordinator.presentPushSubscriptionFlow() {
            selection = .accounts
        } else {
            showPushSettings()
        }
    }
}
