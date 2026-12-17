import Combine
import SwiftUI
import StackProtocols

// MARK: - Tabs

/// The tabs of the compact-width root (`RootTabView`).
enum RootTab: String, CaseIterable, Hashable {
    /// The Home stack: banners, the provider mosaic and the widgets; the
    /// Today feed while flag `today` is ON (the Home is then pushed from it
    /// as "All apps and accounts").
    case accounts
    /// The projects list as a tab root (`FeatureFlags.showsProjectsTab`:
    /// flags `projects` and `projectsTab`).
    case projects
    /// The Authenticator's codes list.
    case authenticator
    /// The Settings screen as a tab root.
    case settings

    /// The tab's title. The first tab is "Now" while flag `today` is ON
    /// (its root is the Now board), "Apps" otherwise; its raw value never
    /// changes (saved selection, analytics).
    func title(featureFlags: FeatureFlags) -> String {
        switch self {
        case .accounts:
            return featureFlags.isEnabled(.today)
                ? String(localized: "today.tab.title", defaultValue: "Now", comment: "Now tab title and screen title (flag today): the board of widgets with what is live, what needs attention and the numbers of every account. Kept as \"Now\" in every language (product name).")
                : String(localized: "Apps")
        case .projects:      return StackProjectCopy.title
        case .authenticator: return String(localized: "Authenticator", comment: "Authenticator tab title and screen title.")
        case .settings:      return String(localized: "Settings")
        }
    }

    /// The tab's SF Symbol: `dot.radiowaves.left.and.right` for Now (flag `today` ON),
    /// `apps.iphone` for Apps.
    func systemImage(featureFlags: FeatureFlags) -> String {
        switch self {
        case .accounts:      return featureFlags.isEnabled(.today) ? "dot.radiowaves.left.and.right" : "apps.iphone"
        case .projects:      return "square.stack.3d.up"
        case .authenticator: return "lock.shield"
        case .settings:      return "gearshape"
        }
    }

    /// `title(featureFlags:)` with the app's flags.
    var title: String { title(featureFlags: .shared) }

    /// `systemImage(featureFlags:)` with the app's flags.
    var systemImage: String { systemImage(featureFlags: .shared) }

    /// The tabs shown, in `allCases` order: Apps (or Today) | Projects |
    /// Authenticator | Settings. Projects only while
    /// `FeatureFlags.showsProjectsTab`; the others always.
    static func available(featureFlags: FeatureFlags) -> [RootTab] {
        allCases.filter { tab in
            switch tab {
            case .projects:                             return featureFlags.showsProjectsTab
            case .accounts, .authenticator, .settings:  return true
            }
        }
    }

    /// `destination` of the `navigate` action. The Apps tab is the
    /// iPhone Home, the compact counterpart of the split view's dashboard;
    /// the Projects tab, of its Projects item.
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
    /// The first tab is Today (flag `today`), recomputed on every flag
    /// change (`FeatureFlagsStore.changes`).
    @Published private(set) var showsToday: Bool
    /// The tabs shown (`RootTab.available`), recomputed on every flag change.
    @Published private(set) var tabs: [RootTab]
    private let featureFlags: FeatureFlags

    private let analytics: AnalyticsTracking
    private var cancellables = Set<AnyCancellable>()

    init(
        accountsCoordinator: HomeCoordinator = HomeCoordinator(),
        projectsCoordinator: HomeCoordinator = HomeCoordinator(),
        authenticatorCoordinator: HomeCoordinator = HomeCoordinator(),
        settingsCoordinator: HomeCoordinator = HomeCoordinator(),
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        self.accountsCoordinator = accountsCoordinator
        self.projectsCoordinator = projectsCoordinator
        self.authenticatorCoordinator = authenticatorCoordinator
        self.settingsCoordinator = settingsCoordinator
        self.showsToday = featureFlags.isEnabled(.today)
        self.tabs = RootTab.available(featureFlags: featureFlags)
        self.featureFlags = featureFlags
        self.analytics = analytics
        // Deleting an account (its settings) or every account (Settings)
        // asks to pop to the root: unwind every stack, so no tab keeps
        // showing screens of an account that is gone.
        for coordinator in [accountsCoordinator, projectsCoordinator, authenticatorCoordinator, settingsCoordinator] {
            coordinator.popToRootHandler = { [weak self] in
                self?.resetStacks()
            }
        }
        // Remote Config changed a flag: the tab bar follows in place.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.applyFeatureFlags() }
            .store(in: &cancellables)
    }

    /// Whether the tab bar has the Projects tab right now.
    var showsProjectsTab: Bool { tabs.contains(.projects) }

    /// Recomputes the tab bar after a flag change. The first tab's stack
    /// unwinds only when its root switches between Today and Apps; the
    /// Projects tab appears or disappears in place (when it goes while
    /// selected, the first tab is selected). Unrelated changes leave every
    /// stack as it is.
    func applyFeatureFlags() {
        let newShowsToday = featureFlags.isEnabled(.today)
        if newShowsToday != showsToday {
            accountsCoordinator.path = NavigationPath()
            showsToday = newShowsToday
        }
        let newTabs = RootTab.available(featureFlags: featureFlags)
        if newTabs != tabs {
            if !newTabs.contains(.projects) {
                projectsCoordinator.path = NavigationPath()
            }
            tabs = newTabs
            if !newTabs.contains(selection) {
                selection = .accounts
            }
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

    /// The tab bar label's title of `tab`, with the current flags.
    func title(for tab: RootTab) -> String {
        tab.title(featureFlags: featureFlags)
    }

    /// The tab bar label's SF Symbol of `tab`, with the current flags.
    func systemImage(for tab: RootTab) -> String {
        tab.systemImage(featureFlags: featureFlags)
    }

    private func resetStacks() {
        accountsCoordinator.path = NavigationPath()
        projectsCoordinator.path = NavigationPath()
        authenticatorCoordinator.path = NavigationPath()
        settingsCoordinator.path = NavigationPath()
    }
}

// MARK: - Deep Links

/// Every deep link opens in the Apps tab, on top of the Home, as before
/// the tab bar existed — except the network audit, which lives in Settings
/// and opens on the Settings stack (Back returns to Settings), and the
/// projects list / a project, which open in the Projects tab while it exists
/// (Back returns to the list).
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
        if showsProjectsTab {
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
        }
        selection = .accounts
        accountsCoordinator.show(route)
    }

    func showAccount(_ account: AccountModel, section: RootAccountSection, routes: [HomeRoute]) {
        selection = .accounts
        accountsCoordinator.showAccount(account, section: section, routes: routes)
    }
}
