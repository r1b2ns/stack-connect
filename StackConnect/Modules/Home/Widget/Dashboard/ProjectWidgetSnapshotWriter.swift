import Combine
import Foundation
import StackCore
import WidgetKit

/// Writes the project home-screen widget's snapshot (flag `projects`, plan
/// `projects.md` §9 phase 6): per project, its identity and a compact status
/// built from stored data only — store versions in review and awaiting
/// release (the Home lists, narrowed to the project's apps), each store app's
/// latest version and state (the Project Apps widget's rows) and the most
/// urgent latest CI run of its repositories (the repository lists' cache).
///
/// With the flag OFF it writes nothing and deletes any earlier snapshot, so
/// the widget's configuration lists no project.
enum ProjectWidgetSnapshotWriter {

    /// Store apps kept per project: more than the medium family draws.
    static let maxApps = 4

    // MARK: - Pure

    /// The snapshot of `projects` (in list order) from what storage holds.
    /// - Parameters:
    ///   - stores: every store app (`ProjectWidgetDataLoader.loadStores`, scope `.everything`).
    ///   - lists: the Home lists (`WidgetDashboardSnapshotWriter.loadLists`).
    ///   - repositories: the stored repositories of the projects' repository links.
    static func snapshot(
        projects: [ProjectModel],
        stores: ProjectStoreData,
        lists: DashboardLists,
        repositories: [LinkedItemRef: ProjectRepositoryEntry],
        generatedAt: Date = Date()
    ) -> ProjectWidgetSnapshot {
        let ordered = projects.sorted { ($0.sortIndex, $0.createdAt) < ($1.sortIndex, $1.createdAt) }
        return ProjectWidgetSnapshot(
            generatedAt: generatedAt,
            projects: ordered.map { project(of: $0, stores: stores, lists: lists, repositories: repositories) }
        )
    }

    static func project(
        of project: ProjectModel,
        stores: ProjectStoreData,
        lists: DashboardLists,
        repositories: [LinkedItemRef: ProjectRepositoryEntry]
    ) -> ProjectWidgetProject {
        let scope = WidgetScope.project(ProjectScope(project: project))
        let items = Set(project.links.map(\.item))
        let data = ProjectStoreData(
            accounts: stores.accounts,
            appStoreApps: scope.filterAppStoreApps(stores.appStoreApps),
            googlePlay: scope.filterGooglePlaySources(stores.googlePlay)
        )
        let apps = ProjectAppRow.build(data).map(app)
        return ProjectWidgetProject(
            id: project.id.uuidString,
            name: project.name,
            initials: project.initials,
            colorKey: project.colorKey.rawValue,
            deepLink: DeepLink.project(id: project.id).url.absoluteString,
            inReviewCount: lists.inReview.filter { items.contains(item(of: $0)) }.count,
            awaitingReleaseCount: lists.awaitingRelease.filter { items.contains(item(of: $0)) }.count,
            apps: Array(apps.prefix(maxApps)),
            appCount: apps.count,
            ci: ci(of: ProjectRepositoryCatalog.repositoryRefs(in: project.links.map(\.item)).compactMap { ref in
                repositories[.repository(accountId: ref.accountId, host: ref.host, path: ref.path)]
            })
        )
    }

    /// The link a Home list row stands for, `.unknown` for anything else.
    private static func item(of entry: DashboardEntry) -> LinkedItemRef {
        switch entry.provider {
        case .apple:      return .appStoreApp(accountId: entry.accountId, appId: entry.appId)
        case .googlePlay: return .googlePlayApp(accountId: entry.accountId, packageName: entry.appId)
        default:          return .unknown(raw: Data())
        }
    }

    private static func app(_ row: ProjectAppRow) -> ProjectWidgetApp {
        ProjectWidgetApp(
            id: row.id,
            name: row.appName,
            iconUrl: row.iconUrl,
            platform: row.platforms.first,
            versionText: row.version,
            statusText: row.statusText,
            statusColor: row.statusColor
        )
    }

    /// The most urgent latest run of `entries` (`CodeCIOverview.urgency`);
    /// `nil` without a repository.
    static func ci(of entries: [ProjectRepositoryEntry]) -> ProjectWidgetCI? {
        guard !entries.isEmpty else { return nil }
        let statuses = Set(entries.compactMap { $0.summary?.latestRun?.status })
        let status = CodeCIOverview.urgency.first(where: statuses.contains)
        return ProjectWidgetCI(
            statusText: status?.title,
            statusColor: status.map { DashboardStatusColor($0.linkStatusColor) } ?? .gray,
            systemImage: status?.systemImage ?? "chevron.left.forwardslash.chevron.right",
            repositoryCount: entries.count
        )
    }

    // MARK: - Write

    /// Rebuilds and saves the snapshot (flag ON) or deletes it (flag OFF).
    /// A failure keeps the previous snapshot (logged).
    /// - Parameters:
    ///   - lists: the Home lists when the caller just loaded them (the
    ///     dashboard snapshot writer); loaded otherwise.
    ///   - reloadsTimelines: `false` when the caller reloads every timeline.
    static func write(
        storage: PersistentStorable,
        lists: DashboardLists? = nil,
        featureFlags: FeatureFlags = .shared,
        to url: URL? = ProjectWidgetSnapshotStore.fileURL(),
        reloadsTimelines: Bool = true
    ) async {
        defer {
            if reloadsTimelines {
                WidgetCenter.shared.reloadTimelines(ofKind: ProjectWidgetKinds.project)
            }
        }
        guard featureFlags.isEnabled(.projects) else {
            ProjectWidgetSnapshotStore.remove(at: url)
            return
        }
        do {
            let projects = try await storage.fetchAll(ProjectModel.self)
            let homeLists: DashboardLists
            if let lists {
                homeLists = lists
            } else {
                homeLists = try await WidgetDashboardSnapshotWriter.loadLists(storage: storage, featureFlags: featureFlags)
            }
            let stores = await ProjectWidgetDataLoader.loadStores(storage: storage, scope: .everything)
            let items = Set(projects.flatMap { $0.links.map(\.item) })
            let entries = await ProjectRepositoryCatalog.entries(for: items, storage: storage, accounts: stores.accounts)
            let repositories = Dictionary(entries.map { ($0.item, $0) }, uniquingKeysWith: { first, _ in first })
            let built = snapshot(projects: projects, stores: stores, lists: homeLists, repositories: repositories)
            try ProjectWidgetSnapshotStore.save(built, to: url)
            Log.print.info("[Widget] Project snapshot written: \(built.projects.count) projects")
        } catch {
            Log.print.error("[Widget] Project snapshot write failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - Refresher

/// Rewrites the project widget's snapshot when projects or accounts change
/// (syncs write it through `WidgetDashboardSnapshotWriter.write`). Bursts
/// coalesce: a new write cancels the one waiting.
@MainActor
final class ProjectWidgetSnapshotRefresher {

    static let shared = ProjectWidgetSnapshotRefresher()

    private let storage: PersistentStorable
    private let notificationCenter: NotificationCenter
    private let write: @MainActor (PersistentStorable) async -> Void
    private var subscriptions = Set<AnyCancellable>()

    /// The write scheduled last. Exposed so tests can await it.
    private(set) var pendingWrite: Task<Void, Never>?

    init(
        storage: PersistentStorable? = nil,
        notificationCenter: NotificationCenter = .default,
        write: @escaping @MainActor (PersistentStorable) async -> Void = { await ProjectWidgetSnapshotWriter.write(storage: $0) }
    ) {
        self.storage = storage ?? SwiftDataStorable.shared
        self.notificationCenter = notificationCenter
        self.write = write
    }

    /// Whether the app starts the refresher at launch: with the flag ON; with
    /// it OFF only to delete a snapshot an earlier launch left, and never in
    /// the fake data mode (its demo data writes no project snapshot).
    nonisolated static func shouldStart(projectsEnabled: Bool, isFakeDataMode: Bool, hasSnapshot: Bool) -> Bool {
        if projectsEnabled { return true }
        return !isFakeDataMode && hasSnapshot
    }

    /// Writes now (a launch with the flag OFF deletes an earlier snapshot),
    /// then after every project or account change. Calling it again only writes.
    func start() {
        if subscriptions.isEmpty {
            notificationCenter.publisher(for: .projectsDidChange)
                .merge(with: notificationCenter.publisher(for: .accountsDidChange))
                .sink { [weak self] _ in
                    Task { @MainActor [weak self] in self?.scheduleWrite() }
                }
                .store(in: &subscriptions)
        }
        scheduleWrite()
    }

    func scheduleWrite() {
        pendingWrite?.cancel()
        let storage = storage
        let write = write
        pendingWrite = Task {
            // Coalesces a burst (an import posts per project and per account).
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await write(storage)
        }
    }
}
