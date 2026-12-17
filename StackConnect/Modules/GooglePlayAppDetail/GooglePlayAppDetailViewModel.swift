import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol GooglePlayAppDetailViewModelProtocol: ObservableObject {
    var uiState: GooglePlayAppDetailUiState { get set }
    /// Reads the local cache only — this screen never calls Google.
    func load() async
    /// `nil` when the user may open `section`, otherwise why not. A pure query.
    func denial(for section: GooglePlayAppDetailSection) -> String?
    /// Shows the "Permission Denied" alert with `message`.
    func presentDenial(_ message: String)
    /// Write actions a release row's swipe offers, mirroring the release
    /// detail's bottom bar (plan R8). Empty when writes aren't allowed or the
    /// tracks cache doesn't hold the release.
    func releaseActions(for row: GooglePlayAppDetailReleaseRow, in section: GooglePlayAppDetailTrackSection) -> [GooglePlayReleaseAction]
    /// The toolbar's pin: pins the app to the top of the Google Play app
    /// list (or unpins it). Optimistic, reverted when the save fails.
    func toggleFavorite() async
    /// The "…" menu's Show / Hide: hides the app from the list (it moves to
    /// Hidden Apps) or brings it back. Optimistic, reverted when the save fails.
    func toggleArchive() async
}

// MARK: - Sections

/// Menu entries of a Google Play app.
enum GooglePlayAppDetailSection: CaseIterable, Identifiable {
    case ratingsReviews
    case storeListings
    case tracks
    case appDetails

    var id: Self { self }

    var title: String {
        switch self {
        case .ratingsReviews: return String(localized: "Ratings & Reviews")
        case .storeListings:  return String(localized: "Store Listings")
        case .tracks:         return String(localized: "Tracks & Releases")
        case .appDetails:     return String(localized: "App Details")
        }
    }

    var icon: String {
        switch self {
        case .ratingsReviews: return "star.fill"
        case .storeListings:  return "text.below.photo.fill"
        case .tracks:         return "square.stack.3d.up.fill"
        case .appDetails:     return "info.circle.fill"
        }
    }

    /// Read through a temporary Play edit, which cancels an edit the same
    /// service account has open for the app (see `GooglePlayAppDetailsFetching`).
    /// These sections load only when the user opens them.
    var opensPlayEdit: Bool {
        self != .ratingsReviews
    }

    /// Account rule needed to view the section.
    var requiredResource: AccountRuleResource {
        switch self {
        case .ratingsReviews:              return .review
        case .tracks:                      return .version
        case .storeListings, .appDetails:  return .apps
        }
    }
}

// MARK: - Releases

/// One release row of the app detail's track sections (prototype screen 2).
struct GooglePlayAppDetailReleaseRow: Hashable, Identifiable {
    let key: GooglePlayReleaseKey
    /// Short release name ("4.2.0").
    let title: String
    let versionCodes: [String]
    /// From `releases.list`; `nil` when only the tracks cache knows the release.
    let lifecycleState: GooglePlayReleaseLifecycleState?
    /// From the tracks cache (edit-based), when it holds this release.
    let release: GooglePlayReleaseModel?

    var id: GooglePlayReleaseKey { key }

    /// Status badge ("Rolling out", "Completed"…), tracks cache only.
    var status: GooglePlayReleaseStatus? { release?.status }

    /// Staged rollout fraction, tracks cache only, while rolling out or halted.
    var rolloutFraction: Double? { release?.rolloutFraction }
}

/// A track section of the app detail: its releases, newest first.
struct GooglePlayAppDetailTrackSection: Hashable, Identifiable {
    let track: String
    let rows: [GooglePlayAppDetailReleaseRow]

    var id: String { track }
    var kind: GooglePlayTrackKind { GooglePlayTrackKind(track: track) }

    /// Sections from the cached release summaries (plan R1), each row
    /// enriched with its status and rollout from the tracks cache when that
    /// holds the same release (R7). Without summaries, the tracks cache alone
    /// (no lifecycle line). Tracks without a release are left out.
    static func build(
        summaries: GooglePlayReleaseSummariesCache?,
        tracks: [GooglePlayTrackModel]?
    ) -> [GooglePlayAppDetailTrackSection] {
        var cachedReleases: [GooglePlayReleaseKey: GooglePlayReleaseModel] = [:]
        for track in tracks ?? [] {
            for release in track.releases {
                cachedReleases[release.releaseKey(track: track.track)] = release
            }
        }

        if let summaries, !summaries.summaries.isEmpty {
            return summaries.tracks.map { entry in
                let titles = disambiguatedTitles(entry.releases.map { ($0.shortName, $0.name) })
                return GooglePlayAppDetailTrackSection(track: entry.track, rows: zip(entry.releases, titles).map { summary, title in
                    GooglePlayAppDetailReleaseRow(
                        key: summary.releaseKey,
                        title: title,
                        versionCodes: summary.versionCodes,
                        lifecycleState: summary.lifecycleState,
                        release: cachedReleases[summary.releaseKey]
                    )
                })
            }
        }

        return GooglePlayTrackModel.sorted(tracks ?? []).compactMap { track in
            guard !track.releases.isEmpty else { return nil }
            let titles = disambiguatedTitles(track.releases.map { ($0.shortName, $0.name) })
            return GooglePlayAppDetailTrackSection(track: track.track, rows: zip(track.releases, titles).map { release, title in
                GooglePlayAppDetailReleaseRow(
                    key: release.releaseKey(track: track.track),
                    title: title,
                    versionCodes: release.versionCodes,
                    lifecycleState: nil,
                    release: release
                )
            })
        }
    }
}

extension GooglePlayAppDetailTrackSection {

    /// Short names ("4.3.0"), except where two releases of the section share
    /// one: those keep their full name ("4.3.0 (4305)").
    static func disambiguatedTitles(_ names: [(short: String, full: String?)]) -> [String] {
        let counts = Dictionary(names.map { ($0.short, 1) }, uniquingKeysWith: +)
        return names.map { name in
            guard counts[name.short, default: 0] > 1, let full = name.full, !full.isEmpty else { return name.short }
            return full
        }
    }
}

// MARK: - UiState

struct GooglePlayAppDetailUiState {
    var account: AccountModel
    var app: GooglePlayAppItem
    /// Default store-listing language from the cached App Details, if any.
    var defaultLanguage: String?
    var permissionDeniedMessage: String?
    var toastMessage: ToastMessage?
    /// One section per track with a release, from the caches only.
    var releaseSections: [GooglePlayAppDetailTrackSection] = []
    /// The Revenue row (`RevenueAvailability`).
    var showsRevenue = false

    /// Release sections and "See all tracks" need the `version` rule (R5).
    var canViewReleases: Bool {
        account.canView(.version)
    }

    /// Per-app scope of an imported account. The app list never shows an app
    /// outside it; this guards the screen itself too.
    var isAppInScope: Bool {
        account.allowsApp(bundleId: app.packageName)
    }

    let reviewSections: [GooglePlayAppDetailSection] = [.ratingsReviews]
    /// The edit-based store sections, grouped under the edit side-effect
    /// footer. Tracks are reached through "See all tracks" under the release
    /// sections.
    let storeSections: [GooglePlayAppDetailSection] = [.storeListings, .appDetails]

    /// The edit side-effect footer under Store presence. Google keeps one open
    /// edit per caller and app: the service account, or the Google account a
    /// "Sign in with Google" account signed in with.
    var storeSectionsFooter: String {
        switch account.authMethod {
        case .keyFile, .appleIdSignIn, .accessToken:
            return String(localized: "Opening these sections briefly opens a Play edit to read the data. Google allows one open edit per service account and app, so this cancels any edit this service account has open for the app — for example, a CI upload in progress. If your CI publishes with this service account, add a separate read-only one here instead.")
        case .googleSignIn:
            return String(localized: "Opening these sections briefly opens a Play edit to read the data. Google allows one open edit per account and app, so this cancels any edit open with your Google account for the app.",
                          comment: "Footer under Store presence on a Google Play app added with Sign in with Google, explaining the side effect of reading these sections through a temporary Play edit.")
        }
    }
}

// MARK: - Implementation

/// Menu of a Google Play app.
///
/// Edit side-effect mitigation: store listings, tracks and app details are read
/// through a temporary Play edit, so nothing here (nor in any background path)
/// fetches them. Each section loads only when the user opens it; this screen
/// only reads the local caches — the release status comes from the summaries
/// the app list fetched (edit-free), the rollout and status badges from the
/// tracks cache when the user opened Tracks before.
@MainActor
final class GooglePlayAppDetailViewModel: GooglePlayAppDetailViewModelProtocol {

    @Published var uiState: GooglePlayAppDetailUiState

    private let storage: PersistentStorable
    private let featureFlags: FeatureFlags
    private let analytics: AnalyticsTracking
    private let notificationCenter: NotificationCenter
    private let flagStore: GooglePlayAppFlagStore
    /// Refreshes the widgets' dashboard snapshot (a hidden app's data leaves it).
    private let dashboardDidChange: @MainActor (PersistentStorable) async -> Void

    init(
        app: GooglePlayAppItem,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        featureFlags: FeatureFlags = .shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        notificationCenter: NotificationCenter = .default,
        dashboardDidChange: @escaping @MainActor (PersistentStorable) async -> Void = { await WidgetDashboardSnapshotWriter.write(storage: $0) }
    ) {
        self.uiState = GooglePlayAppDetailUiState(account: account, app: app)
        let resolvedStorage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = resolvedStorage
        self.featureFlags = featureFlags
        self.analytics = analytics
        self.notificationCenter = notificationCenter
        self.flagStore = GooglePlayAppFlagStore(storage: resolvedStorage)
        self.dashboardDidChange = dashboardDidChange
        self.uiState.showsRevenue = RevenueAvailability.isAvailable(for: account, featureFlags: featureFlags)
    }

    func load() async {
        guard uiState.isAppInScope else { return }
        await loadFlags()
        let detailsCache = GooglePlayAppCacheStore<GooglePlayAppDetailsCache>(
            storage: storage,
            accountId: uiState.account.id,
            packageName: uiState.app.packageName
        )
        uiState.defaultLanguage = await detailsCache.load()?.details.defaultLanguage

        guard uiState.canViewReleases else {
            uiState.releaseSections = []
            return
        }
        let summaries = await GooglePlayAppCacheStore<GooglePlayReleaseSummariesCache>(
            storage: storage, accountId: uiState.account.id, packageName: uiState.app.packageName
        ).load()
        let tracks = await GooglePlayAppCacheStore<GooglePlayTracksCache>(
            storage: storage, accountId: uiState.account.id, packageName: uiState.app.packageName
        ).load()
        uiState.releaseSections = GooglePlayAppDetailTrackSection.build(summaries: summaries, tracks: tracks?.tracks)
    }

    func denial(for section: GooglePlayAppDetailSection) -> String? {
        GooglePlayAppSectionAccess.denialMessage(
            account: uiState.account,
            app: uiState.app,
            resource: section.requiredResource
        )
    }

    func presentDenial(_ message: String) {
        uiState.permissionDeniedMessage = message
    }

    func releaseActions(for row: GooglePlayAppDetailReleaseRow, in section: GooglePlayAppDetailTrackSection) -> [GooglePlayReleaseAction] {
        guard let release = row.release else { return [] }
        let account = uiState.account
        let app = uiState.app
        return GooglePlayReleaseActions.actions(for: release, on: section.kind, lifecycleState: row.lifecycleState)
            .filter { GooglePlayReleaseWriteAccess.isAllowed($0.writeKind, account: account, app: app, featureFlags: featureFlags) }
    }

    // MARK: - Pin / Hide

    func toggleFavorite() async {
        analytics.track(.buttonTap(.favorite, on: .googlePlayAppDetail))
        let value = !uiState.app.isFavorite
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        uiState.app.isFavorite = value
        do {
            try await flagStore.write(packageName: uiState.app.packageName, accountId: uiState.account.id, isFavorite: value)
            notificationCenter.post(name: .googlePlayAppFlagsDidChange, object: uiState.account.id)
            uiState.toastMessage = ToastMessage(StackPinAction.toast(isPinned: value),
                                                icon: StackPinAction.toastSystemImage(isPinned: value))
            Log.print.info("[GooglePlayAppDetail] Toggled favorite for \(self.uiState.app.packageName): \(value)")
            analytics.track(.action(.toggleFavorite, on: .googlePlayAppDetail, result: .success, parameters: parameters))
        } catch {
            uiState.app.isFavorite = !value
            Log.print.error("[GooglePlayAppDetail] Toggle favorite failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.toggleFavorite, on: .googlePlayAppDetail, result: .failure, parameters: parameters))
        }
    }

    func toggleArchive() async {
        analytics.track(.buttonTap(uiState.app.isArchived ? .unarchive : .archive, on: .googlePlayAppDetail))
        let value = !uiState.app.isArchived
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        uiState.app.isArchived = value
        do {
            try await flagStore.write(packageName: uiState.app.packageName, accountId: uiState.account.id, isArchived: value)
            notificationCenter.post(name: .googlePlayAppFlagsDidChange, object: uiState.account.id)
            await dashboardDidChange(storage)
            uiState.toastMessage = ToastMessage(StackHideAction.stateToast(isHidden: value),
                                                icon: StackHideAction.toastSystemImage(isHidden: value))
            Log.print.info("[GooglePlayAppDetail] Toggled archive for \(self.uiState.app.packageName): \(value)")
            analytics.track(.action(.toggleArchive, on: .googlePlayAppDetail, result: .success, parameters: parameters))
        } catch {
            uiState.app.isArchived = !value
            Log.print.error("[GooglePlayAppDetail] Toggle archive failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.toggleArchive, on: .googlePlayAppDetail, result: .failure, parameters: parameters))
        }
    }

    /// The stored pin / hidden flags: the item this screen was opened with
    /// may be older than the list's (e.g. a deep link or a project row).
    private func loadFlags() async {
        let key = GooglePlayAppItem.cacheKey(accountId: uiState.account.id)
        guard let items = try? await storage.fetch([GooglePlayAppItem].self, id: key),
              let stored = items.first(where: { $0.packageName == uiState.app.packageName }) else { return }
        uiState.app.isFavorite = stored.isFavorite
        uiState.app.isArchived = stored.isArchived
    }
}
