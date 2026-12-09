import Combine
import Foundation
import StackCore
import StackProtocols

// MARK: - Protocol

/// A project's home: its dashboard (scoped widgets, editable through
/// `WidgetCustomizing`). The Releases segment has its own view model
/// (`ProjectReleasesViewModelProtocol`).
@MainActor
protocol ProjectHomeViewModelProtocol: WidgetCustomizing {
    var uiState: ProjectHomeUiState { get set }
    /// Reads the project, builds its widgets with the project's scope and
    /// loads them from storage, then refreshes the Firebase numbers.
    func load() async
    /// Pull to refresh: syncs every account, then loads again.
    func refresh() async
}

// MARK: - UiState

enum ProjectHomeSegment: String, CaseIterable, Identifiable, Hashable {
    case dashboard
    case releases

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard:
            return String(localized: "Dashboard", comment: "Project home: segment with the project's widgets.")
        case .releases:
            return String(localized: "Releases", comment: "Project home: segment with the project's release timeline.")
        }
    }
}

struct ProjectHomeUiState {
    let projectId: UUID
    var project: ProjectModel?
    var segment: ProjectHomeSegment = .dashboard
    /// The dashboard's widgets, in order, built with the project's scope.
    var widgets: [any HomeWidget] = []
    /// The project's Firebase projects, for Customize Widgets' picker.
    var firebaseWidgetProjects: [HomeWidgetFirebaseTarget] = []
    var hasLoaded = false
    var errorMessage: String?
    /// The project was shown, then deleted (from its services): the view
    /// leaves the screen.
    var isDeleted = false

    init(projectId: UUID) {
        self.projectId = projectId
    }

    var title: String {
        project?.name ?? String(localized: "Project", comment: "Project services: navigation title while the project loads.")
    }

    /// The project doesn't exist (deleted elsewhere, or a stale link).
    var isMissing: Bool { hasLoaded && project == nil }

    var scope: ProjectScope? {
        project.map(ProjectScope.init(project:))
    }

    var configurations: [HomeWidgetConfiguration] {
        widgets.map(\.configuration)
    }

    /// No widget yet: the "Add Widget" empty state.
    var showsEmptyDashboard: Bool {
        project != nil && widgets.isEmpty
    }

    /// The dashboard's rows for a grid of `columns` columns: with two
    /// (regular width), compact widgets two by two and expanded alone; with
    /// one (compact width), every widget alone.
    func dashboardRows(columns: Int) -> [ProjectDashboardRow] {
        ProjectDashboardLayout.rows(for: widgets.map(\.configuration.size), columns: columns).map { indexes in
            ProjectDashboardRow(widgets: indexes.map { widgets[$0] })
        }
    }

}

// MARK: - Implementation

@MainActor
final class ProjectHomeViewModel: ProjectHomeViewModelProtocol {

    @Published var uiState: ProjectHomeUiState

    private let store: ProjectStoring
    private let storage: PersistentStorable
    private let firebaseWidgets: FirebaseAnalyticsWidgetRefreshing
    private let projectServices: ProjectWidgetServices?
    private let syncService: SyncService
    private let analytics: AnalyticsTracking
    private let featureFlags: FeatureFlags
    /// The scope the current widgets were built with: a change of links
    /// rebuilds them.
    private var builtScope: ProjectScope?
    /// Dashboard writes, chained so they reach the store in order.
    private(set) var pendingSave: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(
        projectId: UUID,
        store: ProjectStoring? = nil,
        storage: PersistentStorable? = nil,
        firebaseWidgets: FirebaseAnalyticsWidgetRefreshing? = nil,
        projectServices: ProjectWidgetServices? = nil,
        syncService: SyncService = .shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        notificationCenter: NotificationCenter = .default
    ) {
        let resolvedStorage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = ProjectHomeUiState(projectId: projectId)
        self.store = store ?? ProjectStore.live()
        self.storage = resolvedStorage
        self.firebaseWidgets = firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: resolvedStorage)
        self.projectServices = projectServices
        self.syncService = syncService
        self.analytics = analytics
        self.featureFlags = featureFlags

        // Links or the dashboard changed (services screen, customize, an
        // account deletion's cascade), or the project was deleted.
        notificationCenter.publisher(for: .projectsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reload() }
            }
            .store(in: &cancellables)
        // A deleted account takes its apps with it.
        notificationCenter.publisher(for: .accountsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reload() }
            }
            .store(in: &cancellables)
        // A sync finished: the widgets read fresh data.
        syncService.$state
            .map(\.lastSyncedAt)
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reload() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Loading

    func load() async {
        await reload()
        // Network, throttled per project: after the local content is up.
        await refreshFirebaseWidgets()
    }

    func refresh() async {
        await syncService.syncAll(trigger: .manual, screen: .projectHome).value
        await load()
        analytics.track(.action(.refresh, on: .projectHome, result: syncService.state.lastError == nil ? .success : .failure))
    }

    /// Storage only.
    private func reload() async {
        guard !uiState.isDeleted else { return }
        do {
            guard let project = try await store.project(id: uiState.projectId) else {
                if uiState.project != nil {
                    Log.print.info("[ProjectHome] The project was deleted")
                    uiState.isDeleted = true
                }
                uiState.project = nil
                uiState.widgets = []
                builtScope = nil
                uiState.hasLoaded = true
                return
            }
            uiState.project = project
            let rebuilt = rebuildWidgetsIfNeeded(for: project)
            uiState.hasLoaded = true
            for widget in rebuilt {
                await widget.load()
            }
        } catch {
            Log.print.error("[ProjectHome] Load failed: \(error.localizedDescription)")
            uiState.errorMessage = error.userFacingMessage
            uiState.hasLoaded = true
        }
    }

    /// Makes the widgets of `project.dashboard` with the project's scope,
    /// keeping the instances whose configuration and scope didn't change.
    /// Returns the widgets to load (all of them: storage may have changed).
    private func rebuildWidgetsIfNeeded(for project: ProjectModel) -> [any HomeWidget] {
        let scope = ProjectScope(project: project)
        if scope == builtScope, project.dashboard == uiState.configurations {
            return uiState.widgets
        }
        let reusable = scope == builtScope
            ? Dictionary(uiState.widgets.map { ($0.configuration, $0) }, uniquingKeysWith: { first, _ in first })
            : [:]
        builtScope = scope
        uiState.widgets = project.dashboard.map { configuration in
            reusable[configuration] ?? makeWidget(configuration, scope: scope)
        }
        return uiState.widgets
    }

    private func makeWidget(_ configuration: HomeWidgetConfiguration, scope: ProjectScope) -> any HomeWidget {
        HomeWidgetRegistry.make(for: configuration, storage: storage, scope: .project(scope),
                                firebaseWidgets: firebaseWidgets, projectServices: projectServices,
                                featureFlags: featureFlags)
    }

    // MARK: - Firebase

    /// The Firebase projects the dashboard's Firebase widgets show: each
    /// Firebase Analytics widget's project, and every Firebase project of
    /// the project when Crashes by Release is on the dashboard.
    private func firebaseTargets() -> [HomeWidgetFirebaseTarget] {
        guard let scope = uiState.scope else { return [] }
        let names = firebaseWidgets.currentSnapshot()?.projectNames ?? [:]
        var seen = Set<String>()
        return uiState.widgets
            .filter(\.kind.readsFirebaseSnapshot)
            .flatMap { widget -> [HomeWidgetFirebaseTarget] in
                if widget.kind.requiresFirebaseProject {
                    return WidgetScope.project(scope).firebaseTarget(for: widget.configuration, knownNames: names).map { [$0] } ?? []
                }
                return scope.firebaseTargets(knownNames: names)
            }
            .filter { seen.insert($0.id).inserted }
    }

    /// Refreshes the numbers of the projects shown (throttled), then redraws
    /// the Firebase widgets from the snapshot.
    private func refreshFirebaseWidgets() async {
        let targets = firebaseTargets()
        guard !targets.isEmpty else { return }
        await firebaseWidgets.refresh(pinned: targets)
        for widget in uiState.widgets where widget.kind.readsFirebaseSnapshot {
            await widget.load()
        }
    }

    // MARK: - WidgetCustomizing

    var widgetCustomization: WidgetCustomizationState {
        WidgetCustomizationState(
            widgets: uiState.configurations,
            firebaseProjects: uiState.firebaseWidgetProjects,
            hasFirebaseAccounts: !(uiState.scope?.firebaseProjects.isEmpty ?? true),
            supportsSizes: true,
            screen: .projectCustomizeWidgets
        )
    }

    /// Kinds the project can feed and the feature flags allow
    /// (`HomeWidgetKind.isAvailable`); those already on the dashboard only
    /// for the Firebase Analytics ones (one per Firebase project).
    func availableWidgetKinds() -> [HomeWidgetKind] {
        guard let scope = uiState.scope else { return [] }
        let active = Set(uiState.widgets.map(\.kind))
        return HomeWidgetKind.allCases.filter { kind in
            WidgetScope.project(scope).canFeed(kind) && kind.isAvailable(featureFlags: featureFlags)
                && (kind.requiresFirebaseProject || !active.contains(kind))
        }
    }

    func addWidget(_ kind: HomeWidgetKind) {
        guard let scope = uiState.scope,
              !kind.requiresFirebaseProject,
              WidgetScope.project(scope).canFeed(kind),
              kind.isAvailable(featureFlags: featureFlags),
              !uiState.widgets.contains(where: { $0.kind == kind }) else { return }
        track(.addWidget, kind: kind)
        let size: HomeWidgetSize = kind.supportedSizes.contains(.expanded) ? .expanded : (kind.supportedSizes.first ?? .expanded)
        let widget = makeWidget(HomeWidgetConfiguration(kind: kind, size: size), scope: scope)
        uiState.widgets.append(widget)
        saveDashboard()
        Task {
            await widget.load()
            if kind.readsFirebaseSnapshot { await refreshFirebaseWidgets() }
        }
    }

    func addFirebaseWidget(_ kind: HomeWidgetKind, project: HomeWidgetFirebaseTarget) {
        guard let scope = uiState.scope,
              kind.requiresFirebaseProject,
              scope.linksFirebaseProject(accountId: project.accountId, projectId: project.projectId) else { return }
        let shown = uiState.widgets
            .filter { $0.kind == kind }
            .compactMap { WidgetScope.project(scope).firebaseTarget(for: $0.configuration)?.id }
        guard !shown.contains(project.id) else { return }
        track(.addWidget, kind: kind)
        let widget = makeWidget(HomeWidgetConfiguration(kind: kind, firebaseProject: project), scope: scope)
        uiState.widgets.append(widget)
        saveDashboard()
        Task {
            await widget.load()
            await refreshFirebaseWidgets()
        }
    }

    /// The project's Firebase projects, named from the widgets' snapshot and
    /// grouped by their account's name (stored data only).
    func loadFirebaseWidgetProjects() async {
        guard let scope = uiState.scope, !scope.firebaseProjects.isEmpty else {
            uiState.firebaseWidgetProjects = []
            return
        }
        let names = firebaseWidgets.currentSnapshot()?.projectNames ?? [:]
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        let accountNames = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        uiState.firebaseWidgetProjects = scope.firebaseTargets(knownNames: names).map { target in
            var target = target
            target.accountName = accountNames[target.accountId]
            return target
        }
    }

    func removeWidget(id: UUID) {
        guard let index = uiState.widgets.firstIndex(where: { $0.id == id }) else { return }
        track(.removeWidget, kind: uiState.widgets[index].kind)
        uiState.widgets.remove(at: index)
        saveDashboard()
    }

    func moveWidgets(from source: IndexSet, to destination: Int) {
        analytics.track(.action(.reorderWidgets, on: .projectCustomizeWidgets))
        uiState.widgets.move(fromOffsets: source, toOffset: destination)
        saveDashboard()
    }

    func setWidgetSize(id: UUID, to size: HomeWidgetSize) {
        guard let scope = uiState.scope,
              let index = uiState.widgets.firstIndex(where: { $0.id == id }),
              uiState.widgets[index].kind.supportedSizes.contains(size),
              uiState.widgets[index].configuration.size != size else { return }
        var configuration = uiState.widgets[index].configuration
        configuration.size = size
        track(.resizeWidget, kind: configuration.kind)
        let widget = makeWidget(configuration, scope: scope)
        uiState.widgets[index] = widget
        saveDashboard()
        Task { await widget.load() }
    }

    // MARK: - Saving

    /// Writes the dashboard through the store. The model is updated first,
    /// so the store's change notification finds nothing to rebuild.
    private func saveDashboard() {
        let configurations = uiState.configurations
        let projectId = uiState.projectId
        uiState.project?.dashboard = configurations
        let previous = pendingSave
        pendingSave = Task { [weak self, store] in
            await previous?.value
            do {
                try await store.setDashboard(configurations, for: projectId)
            } catch {
                Log.print.error("[ProjectHome] Saving the dashboard failed: \(error.localizedDescription)")
                self?.uiState.errorMessage = error.userFacingMessage
            }
        }
    }

    private func track(_ action: AnalyticsAction, kind: HomeWidgetKind) {
        analytics.track(.action(action, on: .projectCustomizeWidgets, parameters: [AnalyticsParameterKey.kind: .string(kind.rawValue)]))
    }
}

// MARK: - Layout

/// One row of the project dashboard.
struct ProjectDashboardRow: Identifiable {
    let widgets: [any HomeWidget]

    var id: String { widgets.map(\.id.uuidString).joined(separator: "+") }
}

/// The project dashboard's grid. With two columns (regular width, iPad): an
/// expanded widget takes a row (both columns); compact widgets fill the rows
/// two by two, in order, and a compact widget followed by an expanded one
/// (or last) sits alone in its row, keeping one column's width. With one
/// column (compact width: iPhone, a narrow iPad split) every widget takes
/// the full width, one per row: half of an iPhone is too narrow for a widget.
enum ProjectDashboardLayout {
    /// The columns of a dashboard laid out in a horizontal size class
    /// (`nil`, unknown, counts as compact).
    static func columns(isRegularWidth: Bool) -> Int {
        isRegularWidth ? 2 : 1
    }

    /// Rows of indexes into `sizes`, for a grid of `columns` columns (1 or 2).
    static func rows(for sizes: [HomeWidgetSize], columns: Int) -> [[Int]] {
        guard columns > 1 else {
            return sizes.indices.map { [$0] }
        }
        var rows: [[Int]] = []
        var pending: Int?
        for (index, size) in sizes.enumerated() {
            switch size {
            case .expanded:
                if let compact = pending {
                    rows.append([compact])
                    pending = nil
                }
                rows.append([index])
            case .compact:
                if let compact = pending {
                    rows.append([compact, index])
                    pending = nil
                } else {
                    pending = index
                }
            }
        }
        if let compact = pending {
            rows.append([compact])
        }
        return rows
    }
}
