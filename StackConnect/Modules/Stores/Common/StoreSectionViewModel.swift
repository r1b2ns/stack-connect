import Foundation
import StackProtocols

// MARK: - Protocol

/// A Stores section screen (releases, builds, testers, listings, team):
/// cached records first, then a refresh through the Rust core.
@MainActor
protocol StoreSectionViewModelProtocol: ObservableObject {
    associatedtype Record: NormalizedRecord
    var uiState: StoreSectionUiState<Record> { get set }
    /// Reads once per screen: coming back from a pushed screen doesn't read
    /// again (a Google Play read opens a Play edit).
    func loadIfNeeded() async
    /// Pull to refresh, Retry: reads again (waits for one in flight).
    func refresh() async
    /// The existing per-store screen that opens `record` (where its actions
    /// live), `nil` when there is none.
    func route(for record: Record) async -> HomeRoute?
}

// MARK: - UiState

struct StoreSectionUiState<Record: NormalizedRecord> {
    var account: AccountModel
    var records: [Record] = []
    /// `records` in display sections. One untitled group unless the screen
    /// groups them (e.g. App Store listings per platform).
    var groups: [StoreRecordGroup<Record>] = []
    /// Nothing cached while the first refresh runs (full-screen spinner).
    var isLoading = false
    /// A refresh is in flight; no second one starts.
    var isSyncing = false
    /// Cached records are on screen while the refresh runs.
    var showSyncToast = false
    /// Last failure, user-facing. Full screen without records, inline above
    /// them otherwise.
    var error: String?
    /// Google Play team without the account's developer ID: nothing to read
    /// until it is set (in the store's own users screen).
    var needsDeveloperId = false
    var searchQuery = ""
}

/// A titled run of records of a Stores section screen.
struct StoreRecordGroup<Record: NormalizedRecord>: Identifiable {
    let id: String
    /// `nil`: the screen's default header.
    let title: String?
    var records: [Record]
}

/// A sync two screens share (see `StoresSyncCoalescer`): the screen's
/// automatic load skips it while it is fresh, and never runs it twice at once.
struct StoreSectionSharedSync {
    let key: String
    let coalescer: StoresSyncCoalescer
}

// MARK: - Implementation

/// The shared ViewModel of the Stores section screens. What differs per
/// screen comes in as closures: how to read the cache, which core sync to run
/// and how to present the records.
///
/// **Once per screen.** The screen's `.task` calls `loadIfNeeded()`; SwiftUI
/// restarts a `.task` when a pushed screen pops, and that must not refresh
/// again: a Google Play per-app refresh opens a Play edit, which cancels an
/// edit the same service account has open elsewhere. Only an explicit pull to
/// refresh or Retry reads again, never more than one at a time.
@MainActor
final class StoreSectionViewModel<Record: NormalizedRecord>: StoreSectionViewModelProtocol {

    typealias ReadCache = @Sendable () async throws -> [Record]
    typealias Sync = @Sendable (any StoresSyncing) async throws -> Void
    typealias RouteResolver = @MainActor (Record) async -> HomeRoute?
    typealias Group = @Sendable ([Record]) async -> [StoreRecordGroup<Record>]

    @Published var uiState: StoreSectionUiState<Record>

    private let screen: AnalyticsScreen
    private let logTag: String
    private let readCache: ReadCache
    /// `nil`: nothing to refresh (e.g. a Google Play team without a
    /// developer ID).
    private let sync: Sync?
    private let present: ([Record]) -> [Record]
    private let group: Group?
    private let resolveRoute: RouteResolver
    private let sharedSync: StoreSectionSharedSync?
    private let syncFactory: any StoresSyncMaking
    private let analytics: AnalyticsTracking

    private var hasLoaded = false
    private var inFlight: Task<Void, Never>?

    init(
        account: AccountModel,
        screen: AnalyticsScreen,
        logTag: String,
        readCache: @escaping ReadCache,
        sync: Sync?,
        present: @escaping ([Record]) -> [Record] = { $0 },
        group: Group? = nil,
        resolveRoute: @escaping RouteResolver = { _ in nil },
        sharedSync: StoreSectionSharedSync? = nil,
        syncFactory: (any StoresSyncMaking)? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        self.uiState = StoreSectionUiState(account: account)
        self.screen = screen
        self.logTag = logTag
        self.readCache = readCache
        self.sync = sync
        self.present = present
        self.group = group
        self.resolveRoute = resolveRoute
        self.sharedSync = sharedSync
        self.syncFactory = syncFactory ?? LiveStoresSyncFactory()
        self.analytics = analytics
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await load(action: .load)
    }

    func refresh() async {
        await load(action: .refresh)
    }

    func route(for record: Record) async -> HomeRoute? {
        await resolveRoute(record)
    }

    // MARK: - Private

    private func load(action: AnalyticsAction) async {
        if uiState.isSyncing {
            await inFlight?.value
            return
        }
        hasLoaded = true
        uiState.isSyncing = true
        // Unstructured, so leaving the screen (its `.task` cancelled) never
        // cuts a refresh half-way.
        let task = Task { [weak self] in
            guard let self else { return }
            let failure = await self.performLoad(action: action)
            self.uiState.isSyncing = false
            self.inFlight = nil
            self.track(action, failure: failure)
        }
        inFlight = task
        await task.value
    }

    /// One load; returns the failure's category, `nil` on success (or when
    /// there was nothing to refresh).
    private func performLoad(action: AnalyticsAction) async -> AnalyticsErrorCategory? {
        uiState.error = nil
        await readFromCache()
        uiState.isLoading = uiState.records.isEmpty

        guard let sync else {
            uiState.isLoading = false
            return nil
        }
        // The other screen of a shared sync just refreshed this cache: opening
        // the screen shows it as is (pull to refresh still reads again).
        if action == .load, let sharedSync, sharedSync.coalescer.isFresh(sharedSync.key) {
            Log.print.info("[\(self.logTag, privacy: .public)] Shared sync is fresh, showing the cache")
            uiState.isLoading = false
            return nil
        }
        guard let stores = syncFactory.makeSync(for: uiState.account) else {
            Log.print.error("[\(self.logTag, privacy: .public)] No credentials for \(self.uiState.account.id, privacy: .public)")
            uiState.error = String(localized: "No credentials found for this account.")
            uiState.isLoading = false
            return .invalidCredentials
        }

        uiState.showSyncToast = !uiState.records.isEmpty
        var failure: AnalyticsErrorCategory?
        do {
            if let sharedSync {
                try await sharedSync.coalescer.run(sharedSync.key) { try await sync(stores) }
            } else {
                try await sync(stores)
            }
            await readFromCache()
        } catch {
            Log.print.error("[\(self.logTag, privacy: .public)] Refresh failed: \(error.localizedDescription, privacy: .public)")
            uiState.error = error.userFacingMessage
            failure = AnalyticsErrorCategory(connectionError: error)
        }
        uiState.showSyncToast = false
        uiState.isLoading = false
        return failure
    }

    private func readFromCache() async {
        do {
            let records = present(try await readCache())
            let groups = await group?(records) ?? [StoreRecordGroup(id: "all", title: nil, records: records)]
            uiState.records = records
            uiState.groups = groups
        } catch {
            Log.print.error("[\(self.logTag, privacy: .public)] Cache read failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func track(_ action: AnalyticsAction, failure: AnalyticsErrorCategory?) {
        guard let failure else {
            analytics.track(.action(action, on: screen, result: .success))
            return
        }
        analytics.track(.action(action, on: screen, result: .failure, parameters: failure.parameters))
    }
}

// MARK: - Builders

/// The section ViewModels of the Stores screens. One place that says which
/// cache each screen reads and which core sync it runs.
@MainActor
enum StoreSectionViewModels {

    /// Releases and Testers refresh together (`syncReleasesAndTesterGroups`,
    /// one Play edit on Google Play), sharing `coalescer`.
    static func releases(app: StoreApp, account: AccountModel, storage: PersistentStorable? = nil, syncFactory: (any StoresSyncMaking)? = nil, coalescer: StoresSyncCoalescer = .shared, analytics: AnalyticsTracking = AnalyticsService.shared) -> StoreSectionViewModel<StoreRelease> {
        let repository = StoresRepository(storage: storage ?? SwiftDataStorable.shared)
        let appId = app.origin.externalId
        return StoreSectionViewModel(
            account: account,
            screen: .storeReleases,
            logTag: "StoreReleases",
            readCache: { try await repository.records(StoreRelease.self, of: app) },
            sync: { try await $0.syncReleasesAndTesterGroups(appExternalIds: [appId]) },
            present: StoreReleaseOrdering.sorted,
            sharedSync: .releasesAndTesterGroups(app: app, account: account, coalescer: coalescer),
            syncFactory: syncFactory,
            analytics: analytics
        )
    }

    static func builds(app: StoreApp, account: AccountModel, storage: PersistentStorable? = nil, syncFactory: (any StoresSyncMaking)? = nil, analytics: AnalyticsTracking = AnalyticsService.shared) -> StoreSectionViewModel<StoreBuild> {
        let repository = StoresRepository(storage: storage ?? SwiftDataStorable.shared)
        let appId = app.origin.externalId
        return StoreSectionViewModel(
            account: account,
            screen: .storeBuilds,
            logTag: "StoreBuilds",
            readCache: { try await repository.records(StoreBuild.self, of: app) },
            sync: { try await $0.syncBuilds(appExternalIds: [appId]) },
            present: { builds in
                builds.sorted { lhs, rhs in
                    switch (lhs.uploadedDate, rhs.uploadedDate) {
                    case let (left?, right?): return left > right
                    case (_?, nil): return true
                    case (nil, _?): return false
                    case (nil, nil): return (Int(lhs.buildNumber) ?? 0) > (Int(rhs.buildNumber) ?? 0)
                    }
                }
            },
            resolveRoute: { build in
                guard build.origin.provider == .apple else { return nil }
                return .buildDetail(build: BuildModel(store: build), appId: appId, account: account)
            },
            syncFactory: syncFactory,
            analytics: analytics
        )
    }

    static func testerGroups(app: StoreApp, account: AccountModel, storage: PersistentStorable? = nil, syncFactory: (any StoresSyncMaking)? = nil, coalescer: StoresSyncCoalescer = .shared, analytics: AnalyticsTracking = AnalyticsService.shared) -> StoreSectionViewModel<TesterGroup> {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        let repository = StoresRepository(storage: storage)
        let legacy = StoresLegacyStore(storage: storage)
        let appId = app.origin.externalId
        return StoreSectionViewModel(
            account: account,
            screen: .storeTesterGroups,
            logTag: "StoreTesterGroups",
            readCache: { try await repository.records(TesterGroup.self, of: app) },
            sync: { try await $0.syncReleasesAndTesterGroups(appExternalIds: [appId]) },
            present: { groups in
                groups.sorted { ($0.level.sortRank, $0.name.lowercased()) < ($1.level.sortRank, $1.name.lowercased()) }
            },
            resolveRoute: { group in
                switch group.origin.provider {
                case .apple:
                    return .betaGroupDetail(group: BetaGroupModel(store: group), appId: appId, account: account)
                case .googlePlay:
                    return .googlePlayTracks(app: await legacy.playItemForLinks(of: app), account: account)
                case .firebase, .github, .gitlab, .azureDevOps:
                    return nil
                }
            },
            sharedSync: .releasesAndTesterGroups(app: app, account: account, coalescer: coalescer),
            syncFactory: syncFactory,
            analytics: analytics
        )
    }

    static func listings(app: StoreApp, account: AccountModel, storage: PersistentStorable? = nil, syncFactory: (any StoresSyncMaking)? = nil, analytics: AnalyticsTracking = AnalyticsService.shared) -> StoreSectionViewModel<StoreListing> {
        let repository = StoresRepository(storage: storage ?? SwiftDataStorable.shared)
        let appId = app.origin.externalId
        return StoreSectionViewModel(
            account: account,
            screen: .storeListings,
            logTag: "StoreListings",
            readCache: { try await repository.records(StoreListing.self, of: app) },
            sync: { try await $0.syncListings(appExternalIds: [appId]) },
            present: { listings in
                listings.sorted { StoreLocale.displayName($0.locale).localizedCaseInsensitiveCompare(StoreLocale.displayName($1.locale)) == .orderedAscending }
            },
            group: { listings in
                // App Store Connect writes one listing set per platform: label
                // each with its version's platform (from the cached releases).
                let releases = (try? await repository.records(StoreRelease.self, of: app)) ?? []
                return StoreListingGrouping.groups(listings, releases: releases)
            },
            resolveRoute: { listing in .storeListingDetail(listing: listing, app: app, account: account) },
            syncFactory: syncFactory,
            analytics: analytics
        )
    }

    /// The account's team; with `app`, only the members who reach it. A
    /// Google Play account without a developer ID reads nothing
    /// (`needsDeveloperId`): Google needs it to list users.
    static func team(account: AccountModel, app: StoreApp?, storage: PersistentStorable? = nil, syncFactory: (any StoresSyncMaking)? = nil, analytics: AnalyticsTracking = AnalyticsService.shared) -> StoreSectionViewModel<TeamMember> {
        let repository = StoresRepository(storage: storage ?? SwiftDataStorable.shared)
        let developerId = account.googlePlayDeveloperId?.trimmingCharacters(in: .whitespaces)
        let needsDeveloperId = account.providerType == .googlePlay && (developerId ?? "").isEmpty
        let accountId = account.id
        var sync: StoreSectionViewModel<TeamMember>.Sync?
        if !needsDeveloperId {
            sync = { stores in try await stores.syncTeam(developerId: developerId) }
        }
        let viewModel = StoreSectionViewModel<TeamMember>(
            account: account,
            screen: .teamMembers,
            logTag: "TeamMembers",
            readCache: {
                let members = try await repository.team(accountId: accountId)
                guard let app else { return members }
                return members.filter { $0.appAccess.includes(appExternalId: app.origin.externalId) }
            },
            sync: sync,
            present: { members in
                members.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            },
            resolveRoute: { member in .teamMemberDetail(member: member, account: account) },
            syncFactory: syncFactory,
            analytics: analytics
        )
        viewModel.uiState.needsDeveloperId = needsDeveloperId
        return viewModel
    }
}

extension StoreSectionSharedSync {
    static func releasesAndTesterGroups(app: StoreApp, account: AccountModel, coalescer: StoresSyncCoalescer) -> StoreSectionSharedSync {
        StoreSectionSharedSync(
            key: StoresSyncCoalescer.releasesAndTesterGroupsKey(accountId: account.id, appExternalId: app.origin.externalId),
            coalescer: coalescer
        )
    }
}

// MARK: - Ordering

enum StoreReleaseOrdering {
    /// Production first, then the testing channels by name; inside a
    /// channel, the newest first (creation date, else version name).
    static func sorted(_ releases: [StoreRelease]) -> [StoreRelease] {
        releases.sorted { lhs, rhs in
            let left = channelRank(lhs.channel), right = channelRank(rhs.channel)
            if left != right { return left < right }
            if lhs.channel.displayName != rhs.channel.displayName {
                return lhs.channel.displayName < rhs.channel.displayName
            }
            switch (lhs.createdDate, rhs.createdDate) {
            case let (l?, r?) where l != r: return l > r
            default:
                return (lhs.versionName ?? "").compare(rhs.versionName ?? "", options: .numeric) == .orderedDescending
            }
        }
    }

    private static func channelRank(_ channel: ReleaseChannel) -> Int {
        switch channel {
        case .production: return 0
        case .testing(let level, _):
            switch level {
            case .open: return 1
            case .closed: return 2
            case .internal: return 3
            case .unknown: return 4
            }
        }
    }

    /// The channels of `releases` in display order, each with its releases.
    static func grouped(_ releases: [StoreRelease]) -> [StoreReleaseGroup] {
        var groups: [StoreReleaseGroup] = []
        for release in sorted(releases) {
            if let index = groups.firstIndex(where: { $0.channel == release.channel }) {
                groups[index].releases.append(release)
            } else {
                groups.append(StoreReleaseGroup(channel: release.channel, releases: [release]))
            }
        }
        return groups
    }
}

/// The releases of one channel.
struct StoreReleaseGroup: Identifiable, Equatable {
    let channel: ReleaseChannel
    var releases: [StoreRelease]

    var id: ReleaseChannel { channel }
}

extension TestingLevel {
    var sortRank: Int {
        switch self {
        case .internal: return 0
        case .closed: return 1
        case .open: return 2
        case .unknown: return 3
        }
    }
}

/// The listing sets of an app. App Store Connect writes one set per platform
/// (one version each, `releaseExternalId`); Google Play one set.
enum StoreListingGrouping {

    /// One untitled group for a single set; otherwise one group per version,
    /// titled with its platform (and version name) and ordered by platform.
    /// `listings` keep their order inside a group.
    static func groups(_ listings: [StoreListing], releases: [StoreRelease]) -> [StoreRecordGroup<StoreListing>] {
        var order: [String] = []
        var byVersion: [String: [StoreListing]] = [:]
        for listing in listings {
            let key = listing.releaseExternalId ?? "-"
            if byVersion[key] == nil { order.append(key) }
            byVersion[key, default: []].append(listing)
        }
        guard order.count > 1 else {
            return [StoreRecordGroup(id: order.first ?? "all", title: nil, records: listings)]
        }
        let releaseById = Dictionary(releases.map { ($0.origin.externalId, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = order.map { key -> (rank: Int, group: StoreRecordGroup<StoreListing>) in
            let release = releaseById[key]
            return (platformRank(release?.platform), StoreRecordGroup(id: key, title: title(of: release), records: byVersion[key] ?? []))
        }
        return groups.enumerated()
            .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map(\.element.group)
    }

    /// "iOS 2.3.0"; "Other Version" when the version isn't cached (the
    /// Releases screen hasn't been read) or has no known platform.
    static func title(of release: StoreRelease?) -> String {
        guard let release, let platform = release.platform, platform != .unknown else {
            return String(localized: "Other Version", comment: "Stores listings screen: header of a listing set whose platform isn't known.")
        }
        guard let version = release.versionName, !version.isEmpty else { return platform.displayName }
        return "\(platform.displayName) \(version)"
    }

    private static func platformRank(_ platform: StorePlatform?) -> Int {
        switch platform {
        case .ios: return 0
        case .macOS: return 1
        case .tvOS: return 2
        case .visionOS: return 3
        case .android: return 4
        case .wearOS: return 5
        case .androidTv: return 6
        case .unknown, nil: return 7
        }
    }
}

/// Locale names of the store listings.
enum StoreLocale {
    static func displayName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code.replacingOccurrences(of: "-", with: "_")) ?? code
    }
}
