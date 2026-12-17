import Foundation
import StackProtocols
import WidgetKit

// MARK: - Protocol

@MainActor
protocol StoreAppDetailViewModelProtocol: ObservableObject {
    var uiState: StoreAppDetailUiState { get set }
    /// Reads the cache only: the detail never refreshes a store by itself
    /// (a Google Play per-app read opens a Play edit; each section refreshes
    /// when opened).
    func load() async
    func route(for section: StoreMenuSection) -> HomeRoute
    /// The store's own screen of `link`, built from the legacy models.
    func route(for link: StoreLink) async -> HomeRoute
    func toggleFavorite() async
    func toggleArchive() async
}

// MARK: - UiState

struct StoreAppDetailUiState {
    var app: StoreApp
    var account: AccountModel
    var sections: [StoreMenuSection]
    var links: [StoreLink]
    /// The most urgent cached production release, for the header.
    var headline: StoreRelease?
    /// The app's icon, as the app list row shows it (`nil`: the store tile).
    var iconURL: URL?
    var annotation: RecordAnnotation?
    var toastMessage: ToastMessage?

    var isAppInScope: Bool {
        account.allowsApp(bundleId: app.identifier)
    }

    var isFavorite: Bool { annotation?.isFavorite ?? false }
    var isArchived: Bool { annotation?.isArchived ?? false }

    /// Store-only rows of the app (signing rows are listed apart).
    var appLinks: [StoreLink] { links.filter { !$0.isSigning } }
    var signingLinks: [StoreLink] { links.filter(\.isSigning) }

    /// The platforms of the app: the record's, else the cached releases'.
    var platformsText: String?
}

// MARK: - Implementation

@MainActor
final class StoreAppDetailViewModel: StoreAppDetailViewModelProtocol {

    @Published var uiState: StoreAppDetailUiState

    private let storage: PersistentStorable
    private let repository: StoresRepository
    private let legacy: StoresLegacyStore
    private let analytics: AnalyticsTracking
    private let reloadWidgets: () -> Void

    init(
        app: StoreApp,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        reloadWidgets: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.repository = StoresRepository(storage: storage)
        self.legacy = StoresLegacyStore(storage: storage)
        self.analytics = analytics
        self.reloadWidgets = reloadWidgets
        self.uiState = StoreAppDetailUiState(
            app: app,
            account: account,
            sections: StoreMenuSection.sections(for: account),
            links: StoreLink.links(for: account)
        )
    }

    func load() async {
        let app = uiState.app
        do {
            let releases = try await repository.records(StoreRelease.self, of: app)
            uiState.headline = releases.filter(\.channel.isProduction).min { $0.status.urgency < $1.status.urgency }
            let platforms = app.platforms.isEmpty ? Array(Set(releases.compactMap(\.platform))) : app.platforms
            let names = platforms.filter { $0 != .unknown }.sorted { $0.rawValue < $1.rawValue }.map(\.displayName)
            uiState.platformsText = names.isEmpty ? nil : names.joined(separator: " · ")
            uiState.iconURL = await legacy.iconURL(of: app)
            uiState.annotation = try await repository.annotations(for: [app], accountId: app.origin.accountId)[app.id]
        } catch {
            Log.print.error("[StoreAppDetail] Cache read failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func route(for section: StoreMenuSection) -> HomeRoute {
        let app = uiState.app, account = uiState.account
        switch section {
        case .releases: return .storeReleases(app: app, account: account)
        case .builds: return .storeBuilds(app: app, account: account)
        case .testers: return .storeTesterGroups(app: app, account: account)
        case .listings: return .storeListings(app: app, account: account)
        case .reviews:
            // The already-unified reviews screens; the package name is both
            // the app id and the bundle id on Google Play.
            return .ratingsReviews(appId: app.origin.externalId, bundleId: app.identifier, appName: app.name, account: account)
        case .team: return .teamMembers(account: account, app: app)
        }
    }

    func route(for link: StoreLink) async -> HomeRoute {
        let app = uiState.app, account = uiState.account
        let appId = app.origin.externalId
        switch link {
        case .appStoreConnectPage:
            return .appDetail(app: await legacy.appModelForLinks(of: app), account: account)
        case .testFlight:
            return .testFlight(appId: appId, account: account)
        case .appInformation:
            return .appInformation(app: await legacy.appModelForLinks(of: app), account: account)
        case .appPrivacy:
            return .appPrivacy(appId: appId, account: account)
        case .appAccessibility:
            return .appAccessibility(appId: appId, account: account)
        case .history:
            return .appHistory(appId: appId, account: account)
        case .submissions:
            return .submissions(appId: appId, appName: app.name, account: account)
        case .analytics:
            return .analyticsReports(appId: appId, appName: app.name, account: account)
        case .certificates:
            return .certificatesList(account)
        case .identifiers:
            return .identifiersList(account)
        case .profiles:
            return .profilesList(account)
        case .devices:
            return .devicesList(account)
        case .googlePlayPage:
            return .googlePlayAppDetail(app: await legacy.playItemForLinks(of: app), account: account)
        case .tracks:
            return .googlePlayTracks(app: await legacy.playItemForLinks(of: app), account: account)
        case .appDetails:
            return .googlePlayAppInfo(app: await legacy.playItemForLinks(of: app), account: account)
        }
    }

    func toggleFavorite() async {
        analytics.track(.buttonTap(.favorite, on: .storeAppDetail))
        let value = !uiState.isFavorite
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        do {
            uiState.annotation = try await repository.setFavorite(value, app: uiState.app)
            uiState.toastMessage = ToastMessage(
                StackPinAction.toast(isPinned: value),
                icon: StackPinAction.toastSystemImage(isPinned: value)
            )
            analytics.track(.action(.toggleFavorite, on: .storeAppDetail, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.toggleFavorite, on: .storeAppDetail, result: .failure, parameters: parameters))
        }
    }

    func toggleArchive() async {
        analytics.track(.buttonTap(uiState.isArchived ? .unarchive : .archive, on: .storeAppDetail))
        let value = !uiState.isArchived
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        do {
            uiState.annotation = try await repository.setArchived(value, app: uiState.app)
            reloadWidgets()
            uiState.toastMessage = ToastMessage(
                StackHideAction.appToast(isHidden: value),
                icon: StackHideAction.toastSystemImage(isHidden: value)
            )
            analytics.track(.action(.toggleArchive, on: .storeAppDetail, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.toggleArchive, on: .storeAppDetail, result: .failure, parameters: parameters))
        }
    }
}
