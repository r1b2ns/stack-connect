import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol ProjectsListViewModelProtocol: ObservableObject {
    var uiState: ProjectsListUiState { get set }
    func load() async
    /// Swipe to delete: asks for a confirmation first.
    func requestDelete(_ row: ProjectsListRow)
    /// The confirmation's "Delete Project". Takes the row the confirmation
    /// presented: SwiftUI resets the alert's binding (`cancelDelete()`)
    /// before the button's action runs, so `pendingDelete` is already gone.
    func confirmDelete(_ row: ProjectsListRow) async
    /// The confirmation closed (Cancel, or SwiftUI resetting its binding).
    func cancelDelete()
    func clearSearch()
}

// MARK: - UiState

/// One store (or Code) and how many of a project's items it holds.
struct ProjectsListGroupCount: Hashable, Identifiable {
    let kind: AccountProviderGroup.Kind
    let count: Int

    var id: String { kind.id }
}

/// A project in the list.
struct ProjectsListRow: Identifiable, Hashable {
    let id: UUID
    let name: String
    /// The items that resolve (their account is still stored).
    let itemCount: Int
    /// Per store, in the project screen's section order.
    let groups: [ProjectsListGroupCount]
    /// The project's color; `nil` keeps the default Projects tint.
    var color: StackProjectColor? = nil
}

struct ProjectsListUiState {
    var rows: [ProjectsListRow] = []
    var hasLoaded = false
    var query = ""
    /// The project whose deletion is being confirmed.
    var pendingDelete: ProjectsListRow?
    var toastMessage: ToastMessage?

    /// `rows` narrowed to the search (name, case- and diacritic-insensitive).
    var visibleRows: [ProjectsListRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return rows }
        return rows.filter { $0.name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// No project yet: the "Create Project" empty state.
    var showsEmptyState: Bool { hasLoaded && rows.isEmpty }

    /// Projects exist but none matches the search.
    var showsNoResults: Bool { !rows.isEmpty && visibleRows.isEmpty }

    var deleteConfirmation: StackConfirmation? {
        pendingDelete.map(Self.deleteConfirmation(for:))
    }

    /// The confirmation asked before deleting `row`.
    static func deleteConfirmation(for row: ProjectsListRow) -> StackConfirmation {
        StackConfirmation(
            title: String(localized: "Delete “\(row.name)”?", comment: "Projects: title of the confirmation before deleting a project. The placeholder is its name."),
            message: String(localized: "The project is deleted from this device. The apps, Firebase projects and repositories it links stay in their accounts.",
                            comment: "Projects: message of the confirmation before deleting a project."),
            confirmTitle: String(localized: "Delete Project", comment: "Projects: confirms deleting a project."),
            isDestructive: true,
            confirmIdentifier: "projects.confirmDelete"
        )
    }
}

// MARK: - Implementation

@MainActor
final class ProjectsListViewModel: ProjectsListViewModelProtocol {

    @Published var uiState = ProjectsListUiState()

    private let store: StackProjectStoring
    private let inventory: StackProjectInventoryLoading
    private let analytics: AnalyticsTracking
    private var cancellables = Set<AnyCancellable>()
    /// A change notification arrived while a deletion was being confirmed:
    /// reload once the confirmation closes.
    private var hasDeferredReload = false
    /// Bumped by a deletion: a load started before it (the deferred reload
    /// `cancelDelete()` runs as the alert closes) must not bring the deleted
    /// row back.
    private var rowsGeneration = 0

    init(
        store: StackProjectStoring? = nil,
        storage: PersistentStorable? = nil,
        inventory: StackProjectInventoryLoading? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        notificationCenter: NotificationCenter = .default
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.store = store ?? StackProjectStore.store(for: storage, notificationCenter: notificationCenter)
        self.inventory = inventory ?? StackProjectInventoryLoader(storage: storage)
        self.analytics = analytics

        // A project created, edited or deleted elsewhere, or an account
        // (and its items) deleted.
        Publishers.Merge(
            notificationCenter.publisher(for: .stackProjectsDidChange),
            notificationCenter.publisher(for: .accountsDidChange)
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            Task { await self?.reloadAfterChange() }
        }
        .store(in: &cancellables)
    }

    func load() async {
        let generation = rowsGeneration
        do {
            let projects = try await store.projects()
            let inventory = await inventory.load()
            // A deletion finished meanwhile: these rows predate it.
            guard generation == rowsGeneration else { return }
            let rows = projects.map { Self.row(for: $0, inventory: inventory) }
            // Every write to `uiState` re-renders the list: only publish rows
            // that actually changed.
            if rows != uiState.rows {
                uiState.rows = rows
            }
            // The project being confirmed was deleted elsewhere.
            if let pending = uiState.pendingDelete, !rows.contains(where: { $0.id == pending.id }) {
                uiState.pendingDelete = nil
            }
        } catch {
            Log.print.error("[Projects] Failed to load projects: \(error.localizedDescription, privacy: .public)")
        }
        if !uiState.hasLoaded {
            uiState.hasLoaded = true
        }
    }

    func requestDelete(_ row: ProjectsListRow) {
        uiState.pendingDelete = row
    }

    func cancelDelete() {
        guard uiState.pendingDelete != nil else { return }
        uiState.pendingDelete = nil
        runDeferredReload()
    }

    func confirmDelete(_ row: ProjectsListRow) async {
        if uiState.pendingDelete != nil {
            uiState.pendingDelete = nil
        }
        defer { runDeferredReload() }
        let count = [AnalyticsParameterKey.count: AnalyticsValue.string(AnalyticsCountBucket(count: row.itemCount).rawValue)]
        do {
            try await store.delete(id: row.id)
            rowsGeneration += 1
            uiState.rows.removeAll { $0.id == row.id }
            analytics.track(.action(.deleteProject, on: .projects, result: .success, parameters: count))
        } catch {
            Log.print.error("[Projects] Failed to delete a project: \(error.localizedDescription, privacy: .public)")
            uiState.toastMessage = ToastMessage(error.userFacingMessage, icon: "exclamationmark.triangle.fill")
            analytics.track(.action(.deleteProject, on: .projects, result: .failure, parameters: count))
        }
    }

    /// A project or account changed elsewhere. Held while a deletion is being
    /// confirmed, so the list under the confirmation doesn't change.
    func reloadAfterChange() async {
        guard uiState.pendingDelete == nil else {
            hasDeferredReload = true
            return
        }
        await load()
    }

    private func runDeferredReload() {
        guard hasDeferredReload else { return }
        hasDeferredReload = false
        Task { await load() }
    }

    func clearSearch() {
        uiState.query = ""
    }

    static func row(for project: StackProject, inventory: StackProjectInventory) -> ProjectsListRow {
        let resolved = project.items.compactMap(inventory.resolve)
        return ProjectsListRow(
            id: project.id,
            name: project.name,
            itemCount: resolved.count,
            groups: StackProjectGrouping.counts(of: resolved).map { ProjectsListGroupCount(kind: $0.kind, count: $0.count) },
            color: project.color
        )
    }
}
