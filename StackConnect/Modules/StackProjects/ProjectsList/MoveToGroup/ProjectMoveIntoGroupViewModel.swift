import Foundation

// MARK: - Protocol

/// The projects list's "Move Existing Project…" sheet (an empty group's "Add
/// Project"): the "Move to Group" sheet in reverse. One group, the projects
/// that are elsewhere (another group or none), several picked at once.
@MainActor
protocol ProjectMoveIntoGroupViewModelProtocol: ObservableObject {
    var uiState: ProjectMoveIntoGroupUiState { get set }
    /// A row: picks or unpicks the project.
    func toggle(_ projectId: UUID)
    /// "Move": moves the picked projects into the group, in the list's order,
    /// and closes the sheet. Nothing picked changes nothing.
    func moveSelected() async
}

// MARK: - UiState

/// A project that can move into the group.
struct ProjectMoveIntoGroupCandidate: Identifiable, Hashable {
    let id: UUID
    let name: String
    /// Where it is now: its group's name, or "No Group".
    let currentPlace: String
    /// The project's tile, as the list draws it.
    var tile: StackProjectTile = .default
}

struct ProjectMoveIntoGroupUiState {
    let groupId: UUID
    let groupName: String
    /// The projects outside the group, in the list's order.
    let candidates: [ProjectMoveIntoGroupCandidate]
    var selectedIds: Set<UUID> = []
    var query = ""
    /// The moves are being saved: the rows and "Move" are disabled.
    var isSaving = false
    /// The projects moved: the sheet closes.
    var isFinished = false
    var toastMessage: ToastMessage?

    /// `rows`: the list's projects (those already in the group are left
    /// out); `groups`: to name where each one is now.
    init(group: StackProjectGroup, rows: [ProjectsListRow], groups: [StackProjectGroup]) {
        groupId = group.id
        groupName = group.name
        let names = Dictionary(groups.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        candidates = rows
            .filter { $0.groupId != group.id }
            .map { row in
                ProjectMoveIntoGroupCandidate(
                    id: row.id,
                    name: row.name,
                    currentPlace: row.groupId.flatMap { names[$0] } ?? StackProjectGroupCopy.noGroup,
                    tile: row.tile
                )
            }
    }

    var title: String { StackProjectGroupCopy.moveIntoTitle(groupName) }

    /// `candidates` narrowed to the search (name or current group).
    var visibleCandidates: [ProjectMoveIntoGroupCandidate] {
        StackSearch.filter(candidates, query: query) { [$0.name, $0.currentPlace] }
    }

    var showsNoResults: Bool { StackSearch.isActive(query) && visibleCandidates.isEmpty }

    var canMove: Bool { !selectedIds.isEmpty && !isSaving }
}

// MARK: - Implementation

@MainActor
final class ProjectMoveIntoGroupViewModel: ProjectMoveIntoGroupViewModelProtocol {

    @Published var uiState: ProjectMoveIntoGroupUiState

    private let store: StackProjectStoring

    init(group: StackProjectGroup, rows: [ProjectsListRow], groups: [StackProjectGroup], store: StackProjectStoring) {
        self.uiState = ProjectMoveIntoGroupUiState(group: group, rows: rows, groups: groups)
        self.store = store
    }

    func toggle(_ projectId: UUID) {
        guard !uiState.isSaving else { return }
        if uiState.selectedIds.contains(projectId) {
            uiState.selectedIds.remove(projectId)
        } else {
            uiState.selectedIds.insert(projectId)
        }
    }

    func moveSelected() async {
        guard uiState.canMove else { return }
        uiState.isSaving = true
        defer { uiState.isSaving = false }
        // The list's order: the projects land at the end of the group as
        // they were listed.
        let ids = uiState.candidates.map(\.id).filter(uiState.selectedIds.contains)
        do {
            for id in ids {
                try await store.moveProject(id: id, toGroup: uiState.groupId)
            }
            Log.print.info("[Projects] Moved \(ids.count, privacy: .public) projects into a group")
            uiState.isFinished = true
        } catch {
            // The ones moved before the failure stay moved (the list reloads
            // on the store's change notification).
            Log.print.error("[Projects] Failed to move projects into a group: \(error.localizedDescription, privacy: .public)")
            uiState.toastMessage = ToastMessage(error.userFacingMessage, icon: "exclamationmark.triangle.fill")
        }
    }
}
