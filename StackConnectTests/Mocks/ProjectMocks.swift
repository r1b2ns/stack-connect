import Foundation
@testable import StackConnect

/// In-memory `ProjectStoring` with call recording and failure injection.
/// Behaves like `ProjectStore` (dedupe, ordering, errors) so ViewModels see
/// the same contract.
actor MockProjectStore: ProjectStoring {

    struct InjectedFailure: Error {}

    private(set) var stored: [UUID: ProjectModel] = [:]
    private(set) var reorderCalls: [[UUID]] = []
    private(set) var renameCalls: [(UUID, String)] = []
    private(set) var dashboardCalls: [(UUID, [HomeWidgetConfiguration])] = []
    private var failsWrites = false
    private var failsReads = false

    init(projects: [ProjectModel] = []) {
        for project in projects { stored[project.id] = project }
    }

    func failWrites() { failsWrites = true }
    func failReads() { failsReads = true }
    func seed(_ project: ProjectModel) { stored[project.id] = project }

    func projects() async throws -> [ProjectModel] {
        if failsReads { throw InjectedFailure() }
        return stored.values.sorted {
            $0.sortIndex != $1.sortIndex ? $0.sortIndex < $1.sortIndex : $0.createdAt < $1.createdAt
        }
    }

    func project(id: UUID) async throws -> ProjectModel? {
        if failsReads { throw InjectedFailure() }
        return stored[id]
    }

    @discardableResult
    func create(name: String, color: ProjectColor, items: [LinkedItemRef], dashboard: [HomeWidgetConfiguration]) async throws -> ProjectModel {
        if failsWrites { throw InjectedFailure() }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProjectStoreError.emptyName }
        let project = ProjectModel(
            name: trimmed,
            colorKey: color,
            links: ProjectStore.deduped(items).map { ProjectLink(item: $0) },
            dashboard: dashboard,
            sortIndex: (stored.values.map(\.sortIndex).max() ?? -1) + 1
        )
        stored[project.id] = project
        return project
    }

    func rename(id: UUID, to name: String) async throws {
        if failsWrites { throw InjectedFailure() }
        guard stored[id] != nil else { throw ProjectStoreError.notFound }
        renameCalls.append((id, name))
        stored[id]?.name = name
    }

    func setColor(id: UUID, to color: ProjectColor) async throws {
        if failsWrites { throw InjectedFailure() }
        guard stored[id] != nil else { throw ProjectStoreError.notFound }
        stored[id]?.colorKey = color
    }

    func delete(id: UUID) async throws {
        if failsWrites { throw InjectedFailure() }
        stored[id] = nil
    }

    func reorder(ids: [UUID]) async throws {
        if failsWrites { throw InjectedFailure() }
        reorderCalls.append(ids)
        for (index, id) in ids.enumerated() { stored[id]?.sortIndex = index }
    }

    @discardableResult
    func addLinks(_ items: [LinkedItemRef], to projectId: UUID) async throws -> [ProjectLink] {
        if failsWrites { throw InjectedFailure() }
        guard var project = stored[projectId] else { throw ProjectStoreError.notFound }
        let added = ProjectStore.deduped(items).filter { !project.contains($0) }.map { ProjectLink(item: $0) }
        project.links += added
        stored[projectId] = project
        return added
    }

    func removeLink(id linkId: UUID, from projectId: UUID) async throws {
        if failsWrites { throw InjectedFailure() }
        guard stored[projectId] != nil else { throw ProjectStoreError.notFound }
        stored[projectId]?.links.removeAll { $0.id == linkId }
    }

    func setDashboard(_ dashboard: [HomeWidgetConfiguration], for projectId: UUID) async throws {
        if failsWrites { throw InjectedFailure() }
        guard stored[projectId] != nil else { throw ProjectStoreError.notFound }
        dashboardCalls.append((projectId, dashboard))
        stored[projectId]?.dashboard = dashboard
    }

    @discardableResult
    func removeLinks(ofAccount accountId: String) async throws -> Int {
        if failsWrites { throw InjectedFailure() }
        var removed = 0
        for (id, project) in stored {
            let kept = project.links.filter { $0.item.accountId != accountId }
            removed += project.links.count - kept.count
            stored[id]?.links = kept
        }
        return removed
    }

    @discardableResult
    func importProjects(_ projects: [ProjectModel]) async throws -> ProjectImportResult {
        if failsWrites { throw InjectedFailure() }
        var result = ProjectImportResult()
        for project in projects {
            if var existing = stored[project.id] {
                let added = project.links.filter { link in !existing.contains(link.item) }
                existing.links.append(contentsOf: added)
                stored[project.id] = existing
                result.linksAdded += added.count
            } else {
                stored[project.id] = project
                result.created += 1
            }
        }
        return result
    }
}

/// Scripted `FirebaseProjectCataloging`: projects and apps per account /
/// project id, or an error.
@MainActor
final class MockFirebaseProjectCatalog: FirebaseProjectCataloging {

    var projectsByAccount: [String: [FirebaseCatalogProject]] = [:]
    var failingAccountIds: Set<String> = []
    /// Apps by project id (`apps(of:projectIds:)`); a project missing here
    /// is left out of the result, like one whose apps can't be read.
    var appsByProject: [String: [FirebaseCatalogApp]] = [:]
    var failingAppsAccountIds: Set<String> = []
    var error: Error = FirebaseProjectCatalogError.missingCredentials
    private(set) var requestedAccountIds: [String] = []
    private(set) var requestedAppsProjectIds: [[String]] = []

    func projects(of account: AccountModel) async throws -> [FirebaseCatalogProject] {
        requestedAccountIds.append(account.id)
        if failingAccountIds.contains(account.id) { throw error }
        return projectsByAccount[account.id] ?? []
    }

    func apps(of account: AccountModel, projectIds: [String]) async throws -> [String: [FirebaseCatalogApp]] {
        requestedAppsProjectIds.append(projectIds.sorted())
        if failingAppsAccountIds.contains(account.id) { throw error }
        return appsByProject.filter { projectIds.contains($0.key) }
    }
}

/// Saves the stored data the Projects feature reads, with the app's real keys.
enum ProjectTestFixtures {

    static func seed(_ account: AccountModel, in storage: MockPersistentStorable) async throws {
        try await storage.save(account, id: account.id)
    }

    @discardableResult
    static func seedApp(
        id: String,
        name: String,
        bundleId: String? = nil,
        account: AccountModel,
        state: AppStoreState? = nil,
        version: String? = nil,
        iconUrl: String? = nil,
        isArchived: Bool = false,
        in storage: MockPersistentStorable
    ) async throws -> AppModel {
        let app = AppModel(
            id: id,
            name: name,
            bundleId: bundleId ?? "com.test.\(id)",
            accountId: account.id,
            iconUrl: iconUrl,
            appStoreState: state,
            versionString: version,
            isArchived: isArchived
        )
        try await storage.save(app, id: "\(account.id).\(app.id)")
        return app
    }

    static func seedPlayApps(_ apps: [GooglePlayAppItem], account: AccountModel, in storage: MockPersistentStorable) async throws {
        try await storage.save(apps, id: GooglePlayAppItem.cacheKey(accountId: account.id))
    }

    static func playApp(_ packageName: String, title: String? = nil) -> GooglePlayAppItem {
        GooglePlayAppItem(id: packageName, packageName: packageName, title: title, isManuallyAdded: false)
    }
}

// MARK: - Project widget services

@MainActor
final class MockAppStoreDownloadsFetcher: AppStoreDownloadsFetching {
    var results: [String: AppStoreDownloadsResult] = [:]
    var failingAppIds: Set<String> = []
    private(set) var calls: [(appId: String, period: ProjectDownloadsPeriod)] = []

    func downloads(appId: String, account: AccountModel, period: ProjectDownloadsPeriod) async throws -> AppStoreDownloadsResult {
        calls.append((appId, period))
        if failingAppIds.contains(appId) { throw ProjectMockError.failed }
        return results["\(appId).\(period.rawValue)"] ?? results[appId] ?? .awaitingData
    }
}

@MainActor
final class MockTestFlightSummaryFetcher: TestFlightSummaryFetching {
    var summaries: [String: TestFlightSummary] = [:]
    var error: Error?
    private(set) var calls: [String] = []

    func summary(appId: String, account: AccountModel) async throws -> TestFlightSummary {
        calls.append(appId)
        if let error { throw error }
        return summaries[appId] ?? TestFlightSummary(latestBuild: nil, groupCount: 0, externalGroupCount: 0, testerCount: nil)
    }
}

@MainActor
final class MockRemoteConfigSummaryFetcher: RemoteConfigSummaryFetching {
    var summaries: [String: RemoteConfigSummary] = [:]
    var error: Error?
    private(set) var calls: [String] = []

    func summary(projectId: String, account: AccountModel) async throws -> RemoteConfigSummary {
        calls.append(projectId)
        if let error { throw error }
        return summaries[projectId] ?? RemoteConfigSummary(versionNumber: nil, updateTime: nil, updatedBy: nil, parameterCount: 0, conditionCount: 0)
    }
}

enum ProjectMockError: Error {
    case failed
}

@MainActor
final class MockCodeCISummaryFetcher: CodeCISummaryFetching {
    /// Keyed by `CodeRepository.id`.
    var summaries: [String: CodeCISummary] = [:]
    var error: Error?
    private(set) var calls: [String] = []

    func summary(of repository: CodeRepository, account: AccountModel) async throws -> CodeCISummary {
        calls.append(repository.id)
        if let error { throw error }
        return summaries[repository.id] ?? CodeCISummary(latestRun: nil, openPullRequestCount: 0)
    }
}

/// Hands out a provider per account id (none ⇒ no credentials).
@MainActor
final class MockCodeHostProviderResolver: CodeHostProviderResolving {
    var providers: [String: MockCodeHostProvider] = [:]

    func provider(for account: AccountModel) -> (any CodeHostProviding)? {
        providers[account.id]
    }
}

extension ProjectWidgetServices {
    @MainActor
    static func mock(
        downloads: MockAppStoreDownloadsFetcher = MockAppStoreDownloadsFetcher(),
        testFlight: MockTestFlightSummaryFetcher = MockTestFlightSummaryFetcher(),
        remoteConfig: MockRemoteConfigSummaryFetcher = MockRemoteConfigSummaryFetcher(),
        codeCI: MockCodeCISummaryFetcher = MockCodeCISummaryFetcher()
    ) -> ProjectWidgetServices {
        ProjectWidgetServices(downloads: downloads, testFlight: testFlight, remoteConfig: remoteConfig, codeCI: codeCI)
    }
}

// MARK: - Release timeline

@MainActor
final class MockAppStoreReleaseFetcher: AppStoreReleaseFetching {
    var versionsByApp: [String: [AppStoreVersionModel]] = [:]
    var buildsByApp: [String: [BuildModel]] = [:]
    var failsVersions = false

    func versions(appId: String, account: AccountModel) async throws -> [AppStoreVersionModel] {
        if failsVersions { throw ProjectMockError.failed }
        return versionsByApp[appId] ?? []
    }

    func builds(appId: String, account: AccountModel) async throws -> [BuildModel] {
        buildsByApp[appId] ?? []
    }
}

@MainActor
final class MockRemoteConfigVersionsFetcher: RemoteConfigVersionsFetching {
    var publishes: [String: [RemoteConfigPublish]] = [:]

    func publishes(projectId: String, account: AccountModel) async throws -> [RemoteConfigPublish] {
        publishes[projectId] ?? []
    }
}

/// A timeline source returning fixed events.
@MainActor
final class MockReleaseEventSource: ProjectReleaseEventSource {
    let name: String
    var stored: [ProjectReleaseEvent]
    var fetched: [ProjectReleaseEvent]?
    private(set) var storedCalls = 0
    private(set) var fetchCalls = 0

    init(name: String, stored: [ProjectReleaseEvent] = [], fetched: [ProjectReleaseEvent]? = nil) {
        self.name = name
        self.stored = stored
        self.fetched = fetched
    }

    func storedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent] {
        storedCalls += 1
        return stored
    }

    func fetchedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent]? {
        fetchCalls += 1
        return fetched
    }
}
