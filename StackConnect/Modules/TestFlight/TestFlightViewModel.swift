import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol TestFlightViewModelProtocol: ObservableObject {
    var uiState: TestFlightUiState { get set }
    func load() async
    func refresh() async
    func createGroup(name: String, isInternal: Bool, hasAccessToAllBuilds: Bool) async
    func deleteGroup(_ group: BetaGroupModel) async
    func expireBuild(_ build: BuildModel) async
}

// MARK: - UiState

struct PlatformBuildGroup: Identifiable {
    let platform: String
    let builds: [BuildModel]

    var id: String { platform }
}

struct TestFlightUiState {
    var appId: String
    var account: AccountModel
    var groups: [BetaGroupModel] = []
    var builds: [BuildModel] = []
    var isLoading = false
    var error: String?
    var toastMessage: ToastMessage?
    var showCreateGroup = false
    var isCreatingGroup = false
    var confirmDelete: BetaGroupModel?
    var confirmExpireBuild: BuildModel?
    var isExpiringBuild = false
    var expireError: String?
    /// Narrows the groups (by name) and the builds (by version) on screen.
    var searchQuery = ""

    var isSearching: Bool { StackSearch.isActive(searchQuery) }

    /// No groups and no builds loaded.
    var isEmpty: Bool { groups.isEmpty && builds.isEmpty }

    /// The "All Builds" entry: whenever the account can read TestFlight.
    var showsAllBuilds: Bool { account.canView(.testFlight) }

    /// Whether the account's provider offers tester feedback (`betaFeedback`).
    var supportsFeedback = false

    /// The "Feedback" section (Crash / Screenshot Feedback): when the
    /// provider offers it and the account can read TestFlight.
    var showsFeedback: Bool { supportsFeedback && account.canView(.testFlight) }

    /// `groups` whose name matches `searchQuery`.
    var filteredGroups: [BetaGroupModel] {
        StackSearch.filter(groups, query: searchQuery) { [$0.name] }
    }

    var internalGroups: [BetaGroupModel] {
        filteredGroups.filter { $0.isInternalGroup }
            .sorted { $0.name < $1.name }
    }

    var externalGroups: [BetaGroupModel] {
        filteredGroups.filter { !$0.isInternalGroup }
            .sorted { $0.name < $1.name }
    }

    /// Builds matching `searchQuery` on their version ("3.0.0(1232)"), most recent first.
    var recentBuilds: [BuildModel] {
        StackSearch.filter(builds, query: searchQuery) { [$0.displayVersion] }
            .sorted { ($0.uploadedDate ?? .distantPast) > ($1.uploadedDate ?? .distantPast) }
    }

    /// Groups plus builds left by the search, for the analytics result count.
    var searchResultCount: Int {
        filteredGroups.count + recentBuilds.count
    }

    /// Builds grouped by platform (most recent first within each group), sorted in
    /// canonical platform order. Builds with an unknown platform are bucketed under "Other".
    var buildsByPlatform: [PlatformBuildGroup] {
        let dict = Dictionary(grouping: recentBuilds) { $0.platform ?? "" }
        return dict
            .map { PlatformBuildGroup(platform: $0.key, builds: $0.value) }
            .sorted { BuildPlatform.sortOrder($0.platform) < BuildPlatform.sortOrder($1.platform) }
    }
}

// MARK: - Implementation

@MainActor
final class TestFlightViewModel: TestFlightViewModelProtocol {

    @Published var uiState: TestFlightUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking

    init(
        appId: String,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        self.uiState = TestFlightUiState(appId: appId, account: account)
        self.keychain = keychain
        self.analytics = analytics
    }

    func load() async {
        _ = await performLoad()
    }

    /// Pull-to-refresh: same load, tracked as a `refresh` action with its outcome.
    func refresh() async {
        let succeeded = await performLoad()
        analytics.track(.action(.refresh, on: .testFlight, result: succeeded ? .success : .failure))
    }

    private func performLoad() async -> Bool {
        uiState.isLoading = true
        uiState.error = nil

        do {
            guard let connection = createConnection() else {
                uiState.isLoading = false
                return false
            }
            uiState.supportsFeedback = connection.supportsBetaFeedback()

            async let groupsResult = connection.fetchBetaGroups(appId: uiState.appId)
            async let buildsResult = connection.fetchBuilds(appId: uiState.appId, limit: 20)

            uiState.groups = try await groupsResult
            uiState.builds = try await buildsResult
            uiState.isLoading = false

            Log.print.info("[TestFlight] Loaded \(self.uiState.groups.count) groups, \(self.uiState.builds.count) builds")
            loadTesterCounts()
            return true
        } catch {
            uiState.error = error.userFacingMessage
            uiState.isLoading = false
            Log.print.error("[TestFlight] Load failed: \(error.localizedDescription)")
            return false
        }
    }

    private func loadTesterCounts() {
        guard let connection = createConnection() else { return }
        for group in uiState.groups {
            Task {
                do {
                    let count = try await connection.fetchTesterCount(groupId: group.id)
                    if let index = uiState.groups.firstIndex(where: { $0.id == group.id }) {
                        uiState.groups[index].testerCount = count
                    }
                } catch {
                    Log.print.error("[TestFlight] Tester count failed for \(group.id): \(error.localizedDescription)")
                }
            }
        }
    }

    func createGroup(name: String, isInternal: Bool, hasAccessToAllBuilds: Bool) async {
        analytics.track(.buttonTap(.create, on: .createBetaGroup))
        let parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.kind: .string(isInternal ? "internal" : "external"),
            AnalyticsParameterKey.enabled: .bool(hasAccessToAllBuilds)
        ]
        uiState.isCreatingGroup = true
        do {
            guard let connection = createConnection() else {
                uiState.isCreatingGroup = false
                analytics.track(.action(.createBetaGroup, on: .createBetaGroup, result: .failure, parameters: parameters))
                return
            }
            let group = try await connection.createBetaGroup(
                appId: uiState.appId,
                name: name,
                isInternal: isInternal,
                hasAccessToAllBuilds: hasAccessToAllBuilds
            )
            uiState.groups.append(group)
            uiState.showCreateGroup = false
            uiState.toastMessage = ToastMessage(String(localized: "Group created"), icon: "person.3.fill")
            analytics.track(.action(.createBetaGroup, on: .createBetaGroup, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.createBetaGroup, on: .createBetaGroup, result: .failure, parameters: parameters))
            uiState.toastMessage = ToastMessage(String(localized: "Failed to create group"), icon: "exclamationmark.triangle.fill")
            Log.print.error("[TestFlight] Create group failed: \(error.localizedDescription)")
        }
        uiState.isCreatingGroup = false
    }

    func deleteGroup(_ group: BetaGroupModel) async {
        analytics.track(.buttonTap(.confirmDelete, on: .testFlight))
        do {
            guard let connection = createConnection() else {
                analytics.track(.action(.deleteBetaGroup, on: .testFlight, result: .failure))
                return
            }
            try await connection.deleteBetaGroup(id: group.id)
            uiState.groups.removeAll { $0.id == group.id }
            uiState.toastMessage = ToastMessage(String(localized: "Group deleted"), icon: "trash")
            analytics.track(.action(.deleteBetaGroup, on: .testFlight, result: .success))
        } catch {
            analytics.track(.action(.deleteBetaGroup, on: .testFlight, result: .failure))
            uiState.toastMessage = ToastMessage(String(localized: "Failed to delete group"), icon: "exclamationmark.triangle.fill")
            Log.print.error("[TestFlight] Delete group failed: \(error.localizedDescription)")
        }
    }

    func expireBuild(_ build: BuildModel) async {
        analytics.track(.buttonTap(.confirmExpire, on: .testFlight))
        uiState.isExpiringBuild = true
        uiState.expireError = nil
        do {
            guard let connection = createConnection() else {
                uiState.isExpiringBuild = false
                analytics.track(.action(.expireBuild, on: .testFlight, result: .failure))
                return
            }
            try await connection.expireBuild(buildId: build.id)
            if let idx = uiState.builds.firstIndex(where: { $0.id == build.id }) {
                uiState.builds[idx].isExpired = true
            }
            uiState.toastMessage = ToastMessage(String(localized: "Build expired"), icon: "clock.badge.xmark")
            analytics.track(.action(.expireBuild, on: .testFlight, result: .success))
        } catch {
            analytics.track(.action(.expireBuild, on: .testFlight, result: .failure))
            uiState.expireError = error.userFacingMessage
            Log.print.error("[TestFlight] Expire build failed: \(error.localizedDescription)")
        }
        uiState.isExpiringBuild = false
    }

    private func createConnection() -> AppleAccountConnection? {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else { return nil }
        return AppleAccountConnection(credentials: credentials)
    }
}
