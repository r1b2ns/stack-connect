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
    /// The Authenticator's codes list.
    case authenticator
    /// The Settings screen as a tab root.
    case settings

    /// The tab's title. The first tab is "Today" while flag `today` is ON
    /// (its root is the Today feed), "Apps" otherwise; its raw value never
    /// changes (saved selection, analytics).
    func title(featureFlags: FeatureFlags) -> String {
        switch self {
        case .accounts:
            return featureFlags.isEnabled(.today)
                ? String(localized: "today.tab.title", defaultValue: "Today", comment: "Today tab title and screen title (flag today): the feed of what is live, what needs attention and the numbers of every account. Kept as \"Today\" in every language (product name).")
                : String(localized: "Apps")
        case .authenticator: return String(localized: "Authenticator", comment: "Authenticator tab title and screen title.")
        case .settings:      return String(localized: "Settings")
        }
    }

    /// The tab's SF Symbol: `sun.max` for Today (flag `today` ON),
    /// `apps.iphone` for Apps.
    func systemImage(featureFlags: FeatureFlags) -> String {
        switch self {
        case .accounts:      return featureFlags.isEnabled(.today) ? "sun.max" : "apps.iphone"
        case .authenticator: return "lock.shield"
        case .settings:      return "gearshape"
        }
    }

    /// `title(featureFlags:)` with the app's flags.
    var title: String { title(featureFlags: .shared) }

    /// `systemImage(featureFlags:)` with the app's flags.
    var systemImage: String { systemImage(featureFlags: .shared) }

    /// `destination` of the `navigate` action. The Apps tab is the
    /// iPhone Home, the compact counterpart of the split view's dashboard.
    var analyticsDestination: AnalyticsSidebarDestination {
        switch self {
        case .accounts:      return .dashboard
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
/// Owned by `AppRootViewFactory`, so the tab and both stacks survive
/// size-class changes.
@MainActor
final class RootTabCoordinator: ObservableObject {

    @Published private(set) var selection: RootTab = .accounts

    let accountsCoordinator: HomeCoordinator
    let authenticatorCoordinator: HomeCoordinator
    let settingsCoordinator: HomeCoordinator
    /// The first tab is Today (flag `today`), recomputed on every flag
    /// change (`FeatureFlagsStore.changes`).
    @Published private(set) var showsToday: Bool
    private let featureFlags: FeatureFlags

    private let analytics: AnalyticsTracking
    private var cancellables = Set<AnyCancellable>()

    init(
        accountsCoordinator: HomeCoordinator = HomeCoordinator(),
        authenticatorCoordinator: HomeCoordinator = HomeCoordinator(),
        settingsCoordinator: HomeCoordinator = HomeCoordinator(),
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        self.accountsCoordinator = accountsCoordinator
        self.authenticatorCoordinator = authenticatorCoordinator
        self.settingsCoordinator = settingsCoordinator
        self.showsToday = featureFlags.isEnabled(.today)
        self.featureFlags = featureFlags
        self.analytics = analytics
        // Deleting an account (its settings) or every account (Settings)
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
        // Remote Config changed a flag: the tab bar follows in place.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.applyFeatureFlags() }
            .store(in: &cancellables)
    }

    /// Recomputes the first tab's root after a flag change. The first tab's
    /// stack unwinds only when its root switches between Today and Apps;
    /// unrelated changes leave every stack as it is.
    func applyFeatureFlags() {
        let newShowsToday = featureFlags.isEnabled(.today)
        if newShowsToday != showsToday {
            accountsCoordinator.path = NavigationPath()
            showsToday = newShowsToday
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
        authenticatorCoordinator.path = NavigationPath()
        settingsCoordinator.path = NavigationPath()
    }
}

// MARK: - Deep Links

/// Every deep link opens in the Apps tab, on top of the Home, as before
/// the tab bar existed — except the network audit, which lives in Settings
/// and opens on the Settings stack (Back returns to Settings).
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
}
