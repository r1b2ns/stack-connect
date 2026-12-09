import Foundation
import StackCore

// MARK: - Stored store data of a scope

/// What the project widgets read from the stores, already narrowed to a
/// scope: the stored accounts, the App Store apps (`AppModel`) and the Google
/// Play apps with their release caches. Stored data only, no network.
struct ProjectStoreData {
    var accounts: [String: AccountModel] = [:]
    /// Not archived, of a known account, in the scope; sorted by name.
    var appStoreApps: [AppModel] = []
    /// Allowed to the resource asked, not archived, in the scope; sorted by name.
    var googlePlay: [GooglePlayDashboardSource] = []
}

enum ProjectWidgetDataLoader {

    /// - Parameter resource: what the Play accounts must be allowed to view
    ///   (`.version` for release widgets, `.review` for ratings).
    static func loadStores(
        storage: PersistentStorable,
        scope: WidgetScope,
        resource: AccountRuleResource = .version
    ) async -> ProjectStoreData {
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        let allApps: [AppModel]
        do {
            allApps = try await storage.fetchAll(AppModel.self)
        } catch {
            Log.print.error("[Widget][Project] Failed to load apps: \(error.localizedDescription)")
            allApps = []
        }
        let apps = scope.filterAppStoreApps(HomeWidgetDataLoader.filterKnownAccounts(
            allApps.filter { !$0.isArchived },
            accountsMap: accounts
        ))
        let play = scope.filterGooglePlaySources(await HomeWidgetDataLoader.loadGooglePlaySources(
            storage: storage, accounts: accounts, requiring: resource, includesReleaseCaches: true
        ))
        return ProjectStoreData(
            accounts: accounts,
            appStoreApps: apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
            googlePlay: play.sorted { $0.app.displayName.localizedCaseInsensitiveCompare($1.app.displayName) == .orderedAscending }
        )
    }

    /// The best known date of each App Store version id: its phased release's
    /// start (`phased.<id>`), else the version's creation date from the
    /// cached versions (`version.<id>`, written when a version list was
    /// opened). Ids without either are left out.
    static func appStoreVersionDates(ids: Set<String>, storage: PersistentStorable) async -> [String: Date] {
        guard !ids.isEmpty else { return [:] }
        var dates: [String: Date] = [:]
        for id in ids {
            if let phased = try? await storage.fetch(PhasedReleaseModel.self, id: "phased.\(id)"), let start = phased.startDate {
                dates[id] = start
            }
        }
        let missing = ids.subtracting(dates.keys)
        if !missing.isEmpty, let versions = try? await storage.fetchAll(AppStoreVersionModel.self) {
            for version in versions where missing.contains(version.id) {
                if let created = version.createdDate { dates[version.id] = created }
            }
        }
        return dates
    }
}

// MARK: - Release status rows

/// One platform's release state in a project widget: an App Store platform
/// version, or a Google Play app's production release.
struct ProjectReleaseStatusRow: Identifiable, Hashable {
    let id: String
    let service: ProjectLinkService
    let platform: DashboardPlatform?
    /// The Google Play track (raw name); `nil` for App Store rows.
    let track: String?
    let appName: String
    let iconUrl: String?
    let version: String?
    let statusText: String
    let statusColor: DashboardStatusColor
    /// A Google Play staged rollout in progress or halted, `0…1`.
    let rollout: Double?
    let isHalted: Bool
    /// On sale (App Store) or published / rolling out (Google Play).
    let isLive: Bool
    /// The App Store version id, when known.
    let versionId: String?
    let accountId: String
    let account: AccountModel?
    let target: DashboardTarget

    var iconURL: URL? { iconUrl.flatMap(URL.init(string:)) }

    /// Whether the row shows `version` (normalized: "2.6" is "2.6.0").
    /// The Play track as Play Console names it ("Production").
    var trackName: String? { track.map { GooglePlayTrackKind(track: $0).displayName } }

    func shows(version other: String?) -> Bool {
        guard let mine = ProjectVersionString.normalized(version),
              let theirs = ProjectVersionString.normalized(other) else { return false }
        return mine == theirs
    }
}

/// Builds the store rows of the project widgets from stored data.
enum ProjectReleaseStatusBuilder {

    // MARK: App Store

    /// One row per platform of each app: its latest version
    /// (`AppModel.platformVersions`), or the app's own state for data stored
    /// before per-platform versions existed.
    static func appStoreRows(_ apps: [AppModel], accounts: [String: AccountModel]) -> [ProjectReleaseStatusRow] {
        apps.flatMap { app -> [ProjectReleaseStatusRow] in
            platformVersions(of: app).compactMap { version in
                guard version.appStoreState != nil || version.versionString != nil else { return nil }
                return appStoreRow(app, version: version, accounts: accounts)
            }
        }
    }

    /// The versions on sale of each app, per platform: a still-phasing
    /// `readyForSale` version kept behind a newer prepared one
    /// (`awaitingVersions`) and the latest per platform when on sale.
    static func appStoreLiveRows(_ apps: [AppModel], accounts: [String: AccountModel]) -> [ProjectReleaseStatusRow] {
        apps.flatMap { app -> [ProjectReleaseStatusRow] in
            var seen = Set<String>()
            return ((app.awaitingVersions ?? []) + platformVersions(of: app))
                .filter { $0.appStoreState == .readyForSale || $0.appStoreState == .preorderReadyForSale }
                .filter { seen.insert("\($0.platform).\($0.versionString ?? "-")").inserted }
                .map { appStoreRow(app, version: $0, accounts: accounts) }
        }
    }

    private static func platformVersions(of app: AppModel) -> [AppPlatformVersion] {
        if let versions = app.platformVersions, !versions.isEmpty { return versions }
        return [AppPlatformVersion(platform: app.platform ?? "IOS", appStoreState: app.appStoreState, versionString: app.versionString)]
    }

    private static func appStoreRow(_ app: AppModel, version: AppPlatformVersion, accounts: [String: AccountModel]) -> ProjectReleaseStatusRow {
        let state = version.appStoreState
        return ProjectReleaseStatusRow(
            id: "asc.\(app.accountId).\(app.id).\(version.platform).\(version.versionString ?? "-")",
            service: .appStore,
            platform: DashboardPlatform(raw: version.platform),
            track: nil,
            appName: app.name,
            iconUrl: version.iconUrl ?? app.iconUrl,
            version: version.versionString,
            statusText: state?.displayName ?? String(localized: "Unknown"),
            statusColor: state.map { DashboardStatusColor($0.color) } ?? .gray,
            rollout: nil,
            isHalted: false,
            isLive: state == .readyForSale || state == .preorderReadyForSale,
            versionId: version.id,
            accountId: app.accountId,
            account: accounts[app.accountId],
            target: .appStore(app)
        )
    }

    // MARK: Google Play

    /// The production release of each Play app: the newest release the
    /// (edit-free) summaries list, with its rollout from the tracks cache
    /// when it holds the same release; else the tracks cache's newest
    /// non-draft production release. Apps with no production release are
    /// left out.
    static func googlePlayProductionRows(_ sources: [GooglePlayDashboardSource]) -> [ProjectReleaseStatusRow] {
        sources.compactMap { source in
            trackRow(source, track: "production")
        }
    }

    /// The headline release of every track of each Play app (production →
    /// testing → custom), with rollouts from the tracks cache.
    static func googlePlayTrackRows(_ source: GooglePlayDashboardSource) -> [ProjectReleaseStatusRow] {
        var tracks: [String] = source.summaries?.tracks.map(\.track) ?? []
        for track in GooglePlayTrackModel.sorted(source.tracks?.tracks ?? []) where !tracks.contains(track.track) {
            if track.releases.contains(where: { $0.status != .draft }) { tracks.append(track.track) }
        }
        let ordered = GooglePlayTrackModel.sorted(tracks.map { GooglePlayTrackModel(track: $0, releases: []) }).map(\.track)
        return ordered.compactMap { trackRow(source, track: $0) }
    }

    /// The release of `track` (case-insensitive name) of one Play app.
    static func trackRow(_ source: GooglePlayDashboardSource, track: String) -> ProjectReleaseStatusRow? {
        let kind = GooglePlayTrackKind(track: track)
        let summaries = source.summaries?.summaries.filter { $0.trackKind == kind } ?? []
        let cachedTrack = source.tracks?.tracks.first { $0.kind == kind }

        if let summary = GooglePlayReleaseSummaryModel.headline(of: summaries) {
            let cached = cachedTrack?.releases.first {
                GooglePlayReleaseKey(track: summary.track, versionCodes: $0.versionCodes) == summary.releaseKey
            }
            let rollout = cached?.rolloutFraction
            let halted = cached?.status == .halted
            return playRow(
                source,
                track: summary.track,
                version: summary.name == nil ? nil : summary.shortName,
                fallbackVersion: summary.shortName,
                statusText: rollout.map { rolloutText($0, halted: halted) } ?? summary.lifecycleState.displayName,
                statusColor: rollout != nil ? (halted ? .orange : .blue) : DashboardStatusColor(summary.lifecycleState),
                rollout: rollout,
                isHalted: halted,
                isLive: summary.lifecycleState == .published || rollout != nil,
                codes: summary.releaseKey.versionCodes
            )
        }
        guard let cachedTrack,
              let release = cachedTrack.releases
                .filter({ $0.status != .draft })
                .max(by: { highestCode($0.versionCodes) < highestCode($1.versionCodes) }) else {
            return nil
        }
        let rollout = release.rolloutFraction
        let halted = release.status == .halted
        return playRow(
            source,
            track: cachedTrack.track,
            version: release.name == nil ? nil : release.shortName,
            fallbackVersion: release.shortName,
            statusText: rollout.map { rolloutText($0, halted: halted) } ?? release.status.displayName,
            statusColor: statusColor(of: release.status),
            rollout: rollout,
            isHalted: halted,
            isLive: release.status == .completed || rollout != nil,
            codes: release.versionCodes.sorted()
        )
    }

    // swiftlint:disable:next function_parameter_count
    private static func playRow(
        _ source: GooglePlayDashboardSource,
        track: String,
        version: String?,
        fallbackVersion: String,
        statusText: String,
        statusColor: DashboardStatusColor,
        rollout: Double?,
        isHalted: Bool,
        isLive: Bool,
        codes: [String]
    ) -> ProjectReleaseStatusRow {
        ProjectReleaseStatusRow(
            id: "play.\(source.account.id).\(source.app.packageName).\(track).\(codes.joined(separator: "-"))",
            service: .googlePlay,
            platform: .android,
            track: track,
            appName: source.app.displayName,
            iconUrl: source.app.iconUrl,
            version: version ?? fallbackVersion,
            statusText: statusText,
            statusColor: statusColor,
            rollout: rollout,
            isHalted: isHalted,
            isLive: isLive,
            versionId: nil,
            accountId: source.account.id,
            account: source.account,
            target: .googlePlay(source.app)
        )
    }

    static func rolloutText(_ fraction: Double, halted: Bool) -> String {
        let percent = fraction.formatted(.percent.precision(.fractionLength(0...1)))
        return halted
            ? String(localized: "Halted at \(percent)", comment: "Project widgets: a halted Google Play staged rollout, with its percentage.")
            : String(localized: "Rolling out \(percent)", comment: "Project widgets: a Google Play staged rollout in progress, with its percentage.")
    }

    static func statusColor(of status: GooglePlayReleaseStatus) -> DashboardStatusColor {
        switch status {
        case .completed:  return .green
        case .inProgress: return .blue
        case .halted:     return .orange
        case .draft, .unknown: return .gray
        }
    }

    private static func highestCode(_ codes: [String]) -> Int64 {
        codes.compactMap(Int64.init).max() ?? 0
    }
}

// MARK: - Current release

/// The Current Release widget's content: the newest version across the
/// project's stores and each platform's state.
struct CurrentReleaseSummary: Hashable {
    /// The newest version any platform shows (`ProjectVersionString`).
    let latestVersion: String?
    /// App Store platforms first, then Google Play apps.
    let rows: [ProjectReleaseStatusRow]

    static let empty = CurrentReleaseSummary(latestVersion: nil, rows: [])

    /// The rows showing the latest version, then the others ("behind").
    var rowsOnLatest: [ProjectReleaseStatusRow] { rows.filter { $0.shows(version: latestVersion) } }
    var rowsBehind: [ProjectReleaseStatusRow] { rows.filter { !$0.shows(version: latestVersion) } }

    static func build(_ data: ProjectStoreData) -> CurrentReleaseSummary {
        let rows = ProjectReleaseStatusBuilder.appStoreRows(data.appStoreApps, accounts: data.accounts)
            + ProjectReleaseStatusBuilder.googlePlayProductionRows(data.googlePlay)
        return CurrentReleaseSummary(latestVersion: ProjectVersionString.newest(rows.compactMap(\.version)), rows: rows)
    }
}

// MARK: - Project apps

/// One linked store app of the Project Apps widget.
struct ProjectAppRow: Identifiable, Hashable {
    let id: String
    let service: ProjectLinkService
    let appName: String
    let iconUrl: String?
    let platforms: [DashboardPlatform]
    let version: String?
    let statusText: String?
    let statusColor: DashboardStatusColor
    let accountId: String
    let account: AccountModel?
    let target: DashboardTarget

    var iconURL: URL? { iconUrl.flatMap(URL.init(string:)) }

    /// App Store apps then Google Play apps, each by name.
    static func build(_ data: ProjectStoreData) -> [ProjectAppRow] {
        let appStore = data.appStoreApps.map { app -> ProjectAppRow in
            let platforms = (app.platformVersions ?? []).compactMap { DashboardPlatform(raw: $0.platform) }
            return ProjectAppRow(
                id: "asc.\(app.accountId).\(app.id)",
                service: .appStore,
                appName: app.name,
                iconUrl: app.iconUrl,
                platforms: platforms.isEmpty ? [DashboardPlatform(raw: app.platform) ?? .iOS] : platforms.sorted { $0.sortRank < $1.sortRank },
                version: app.versionString,
                statusText: app.appStoreState?.displayName,
                statusColor: app.appStoreState.map { DashboardStatusColor($0.color) } ?? .gray,
                accountId: app.accountId,
                account: data.accounts[app.accountId],
                target: .appStore(app)
            )
        }
        let play = data.googlePlay.map { source -> ProjectAppRow in
            let row = ProjectReleaseStatusBuilder.trackRow(source, track: "production")
                ?? ProjectReleaseStatusBuilder.googlePlayTrackRows(source).first
            return ProjectAppRow(
                id: "play.\(source.account.id).\(source.app.packageName)",
                service: .googlePlay,
                appName: source.app.displayName,
                iconUrl: source.app.iconUrl,
                platforms: [.android],
                version: row?.version,
                statusText: row?.statusText,
                statusColor: row?.statusColor ?? .gray,
                accountId: source.account.id,
                account: source.account,
                target: .googlePlay(source.app)
            )
        }
        return appStore + play
    }
}

// MARK: - Play tracks

/// One Play app of the Google Play Tracks widget, with a row per track.
struct PlayTracksApp: Identifiable, Hashable {
    let id: String
    let appName: String
    let iconUrl: String?
    let rows: [ProjectReleaseStatusRow]
    /// When the rollout percentages were read (tracks cache).
    let rolloutAsOf: Date?
    let accountId: String
    let account: AccountModel?
    let target: DashboardTarget

    var iconURL: URL? { iconUrl.flatMap(URL.init(string:)) }
    var hasRollout: Bool { rows.contains { $0.rollout != nil } }

    static func build(_ sources: [GooglePlayDashboardSource]) -> [PlayTracksApp] {
        sources.map { source in
            PlayTracksApp(
                id: "play.\(source.account.id).\(source.app.packageName)",
                appName: source.app.displayName,
                iconUrl: source.app.iconUrl,
                rows: ProjectReleaseStatusBuilder.googlePlayTrackRows(source),
                rolloutAsOf: source.tracks?.fetchedAt,
                accountId: source.account.id,
                account: source.account,
                target: .googlePlay(source.app)
            )
        }
    }
}

// MARK: - Ratings

/// Average rating and unanswered reviews of a set of reviews.
struct RatingAggregate: Hashable {
    let reviewCount: Int
    /// `nil` without reviews.
    let average: Double?
    let unanswered: Int

    static let empty = RatingAggregate(reviewCount: 0, average: nil, unanswered: 0)

    init(reviewCount: Int, average: Double?, unanswered: Int) {
        self.reviewCount = reviewCount
        self.average = average
        self.unanswered = unanswered
    }

    init(_ reviews: [CustomerReviewModel]) {
        let ratings = reviews.map(\.rating).filter { (1...5).contains($0) }
        self.reviewCount = reviews.count
        self.average = ratings.isEmpty ? nil : Double(ratings.reduce(0, +)) / Double(ratings.count)
        self.unanswered = reviews.filter { !$0.hasResponse }.count
    }
}

/// One app of the Ratings widget.
struct RatingAppRow: Identifiable, Hashable {
    let id: String
    let provider: ProviderType
    let appName: String
    let iconUrl: String?
    let platform: DashboardPlatform?
    let rating: RatingAggregate
    let accountId: String
    let account: AccountModel?
    let target: DashboardTarget

    var iconURL: URL? { iconUrl.flatMap(URL.init(string:)) }
}

/// The Ratings widget's content, from the reviews synced to the device (the
/// latest reviews of each app, not the store's all-time rating).
struct RatingAllStoresSummary: Hashable {
    let overall: RatingAggregate
    /// `nil` when the project has no app of that store with reviews.
    let appStore: RatingAggregate?
    let googlePlay: RatingAggregate?
    /// Apps with reviews, most unanswered first, then by name.
    let apps: [RatingAppRow]

    static let empty = RatingAllStoresSummary(overall: .empty, appStore: nil, googlePlay: nil, apps: [])

    static func build(reviews: [CustomerReviewModel], data: ProjectStoreData) -> RatingAllStoresSummary {
        let rows = DashboardEntryBuilder.reviews(
            reviews,
            appStoreApps: data.appStoreApps,
            googlePlaySources: data.googlePlay,
            accounts: data.accounts
        )
        guard !rows.isEmpty else { return .empty }
        let byStore = Dictionary(grouping: rows, by: \.provider)
        let byApp = Dictionary(grouping: rows) { "\($0.provider.rawValue).\($0.accountId).\($0.appId)" }
        let apps = byApp.compactMap { key, items -> RatingAppRow? in
            guard let first = items.first else { return nil }
            return RatingAppRow(
                id: key,
                provider: first.provider,
                appName: first.appName,
                iconUrl: first.iconUrl,
                platform: first.platform,
                rating: RatingAggregate(items.map(\.review)),
                accountId: first.accountId,
                account: first.account,
                target: first.target
            )
        }
        .sorted {
            if $0.rating.unanswered != $1.rating.unanswered { return $0.rating.unanswered > $1.rating.unanswered }
            return $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
        }
        return RatingAllStoresSummary(
            overall: RatingAggregate(rows.map(\.review)),
            appStore: byStore[.apple].map { RatingAggregate($0.map(\.review)) },
            googlePlay: byStore[.googlePlay].map { RatingAggregate($0.map(\.review)) },
            apps: apps
        )
    }
}

// MARK: - Crashes by release

/// A store release marked on the Crashes by Release widget.
struct ProjectReleaseMarker: Identifiable, Hashable {
    let id: String
    let version: String
    let service: ProjectLinkService
    let platform: DashboardPlatform?
    let appName: String
    /// Phased release start, else the version's creation date (App Store);
    /// `nil` when unknown (Google Play lists no dates).
    let date: Date?

    /// The live releases of the stores, newest date first (undated last,
    /// then by version, newest first).
    static func build(_ data: ProjectStoreData, versionDates: [String: Date]) -> [ProjectReleaseMarker] {
        let rows = ProjectReleaseStatusBuilder.appStoreLiveRows(data.appStoreApps, accounts: data.accounts)
            + ProjectReleaseStatusBuilder.googlePlayProductionRows(data.googlePlay).filter(\.isLive)
        return rows.compactMap { row -> ProjectReleaseMarker? in
            guard let version = row.version else { return nil }
            return ProjectReleaseMarker(
                id: row.id,
                version: version,
                service: row.service,
                platform: row.platform,
                appName: row.appName,
                date: row.versionId.flatMap { versionDates[$0] }
            )
        }
        .sorted { lhs, rhs in
            switch (lhs.date, rhs.date) {
            case let (l?, r?) where l != r: return l > r
            case (_?, nil):                 return true
            case (nil, _?):                 return false
            default:                        return ProjectVersionString.isNewer(lhs.version, than: rhs.version)
            }
        }
    }
}

/// One Firebase project of the Crashes by Release widget.
struct CrashFreeProjectRow: Identifiable, Hashable {
    let target: HomeWidgetFirebaseTarget
    let name: String
    /// Crash-free users over the last 30 days, `0…1`; `nil` until fetched.
    let rate: Double?
    let updatedAt: Date?

    var id: String { target.id }

    static func build(targets: [HomeWidgetFirebaseTarget], snapshot: FirebaseAnalyticsWidgetSnapshot?) -> [CrashFreeProjectRow] {
        targets.map { target in
            let project = snapshot?.project(id: target.id)
            return CrashFreeProjectRow(
                target: target,
                name: project?.displayName ?? target.displayName,
                rate: project?.metrics?.crashFreeRate,
                updatedAt: project?.metrics?.updatedAt
            )
        }
    }
}
