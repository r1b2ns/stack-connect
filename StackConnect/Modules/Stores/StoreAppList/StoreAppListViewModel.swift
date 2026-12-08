import Combine
import Foundation
import StackProtocols
import WidgetKit

// MARK: - Protocol

@MainActor
protocol StoreAppListViewModelProtocol: ObservableObject {
    var uiState: StoreAppListUiState { get set }
    /// Cached apps first, then a refresh of the account's apps.
    func load() async
    /// Pull to refresh: same refresh, tracked with its outcome.
    func refresh() async
    /// The reconnect wizard closed: re-reads the account and its status.
    func reconnectDidFinish() async
    func toggleFavorite(_ app: StoreApp) async
    func toggleArchive(_ app: StoreApp) async
    /// Google Play: adds an app by package name (manual add, as the Play list).
    func addApp(packageName: String) async
    /// Google Play: removes a manually added app.
    func removeApp(_ app: StoreApp) async
}

// MARK: - UiState

/// What an app row shows besides the record: the icon and its status lines,
/// as the per-store lists draw them (from the cached releases, else the
/// per-store list's last known status).
struct StoreAppSummary: Equatable {
    var iconURL: URL?
    /// The most urgent production status, `nil` when none is cached.
    var status: ReleaseStatus?
    var version: String?
    /// One line per platform (App Store Connect) or per track (Google Play);
    /// empty when no status is cached (the row shows the identifier then).
    var lines: [StoreAppRowLine] = []
}

/// One status line of an app row: `● {text} ({detail}) {platform glyph}`, or
/// the phased-release progress of an App Store version.
struct StoreAppRowLine: Equatable, Identifiable {
    /// Where the dot color comes from: the same mapping each state has
    /// everywhere else in the app.
    enum Tone: Equatable {
        case release(ReleaseStatus)
        case appStore(AppStoreStateColor)
        case googlePlay(GooglePlayReleaseLifecycleState)
        /// Phased release: green while it runs, orange while paused.
        case phased(isPaused: Bool)
    }

    let id: String
    let tone: Tone
    let text: String
    var detail: String?
    var platform: StorePlatform?
}

struct StoreAppListUiState {
    var account: AccountModel
    var apps: [StoreApp] = []
    /// The user's annotations, keyed by `StoreApp.id`.
    var annotations: [String: RecordAnnotation] = [:]
    /// Keyed by `StoreApp.id`.
    var summaries: [String: StoreAppSummary] = [:]
    /// Google Play apps added by package name (keyed by `StoreApp.id`): only
    /// these can be removed.
    var manuallyAddedIds: Set<String> = []
    var isLoading = false
    var showSyncToast = false
    var error: String?
    var searchQuery = ""
    var toastMessage: ToastMessage?
    var showsArchived = false
    var accountStatus: AccountStatus?
    var reconnectMethod: AccountWizardMethod?
    // Google Play manual add.
    var showAddApp = false
    var isAdding = false
    var addError: String?

    var provider: ProviderType { account.providerType }

    func isFavorite(_ app: StoreApp) -> Bool {
        annotations[app.id]?.isFavorite ?? false
    }

    func isArchived(_ app: StoreApp) -> Bool {
        annotations[app.id]?.isArchived ?? false
    }

    var archivedCount: Int {
        apps.filter(isArchived).count
    }

    /// Search applied, archived apps hidden unless `showsArchived`, by name.
    var visibleApps: [StoreApp] {
        let query = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        return apps
            .filter { showsArchived || !isArchived($0) }
            .filter { query.isEmpty || $0.name.lowercased().contains(query) || $0.identifier.lowercased().contains(query) }
    }

    var favoriteApps: [StoreApp] {
        visibleApps.filter(isFavorite)
    }

    var regularApps: [StoreApp] {
        visibleApps.filter { !isFavorite($0) }
    }

    var canAddApps: Bool {
        provider == .googlePlay && account.canAdd(.apps)
    }

    func canRemove(_ app: StoreApp) -> Bool {
        manuallyAddedIds.contains(app.id) && account.canDelete(.apps)
    }
}

// MARK: - Implementation

@MainActor
final class StoreAppListViewModel: StoreAppListViewModelProtocol {

    typealias AccessCheckerFactory = (GooglePlayCredentials) -> any GooglePlayAppAccessChecking

    @Published var uiState: StoreAppListUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let repository: StoresRepository
    private let legacy: StoresLegacyStore
    private let syncFactory: any StoresSyncMaking
    private let statusProvider: AccountStatusProviding
    private let accessCheckerFactory: AccessCheckerFactory
    private let reloadWidgets: () -> Void
    private var cancellables = Set<AnyCancellable>()

    init(
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        syncFactory: (any StoresSyncMaking)? = nil,
        statusProvider: AccountStatusProviding? = nil,
        accessCheckerFactory: AccessCheckerFactory? = nil,
        reloadWidgets: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() },
        notificationCenter: NotificationCenter = .default
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = StoreAppListUiState(account: account)
        self.storage = storage
        self.keychain = keychain
        self.analytics = analytics
        self.repository = StoresRepository(storage: storage)
        self.legacy = StoresLegacyStore(storage: storage)
        self.syncFactory = syncFactory ?? LiveStoresSyncFactory(keychain: keychain, storage: storage)
        self.statusProvider = statusProvider ?? AccountStatusService(keychain: keychain)
        self.accessCheckerFactory = accessCheckerFactory ?? { GooglePlayCoreAccessChecker(appDetails: GooglePlayAccountConnection(credentials: $0)) }
        self.reloadWidgets = reloadWidgets

        self.statusProvider.changes
            .sink { [weak self] in self?.reloadAccountStatus() }
            .store(in: &cancellables)
        notificationCenter.publisher(for: .accountsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reloadAccount() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Load

    func load() async {
        reloadAccountStatus()
        await loadCache()
        await sync()
        reloadAccountStatus()
    }

    func refresh() async {
        let succeeded = await sync()
        reloadAccountStatus()
        analytics.track(.action(.refresh, on: .storeAppList, result: succeeded ? .success : .failure))
    }

    func reconnectDidFinish() async {
        await reloadAccount()
        Log.print.info("[StoreAppList] Reconnect closed; account status: \(String(describing: self.uiState.accountStatus?.level))")
    }

    /// Reads the cached apps, seeds their annotations (once) and builds the
    /// row summaries.
    func loadCache() async {
        let account = uiState.account
        do {
            var apps = try await repository.apps(account: account)
            var manual: Set<String> = []
            // Google Play apps added by package name aren't in the store's
            // app list: shown from the per-store list, never stored.
            if account.providerType == .googlePlay {
                let known = Set(apps.map(\.origin.externalId))
                let scope = StoresScope(account: account)
                for item in await legacy.playItems(accountId: account.id) where item.isManuallyAdded && !known.contains(item.packageName) && scope.allows(identifier: item.packageName) {
                    let app = StoreApp.manuallyAdded(item, accountId: account.id)
                    apps.append(app)
                    manual.insert(app.id)
                }
                apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
            uiState.apps = apps
            uiState.manuallyAddedIds = manual
            uiState.annotations = try await repository.annotations(for: apps, accountId: account.id)
            uiState.summaries = await summaries(for: apps)
        } catch {
            Log.print.error("[StoreAppList] Cache read failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Refreshes the account's apps through the core, then re-reads the cache.
    @discardableResult
    private func sync() async -> Bool {
        uiState.error = nil
        uiState.isLoading = uiState.apps.isEmpty
        guard let stores = syncFactory.makeSync(for: uiState.account) else {
            Log.print.error("[StoreAppList] No credentials for \(self.uiState.account.id, privacy: .public)")
            uiState.error = String(localized: "No credentials found for this account.")
            uiState.isLoading = false
            return false
        }
        uiState.showSyncToast = !uiState.apps.isEmpty
        defer {
            uiState.showSyncToast = false
            uiState.isLoading = false
        }
        do {
            try await stores.syncApps()
            await loadCache()
            return true
        } catch {
            Log.print.error("[StoreAppList] Sync failed: \(error.localizedDescription, privacy: .public)")
            uiState.error = error.userFacingMessage
            return false
        }
    }

    // MARK: - Summaries

    private func summaries(for apps: [StoreApp]) async -> [String: StoreAppSummary] {
        let account = uiState.account
        let releases = (try? await NormalizedStore(storage: storage).fetchAll(StoreRelease.self, accountId: account.id)) ?? []
        let releasesByApp = Dictionary(grouping: releases, by: \.appExternalId)
        let playItems: [String: GooglePlayAppItem] = account.providerType == .googlePlay
            ? Dictionary(await legacy.playItems(accountId: account.id).map { ($0.packageName, $0) }, uniquingKeysWith: { first, _ in first })
            : [:]

        var result: [String: StoreAppSummary] = [:]
        for app in apps {
            let appReleases = releasesByApp[app.origin.externalId] ?? []
            var summary = StoreAppSummary()
            if let urgent = appReleases.filter(\.channel.isProduction).min(by: { $0.status.urgency < $1.status.urgency }) {
                summary.status = urgent.status
                summary.version = urgent.displayVersion
            }
            switch app.origin.provider {
            case .apple:
                let model = await legacy.appModel(of: app)
                summary.iconURL = model?.iconUrl.flatMap(URL.init(string:))
                if summary.status == nil, let state = model?.appStoreState {
                    summary.status = ReleaseStatus(appStoreState: state)
                    summary.version = model?.versionString
                }
                summary.lines = StoreAppRowLines.appStore(releases: appReleases)
                if summary.lines.isEmpty, let model {
                    summary.lines = await StoreAppRowLines.appStore(model: model, phased: phasedReleases(of: model))
                }
            case .googlePlay:
                summary.iconURL = playItems[app.origin.externalId]?.iconURL
                summary.lines = StoreAppRowLines.googlePlay(releases: appReleases)
                if summary.lines.isEmpty {
                    // The per-store list's cached release summaries (edit
                    // free); never a Play per-app read from here.
                    let cache = await GooglePlayAppCacheStore<GooglePlayReleaseSummariesCache>(
                        storage: storage, accountId: account.id, packageName: app.origin.externalId
                    ).load()
                    summary.lines = cache.map(StoreAppRowLines.googlePlay(cache:)) ?? []
                }
            case .firebase, .github, .gitlab, .azureDevOps:
                break
            }
            result[app.id] = summary
        }
        return result
    }

    /// The cached phased releases of `model`'s versions, keyed by version id
    /// (the app id for a single-platform app without version ids), as the
    /// App Store list reads them.
    private func phasedReleases(of model: AppModel) async -> [String: PhasedReleaseModel] {
        let ids = ((model.awaitingVersions ?? []) + (model.platformVersions ?? [])).compactMap(\.id)
        var map: [String: PhasedReleaseModel] = [:]
        for key in ids.isEmpty ? [model.id] : ids {
            if let phased = try? await storage.fetch(PhasedReleaseModel.self, id: "phased.\(key)") {
                map[key] = phased
            }
        }
        return map
    }

    // MARK: - Annotations

    func toggleFavorite(_ app: StoreApp) async {
        let value = !uiState.isFavorite(app)
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        do {
            uiState.annotations[app.id] = try await repository.setFavorite(value, app: app)
            uiState.toastMessage = ToastMessage(
                value ? String(localized: "Added to favorites") : String(localized: "Removed from favorites"),
                icon: value ? "star.fill" : "star"
            )
            analytics.track(.action(.toggleFavorite, on: .storeAppList, result: .success, parameters: parameters))
        } catch {
            Log.print.error("[StoreAppList] Favorite failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.toggleFavorite, on: .storeAppList, result: .failure, parameters: parameters))
        }
    }

    func toggleArchive(_ app: StoreApp) async {
        let value = !uiState.isArchived(app)
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        do {
            uiState.annotations[app.id] = try await repository.setArchived(value, app: app)
            // Archived apps leave the widgets, as on the per-store lists.
            reloadWidgets()
            uiState.toastMessage = ToastMessage(
                value ? String(localized: "App archived") : String(localized: "App unarchived"),
                icon: "archivebox.fill"
            )
            analytics.track(.action(.toggleArchive, on: .storeAppList, result: .success, parameters: parameters))
        } catch {
            Log.print.error("[StoreAppList] Archive failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.toggleArchive, on: .storeAppList, result: .failure, parameters: parameters))
        }
    }

    // MARK: - Google Play manual apps

    func addApp(packageName: String) async {
        let trimmed = packageName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        guard uiState.canAddApps else {
            uiState.addError = String(localized: "This account doesn't have permission to add apps.")
            return
        }
        guard uiState.account.allowsApp(bundleId: trimmed) else {
            uiState.addError = String(localized: "This app isn't included in the apps shared with this account.")
            return
        }
        guard !uiState.apps.contains(where: { $0.origin.externalId == trimmed }) else {
            uiState.addError = String(localized: "This app is already in the list.")
            return
        }
        guard let credentials: GooglePlayCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else {
            uiState.addError = String(localized: "No credentials found.")
            analytics.track(.action(.addGooglePlayApp, on: .storeAppList, result: .failure))
            return
        }

        uiState.isAdding = true
        uiState.addError = nil
        defer { uiState.isAdding = false }
        do {
            try await accessCheckerFactory(credentials).verifyAccess(packageName: trimmed)
            var items = await legacy.playItems(accountId: uiState.account.id)
            items.append(GooglePlayAppItem(id: trimmed, packageName: trimmed, title: nil, isManuallyAdded: true))
            try await storage.save(items, id: GooglePlayAppItem.cacheKey(accountId: uiState.account.id))
            uiState.showAddApp = false
            uiState.toastMessage = ToastMessage(String(localized: "App added"), icon: "checkmark.circle.fill")
            analytics.track(.action(.addGooglePlayApp, on: .storeAppList, result: .success))
            Log.print.info("[StoreAppList] Manually added: \(trimmed, privacy: .public)")
            await loadCache()
        } catch {
            uiState.addError = GooglePlayErrorTranslator.friendlyMessage(for: error, authMethod: uiState.account.authMethod, accountEmail: nil)
            analytics.track(.action(.addGooglePlayApp, on: .storeAppList, result: .failure))
            Log.print.error("[StoreAppList] Add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func removeApp(_ app: StoreApp) async {
        guard uiState.canRemove(app) else { return }
        do {
            var items = await legacy.playItems(accountId: uiState.account.id)
            items.removeAll { $0.packageName == app.origin.externalId }
            try await storage.save(items, id: GooglePlayAppItem.cacheKey(accountId: uiState.account.id))
            uiState.toastMessage = ToastMessage(String(localized: "App removed"), icon: "trash")
            analytics.track(.action(.removeGooglePlayApp, on: .storeAppList, result: .success))
            await loadCache()
        } catch {
            Log.print.error("[StoreAppList] Remove failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.removeGooglePlayApp, on: .storeAppList, result: .failure))
        }
    }

    // MARK: - Account status

    func reloadAccountStatus() {
        let status = statusProvider.statuses(for: [uiState.account])[uiState.account.id]
        uiState.accountStatus = status
        uiState.reconnectMethod = AccountReconnect.method(for: uiState.account, status: status, keychain: keychain)
    }

    private func reloadAccount() async {
        if var stored: AccountModel = try? await storage.fetch(AccountModel.self, id: uiState.account.id) {
            stored.fillMissingRules()
            uiState.account = stored
        }
        reloadAccountStatus()
    }
}

// MARK: - Helpers

extension StoreApp {
    /// A Google Play app added by package name, shown from the per-store list
    /// (the store's app list doesn't return it). Never stored.
    static func manuallyAdded(_ item: GooglePlayAppItem, accountId: String) -> StoreApp {
        StoreApp(
            id: "\(accountId).\(item.packageName)",
            origin: RecordOrigin(accountId: accountId, provider: .googlePlay, externalId: item.packageName),
            name: item.displayName,
            identifier: item.packageName,
            platforms: [.android],
            details: .googlePlay(StoreAppPlatformDetails(rawPlatform: "ANDROID"))
        )
    }
}

extension ReleaseStatus {
    /// The status of an App Store state the per-store list cached (the
    /// contract's mapping, without phased release information).
    init(appStoreState: AppStoreState) {
        switch appStoreState.rawValue {
        case "PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED": self = .draft
        case "READY_FOR_REVIEW", "WAITING_FOR_EXPORT_COMPLIANCE": self = .readyToSubmit
        case "WAITING_FOR_REVIEW", "IN_REVIEW", "PROCESSING_FOR_APP_STORE", "PROCESSING_FOR_DISTRIBUTION": self = .inReview
        case "REJECTED", "METADATA_REJECTED", "INVALID_BINARY": self = .rejected
        case "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE", "ACCEPTED", "PENDING_CONTRACT": self = .approvedNotLive
        case "READY_FOR_SALE", "PREORDER_READY_FOR_SALE", "READY_FOR_DISTRIBUTION": self = .live
        case "REPLACED_WITH_NEW_VERSION": self = .replaced
        case "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE": self = .removed
        default: self = .unknown
        }
    }
}

// MARK: - Row lines

/// Builds the status lines of a Stores app row, matching the per-store lists:
/// App Store Connect shows one line per platform (with the phased-release
/// progress while a version phases), Google Play one line per track.
enum StoreAppRowLines {

    // MARK: App Store Connect

    /// From the cached releases: the most urgent production release of each
    /// platform, in the App Store list's platform order.
    static func appStore(releases: [StoreRelease]) -> [StoreAppRowLine] {
        let production = releases.filter(\.channel.isProduction)
        let byPlatform = Dictionary(grouping: production) { $0.platform ?? .unknown }
        return byPlatform.keys.sorted { platformRank($0) < platformRank($1) }.compactMap { platform in
            guard let release = byPlatform[platform]?.min(by: { $0.status.urgency < $1.status.urgency }) else { return nil }
            let shownPlatform: StorePlatform? = platform == .unknown ? nil : platform
            if let day = release.rollout?.phase, release.status == .rollingOut || release.status == .halted {
                return StoreAppRowLine(
                    id: release.id,
                    tone: .phased(isPaused: release.rollout?.isPaused ?? (release.status == .halted)),
                    text: phasedText(day: day),
                    platform: shownPlatform
                )
            }
            return StoreAppRowLine(
                id: release.id,
                tone: .release(release.status),
                text: release.status.displayName,
                detail: release.displayVersion,
                platform: shownPlatform
            )
        }
    }

    /// From the App Store list's cached model: one line per platform version,
    /// else the app's single state.
    static func appStore(model: AppModel, phased: [String: PhasedReleaseModel]) -> [StoreAppRowLine] {
        if let versions = model.platformVersions, !versions.isEmpty {
            let sorted = versions.enumerated().sorted { lhs, rhs in
                let left = platformRank(StorePlatform(appStorePlatform: lhs.element.platform))
                let right = platformRank(StorePlatform(appStorePlatform: rhs.element.platform))
                return left != right ? left < right : lhs.offset < rhs.offset
            }.map(\.element)
            return sorted.compactMap { entry in
                let platform = StorePlatform(appStorePlatform: entry.platform)
                let id = "\(model.id).\(entry.platform)"
                if entry.appStoreState == .readyForSale, let versionId = entry.id,
                   let rollout = phased[versionId], let day = rollout.displayDayNumber {
                    return StoreAppRowLine(id: id, tone: .phased(isPaused: rollout.isPausedRollout), text: phasedText(day: day), platform: platform)
                }
                guard let state = entry.appStoreState else { return nil }
                return StoreAppRowLine(id: id, tone: .appStore(state.color), text: state.displayName, detail: entry.versionString, platform: platform)
            }
        }
        guard let state = model.appStoreState else { return [] }
        if state == .readyForSale, let rollout = phased[model.id], let day = rollout.displayDayNumber {
            return [StoreAppRowLine(id: model.id, tone: .phased(isPaused: rollout.isPausedRollout), text: phasedText(day: day))]
        }
        return [StoreAppRowLine(id: model.id, tone: .appStore(state.color), text: state.displayName, detail: model.versionString)]
    }

    /// "Phased release: 3 of 7 days", as the App Store list says it.
    static func phasedText(day: Int) -> String {
        String(localized: "Phased release: \(day) of 7 days")
    }

    private static func platformRank(_ platform: StorePlatform) -> Int {
        switch platform {
        case .ios: return 0
        case .tvOS: return 1
        case .macOS: return 2
        case .visionOS: return 3
        default: return Int.max
        }
    }

    // MARK: Google Play

    /// From the cached releases: the most urgent release of each track,
    /// production first ("Production · In Review (4.2.0)").
    static func googlePlay(releases: [StoreRelease]) -> [StoreAppRowLine] {
        let byChannel = Dictionary(grouping: releases, by: \.channel)
        let channels = StoreReleaseOrdering.grouped(releases).map(\.channel)
        return channels.compactMap { channel in
            guard let release = byChannel[channel]?.min(by: { $0.status.urgency < $1.status.urgency }) else { return nil }
            return StoreAppRowLine(
                id: release.id,
                tone: .release(release.status),
                text: trackText(channel: channel.displayName, status: release.status.displayName),
                detail: release.displayVersion,
                platform: .android
            )
        }
    }

    /// From the per-store list's cached release summaries.
    static func googlePlay(cache: GooglePlayReleaseSummariesCache) -> [StoreAppRowLine] {
        GooglePlayTrackStatusLine.lines(from: cache).map { line in
            StoreAppRowLine(id: line.track, tone: .googlePlay(line.lifecycleState), text: line.text, detail: line.versionName, platform: .android)
        }
    }

    /// "Production · In Review", as the Google Play list joins them.
    static func trackText(channel: String, status: String) -> String {
        String(localized: "\(channel) · \(status)",
               comment: "Google Play app list status line: track name, then the release lifecycle state.")
    }
}

extension StorePlatform {
    /// The platform of an App Store Connect platform raw value (`IOS`,
    /// `MAC_OS`, …).
    init(appStorePlatform raw: String) {
        switch raw.uppercased() {
        case "IOS": self = .ios
        case "MAC_OS", "MACOS": self = .macOS
        case "TV_OS", "TVOS": self = .tvOS
        case "VISION_OS", "XROS": self = .visionOS
        default: self = .unknown
        }
    }
}

extension StoreRelease {
    /// The version a status line shows: App Store Connect's version string;
    /// on Google Play the release name without the " (versionCode)" suffix
    /// Play Console adds ("1.9.0 (190)" → "1.9.0"), as the Play screens do.
    var displayVersion: String? {
        switch origin.provider {
        case .googlePlay:
            // No name: `nil`, as the Play list (the version codes show apart).
            guard let versionName else { return nil }
            return GooglePlayReleaseNaming.shortName(name: versionName, versionCodes: buildNumbers)
        case .apple, .firebase, .github, .gitlab, .azureDevOps:
            return versionName
        }
    }
}
