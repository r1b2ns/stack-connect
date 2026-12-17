import Foundation

/// Release radar's rows (plan `now-tab.md` §6.2, D1), from stored data only:
///
/// | Rows | Data |
/// |---|---|
/// | App Store versions waiting for review, in review, rejected, awaiting release | synced apps (`AppModel` states), the Home's In Review / Awaiting Release rows (`DashboardEntryBuilder`) |
/// | Google Play releases in review, not approved, approved, rolling out | the release caches (`googleplay-releases.*`, `googleplay-tracks.*`), same rows |
/// | Google Play versions live on each track | the release summaries (`published`), one per track |
///
/// Each row opens its version (§4.2): the App Store version detail, the
/// app's submissions for a rejected version (no review submission is
/// stored), the Google Play release detail (or the app's tracks when the
/// tracks cache doesn't hold the release).
struct NowReleaseRadarReader {

    let storage: PersistentStorable

    /// Stored versions read at once.
    static let versionFetchConcurrency = 8

    func rows(context: TodayContext) async -> [NowWidgetRow] {
        await rows(context: context, allApps: nil)
    }

    /// - Parameter allApps: every stored `AppModel` when the caller already
    ///   read them (shared by several readers); `nil` reads them here.
    func rows(context: TodayContext, allApps: [AppModel]?) async -> [NowWidgetRow] {
        let accounts = context.accounts
        var apps: [AppModel] = []
        var phased: [String: PhasedReleaseModel] = [:]
        var storedVersions: [String: AppStoreVersionModel] = [:]
        if accounts.values.contains(where: { $0.providerType == .apple }) {
            let all: [AppModel]
            if let allApps { all = allApps } else { all = (try? await storage.fetchAll(AppModel.self)) ?? [] }
            apps = HomeWidgetDataLoader.filterKnownAccounts(all.filter { !$0.isArchived }, accountsMap: accounts)
                .filter { accounts[$0.accountId]?.providerType == .apple }
            phased = await HomeWidgetDataLoader.loadPhasedReleases(for: apps, storage: storage)
            storedVersions = await Self.versions(ids: Set(apps.flatMap(Self.versionIds)), storage: storage)
        }
        var sources: [GooglePlayDashboardSource] = []
        if accounts.values.contains(where: { $0.providerType == .googlePlay }) {
            sources = await HomeWidgetDataLoader.loadGooglePlaySources(
                storage: storage, accounts: accounts, requiring: .version, includesReleaseCaches: true
            )
        }
        return Self.rows(apps: apps, phased: phased, storedVersions: storedVersions, accounts: accounts, googlePlay: sources)
    }

    /// The stored versions of `ids`, read concurrently (a few at a time)
    /// instead of one after the other.
    static func versions(ids: Set<String>, storage: PersistentStorable) async -> [String: AppStoreVersionModel] {
        await withTaskGroup(of: (String, AppStoreVersionModel?).self) { group in
            var pending = Array(ids)[...]
            var versions: [String: AppStoreVersionModel] = [:]
            for _ in 0..<versionFetchConcurrency {
                guard let id = pending.popFirst() else { break }
                group.addTask { (id, try? await storage.fetch(AppStoreVersionModel.self, id: "version.\(id)")) }
            }
            while let (id, version) = await group.next() {
                if let version { versions[id] = version }
                if let next = pending.popFirst() {
                    group.addTask { (next, try? await storage.fetch(AppStoreVersionModel.self, id: "version.\(next)")) }
                }
            }
            return versions
        }
    }

    // MARK: - Building (pure, internal for tests)

    static func rows(
        apps: [AppModel],
        phased: [String: PhasedReleaseModel],
        storedVersions: [String: AppStoreVersionModel],
        accounts: [String: AccountModel],
        googlePlay sources: [GooglePlayDashboardSource]
    ) -> [NowWidgetRow] {
        var rows: [NowWidgetRow] = []
        for entry in DashboardEntryBuilder.appStoreInReview(apps, accounts: accounts) {
            rows.append(appStoreRow(entry, stage: appStoreStage(entry), storedVersions: storedVersions))
        }
        for entry in DashboardEntryBuilder.appStoreAwaitingRelease(apps, phasedByVersionId: phased, accounts: accounts) {
            rows.append(appStoreRow(entry, stage: .awaitingRelease, storedVersions: storedVersions))
        }
        for source in sources {
            rows += googlePlayRows(source)
        }
        return sorted(rows)
    }

    /// Rejected first, then what the store reviews, then what waits to go
    /// out, then what is out; newest first inside a stage (Google Play rows
    /// have no date: they keep their track order, after the dated ones).
    static func sorted(_ rows: [NowWidgetRow]) -> [NowWidgetRow] {
        rows.enumerated().sorted { lhs, rhs in
            let left = rank(lhs.element), right = rank(rhs.element)
            if left != right { return left < right }
            switch (lhs.element.date, rhs.element.date) {
            case let (l?, r?) where l != r: return l > r
            case (_?, nil):                 return true
            case (nil, _?):                 return false
            default:                        return lhs.offset < rhs.offset
            }
        }
        .map(\.element)
    }

    private static func rank(_ row: NowWidgetRow) -> Int {
        guard case .release(let item) = row.content else { return 99 }
        switch item.stage {
        case .rejected:         return 0
        case .inReview:         return 1
        case .waitingForReview: return 2
        case .awaitingRelease:  return 3
        case .rollout:          return 4
        case .published:        return 5
        }
    }

    // MARK: App Store

    private static func appStoreStage(_ entry: DashboardEntry) -> NowReleaseRadarItem.Stage {
        guard case .appStore(let app) = entry.target else { return .waitingForReview }
        switch app.appStoreState {
        case .inReview:                                              return .inReview
        case .rejected, .metadataRejected, .invalidBinary, .developerRejected: return .rejected
        case .pendingAppleRelease, .pendingDeveloperRelease, .accepted:      return .awaitingRelease
        default:                                                     return .waitingForReview
        }
    }

    private static func appStoreRow(
        _ entry: DashboardEntry,
        stage: NowReleaseRadarItem.Stage,
        storedVersions: [String: AppStoreVersionModel]
    ) -> NowWidgetRow {
        NowWidgetRow(
            id: "release.\(entry.id).\(stage)",
            date: entry.recency,
            accountId: entry.accountId,
            content: .release(NowReleaseRadarItem(entry: entry, stage: stage)),
            destination: appStoreDestination(entry, stage: stage, storedVersions: storedVersions)
        )
    }

    /// A rejected version opens the app's submissions (its review submission
    /// isn't stored); the others their version detail. Without a version id
    /// (data synced before ids were stored), the app's detail.
    static func appStoreDestination(
        _ entry: DashboardEntry,
        stage: NowReleaseRadarItem.Stage,
        storedVersions: [String: AppStoreVersionModel]
    ) -> TodayDestination {
        guard case .appStore(let app) = entry.target else {
            return .app(entry.target, accountId: entry.accountId, account: entry.account)
        }
        if stage == .rejected {
            return .submissions(appId: app.id, appName: app.name, accountId: entry.accountId)
        }
        guard let versionId = versionId(of: app) else {
            return .app(entry.target, accountId: entry.accountId, account: entry.account)
        }
        let version = storedVersions[versionId] ?? AppStoreVersionModel(
            id: versionId,
            platform: app.platform.flatMap(AppPlatform.from),
            appStoreState: app.appStoreState,
            versionString: app.versionString,
            appId: app.id
        )
        return .appStoreVersion(version, accountId: entry.accountId)
    }

    /// The version id of an expanded status entry (one platform and
    /// version of the app).
    static func versionId(of entry: AppModel) -> String? {
        let versions = (entry.awaitingVersions ?? []) + (entry.platformVersions ?? [])
        return versions.first { version in
            version.id != nil
                && DashboardPlatform(raw: version.platform) == DashboardPlatform(raw: entry.platform)
                && version.versionString == entry.versionString
        }?.id
    }

    private static func versionIds(_ app: AppModel) -> [String] {
        ((app.awaitingVersions ?? []) + (app.platformVersions ?? [])).compactMap(\.id)
    }

    // MARK: Google Play

    /// One source's rows: in review, not approved, approved, rolling out (the
    /// Home's rows), then the newest version live on each track that isn't
    /// already a rollout row.
    static func googlePlayRows(_ source: GooglePlayDashboardSource) -> [NowWidgetRow] {
        let account = source.account.id
        let package = source.app.packageName
        let summaries = source.summaries?.summaries ?? []
        // The Home rows' ids, to find each row's release.
        var keysById: [String: GooglePlayReleaseKey] = [:]
        for summary in summaries {
            keysById["play.\(account).\(package).\(summary.track).\(summary.releaseKey.versionCodes.joined(separator: "-"))"] = summary.releaseKey
        }
        for track in source.tracks?.tracks ?? [] {
            for release in track.releases {
                let key = release.releaseKey(track: track.track)
                keysById["play.\(account).\(package).\(track.track).\(key.versionCodes.joined(separator: "-")).rollout"] = key
            }
        }

        var rows: [NowWidgetRow] = []
        var shownKeys = Set<GooglePlayReleaseKey>()
        for entry in DashboardEntryBuilder.googlePlayInReview([source]) {
            let key = keysById[entry.id]
            let lifecycle = key.flatMap { key in summaries.first { $0.releaseKey == key }?.lifecycleState }
            let stage: NowReleaseRadarItem.Stage
            switch lifecycle {
            case .notApproved?:      stage = .rejected
            case .notSentForReview?: stage = .waitingForReview
            default:                 stage = .inReview
            }
            rows.append(googlePlayRow(entry, stage: stage, key: key, source: source))
            if let key { shownKeys.insert(key) }
        }
        for entry in DashboardEntryBuilder.googlePlayAwaitingRelease([source]) {
            let key = keysById[entry.id]
            let stage: NowReleaseRadarItem.Stage
            if case .rollout? = entry.progress { stage = .rollout } else { stage = .awaitingRelease }
            rows.append(googlePlayRow(entry, stage: stage, key: key, source: source))
            if let key { shownKeys.insert(key) }
        }
        for (track, releases) in source.summaries?.tracks ?? [] {
            guard let live = releases.first(where: { $0.lifecycleState == .published }),
                  !shownKeys.contains(live.releaseKey) else { continue }
            let line = GooglePlayTrackStatusLine(track: track, lifecycleState: live.lifecycleState,
                                                 versionName: live.name == nil ? nil : live.shortName)
            let entry = DashboardEntry(
                id: "play.\(account).\(package).\(track).\(live.releaseKey.versionCodes.joined(separator: "-")).published",
                provider: .googlePlay,
                accountId: account,
                appId: package,
                name: source.app.displayName,
                iconUrl: source.app.iconUrl,
                platform: .android,
                statusText: line.text,
                statusColor: .green,
                versionText: line.versionName ?? live.shortName,
                progress: nil,
                recency: nil,
                target: .googlePlay(source.app),
                account: source.account
            )
            rows.append(googlePlayRow(entry, stage: .published, key: live.releaseKey, source: source))
        }
        return rows
    }

    private static func googlePlayRow(
        _ entry: DashboardEntry,
        stage: NowReleaseRadarItem.Stage,
        key: GooglePlayReleaseKey?,
        source: GooglePlayDashboardSource
    ) -> NowWidgetRow {
        NowWidgetRow(
            id: "release.\(entry.id).\(stage)",
            date: entry.recency,
            accountId: entry.accountId,
            content: .release(NowReleaseRadarItem(entry: entry, stage: stage)),
            destination: googlePlayDestination(key: key, source: source)
        )
    }

    /// The release's detail when the tracks cache holds it, else the app's
    /// tracks (the release detail needs the track's release model).
    static func googlePlayDestination(key: GooglePlayReleaseKey?, source: GooglePlayDashboardSource) -> TodayDestination {
        if let key,
           let track = source.tracks?.tracks.first(where: { $0.track == key.track }),
           let release = track.releases.first(where: { $0.releaseKey(track: track.track) == key }) {
            return .googlePlayRelease(app: source.app, track: track.track, release: release, accountId: source.account.id)
        }
        return .googlePlayTracks(app: source.app, accountId: source.account.id)
    }
}
