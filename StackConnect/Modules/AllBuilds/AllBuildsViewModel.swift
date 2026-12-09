import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol AllBuildsViewModelProtocol: ObservableObject {
    var uiState: AllBuildsUiState { get set }
    func load() async
    func refresh() async
    func loadMore() async
    func selectPlatform(_ platform: String?) async
    func expireBuild(_ build: BuildModel) async
}

// MARK: - UiState

/// The builds of one marketing version ("2.7.0"), newest upload first.
struct BuildVersionSection: Identifiable, Equatable {
    /// `nil`: builds without a marketing version.
    let version: String?
    let builds: [BuildModel]

    var id: String { version ?? "" }
}

struct AllBuildsUiState {
    var appId: String
    var account: AccountModel
    /// Every loaded page, newest upload first (the API's order).
    var builds: [BuildModel] = []
    /// `nil`: every platform. Otherwise the platform the pages are fetched for.
    var selectedPlatform: String?
    /// Platforms seen in any page loaded so far (any filter), for the filter strip.
    var knownPlatforms: Set<String> = []
    var isLoading = false
    var isLoadingMore = false
    var hasMorePages = false
    var error: String?
    var confirmExpireBuild: BuildModel?
    var isExpiringBuild = false
    var expireError: String?
    var toastMessage: ToastMessage?
    /// Narrows the loaded builds by version / build number; never loads more pages.
    var searchQuery = ""

    var isSearching: Bool { StackSearch.isActive(searchQuery) }

    /// `builds` matching `searchQuery` on their version ("3.0.0(1232)"),
    /// marketing version or build number.
    var filteredBuilds: [BuildModel] {
        StackSearch.filter(builds, query: searchQuery) { [$0.displayVersion, $0.marketingVersion, $0.version] }
    }

    /// `filteredBuilds` grouped by marketing version, highest version first
    /// (numeric order: 2.10.0 above 2.9.0); builds without one come last.
    var versionSections: [BuildVersionSection] {
        let grouped = Dictionary(grouping: filteredBuilds) { $0.marketingVersion }
        return grouped
            .map { version, builds in
                BuildVersionSection(
                    version: version,
                    builds: builds.sorted { ($0.uploadedDate ?? .distantPast) > ($1.uploadedDate ?? .distantPast) }
                )
            }
            .sorted { lhs, rhs in
                switch (lhs.version, rhs.version) {
                case let (left?, right?): return left.compare(right, options: .numeric) == .orderedDescending
                case (.some, nil):        return true
                case (nil, _):            return false
                }
            }
    }

    /// The platform filter options: `nil` (All) then each known platform in
    /// canonical order. Empty while only one platform is known and none is
    /// picked, so a single-platform app shows no strip.
    var platformFilters: [String?] {
        let platforms = knownPlatforms.union(selectedPlatform.map { [$0] } ?? [])
            .sorted { BuildPlatform.sortOrder($0) < BuildPlatform.sortOrder($1) }
        guard platforms.count > 1 || selectedPlatform != nil else { return [] }
        return [nil] + platforms
    }

    /// Whether the rows say which platform each build is for.
    var showsPlatformInRows: Bool { selectedPlatform == nil && knownPlatforms.count > 1 }
}

// MARK: - Implementation

@MainActor
final class AllBuildsViewModel: AllBuildsViewModelProtocol {

    typealias ConnectionFactory = (AppleCredentials) -> any AppleBuildsConnecting

    static let pageSize = 25

    @Published var uiState: AllBuildsUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let connectionFactory: ConnectionFactory
    private var lastPageResponse: Any?
    /// Bumped by every first-page load, so a page that lands after the filter
    /// changed (or a refresh started) is dropped instead of mixed in.
    private var loadGeneration = 0

    init(
        appId: String,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        connectionFactory: @escaping ConnectionFactory = { AppleAccountConnection(credentials: $0) }
    ) {
        self.uiState = AllBuildsUiState(appId: appId, account: account)
        self.keychain = keychain
        self.analytics = analytics
        self.connectionFactory = connectionFactory
    }

    func load() async {
        _ = await performLoad()
    }

    /// Pull-to-refresh: same load, tracked as a `refresh` action with its outcome.
    func refresh() async {
        let succeeded = await performLoad()
        analytics.track(.action(.refresh, on: .allBuilds, result: succeeded ? .success : .failure))
    }

    /// The platform filter: reloads the first page for `platform` (`nil`: all).
    func selectPlatform(_ platform: String?) async {
        guard platform != uiState.selectedPlatform else { return }
        analytics.track(.buttonTap(.filter, on: .allBuilds))
        uiState.selectedPlatform = platform
        _ = await performLoad()
    }

    private func performLoad() async -> Bool {
        loadGeneration += 1
        let generation = loadGeneration
        uiState.isLoading = true
        uiState.isLoadingMore = false
        uiState.error = nil
        uiState.builds = []
        uiState.hasMorePages = false
        lastPageResponse = nil

        guard let connection = createConnection() else {
            uiState.error = String(localized: "No credentials found for this account")
            uiState.isLoading = false
            return false
        }

        do {
            let page = try await connection.fetchBuildsPage(
                appId: uiState.appId,
                platform: uiState.selectedPlatform,
                processingStates: nil,
                limit: Self.pageSize,
                pageAfterResponse: nil
            )
            guard generation == loadGeneration else { return true }

            apply(page, appending: false)
            Log.print.info("[AllBuilds] Loaded \(page.builds.count) builds, hasMore: \(page.hasNextPage)")
            uiState.isLoading = false
            return true
        } catch {
            guard generation == loadGeneration else { return false }
            uiState.error = error.userFacingMessage
            uiState.isLoading = false
            Log.print.error("[AllBuilds] Load failed: \(error.localizedDescription)")
            return false
        }
    }

    func loadMore() async {
        guard uiState.hasMorePages, !uiState.isLoading, !uiState.isLoadingMore, lastPageResponse != nil,
              let connection = createConnection() else { return }
        let generation = loadGeneration
        uiState.isLoadingMore = true

        do {
            let page = try await connection.fetchBuildsPage(
                appId: uiState.appId,
                platform: uiState.selectedPlatform,
                processingStates: nil,
                limit: Self.pageSize,
                pageAfterResponse: lastPageResponse
            )
            guard generation == loadGeneration else { return }
            apply(page, appending: true)
            Log.print.info("[AllBuilds] Loaded \(page.builds.count) more, total \(self.uiState.builds.count)")
        } catch {
            guard generation == loadGeneration else { return }
            uiState.toastMessage = ToastMessage(String(localized: "Couldn't load more builds"), icon: "exclamationmark.triangle.fill")
            Log.print.error("[AllBuilds] Load more failed: \(error.localizedDescription)")
        }

        uiState.isLoadingMore = false
    }

    private func apply(_ page: AppleAccountConnection.BuildsPage, appending: Bool) {
        if appending {
            // A build uploaded between two page loads shifts the pages: skip repeats.
            let known = Set(uiState.builds.map(\.id))
            uiState.builds.append(contentsOf: page.builds.filter { !known.contains($0.id) })
        } else {
            uiState.builds = page.builds
        }
        uiState.hasMorePages = page.hasNextPage
        lastPageResponse = page.rawResponse
        uiState.knownPlatforms.formUnion(page.builds.compactMap(\.platform))
    }

    func expireBuild(_ build: BuildModel) async {
        analytics.track(.buttonTap(.confirmExpire, on: .allBuilds))
        uiState.isExpiringBuild = true
        uiState.expireError = nil
        guard let connection = createConnection() else {
            uiState.isExpiringBuild = false
            analytics.track(.action(.expireBuild, on: .allBuilds, result: .failure))
            return
        }
        do {
            try await connection.expireBuild(buildId: build.id)
            if let index = uiState.builds.firstIndex(where: { $0.id == build.id }) {
                uiState.builds[index].isExpired = true
            }
            uiState.toastMessage = ToastMessage(String(localized: "Build expired"), icon: "clock.badge.xmark")
            analytics.track(.action(.expireBuild, on: .allBuilds, result: .success))
        } catch {
            analytics.track(.action(.expireBuild, on: .allBuilds, result: .failure))
            uiState.expireError = error.userFacingMessage
            Log.print.error("[AllBuilds] Expire failed: \(error.localizedDescription)")
        }
        uiState.isExpiringBuild = false
    }

    private func createConnection() -> (any AppleBuildsConnecting)? {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else {
            return nil
        }
        return connectionFactory(credentials)
    }
}
