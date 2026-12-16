import Foundation

// MARK: - Protocol

/// The projects list's "Move to Group" sheet: one project, the groups it can
/// go to (searchable), "No Group", and a new group created on the spot.
@MainActor
protocol ProjectMoveToGroupViewModelProtocol: ObservableObject {
    var uiState: ProjectMoveToGroupUiState { get set }
    /// Reads the groups again (the sheet opens on the list's copy).
    func load() async
    /// A row: moves the project there (`nil`: No Group) and closes the sheet.
    /// Its current place only closes the sheet.
    func select(_ groupId: UUID?) async
    /// "+" or the empty state's "Create Group": asks for the name.
    func requestNewGroup()
    /// The name alert closed without saving.
    func cancelNewGroup()
    /// The name alert's "Save": creates the group, moves the project into it
    /// and closes the sheet. A blank name changes nothing.
    func createGroup(named name: String) async
}

// MARK: - UiState

/// A row of the sheet: a group, or No Group.
struct ProjectMoveToGroupChoice: Identifiable, Hashable {
    /// `nil`: No Group.
    let groupId: UUID?
    let title: String
    /// The project is there now (checkmark).
    let isCurrent: Bool

    var id: String { groupId?.uuidString ?? ProjectsListSection.ungroupedId }
}

struct ProjectMoveToGroupUiState {
    let projectId: UUID
    let projectName: String
    /// The project's group now; `nil` when it is in no group.
    let currentGroupId: UUID?
    /// The groups, in the list's order.
    var groups: [StackProjectGroup]
    /// Whether the sheet has a search field: only when it opened with groups
    /// to search (`.searchable` must not come and go).
    let allowsSearch: Bool
    var query = ""
    /// The "New Group" name alert is on screen.
    var isNamingGroup = false
    /// A move (or a creation) is being saved: the rows are disabled.
    var isSaving = false
    /// The project moved (or stayed): the sheet closes.
    var isFinished = false
    var toastMessage: ToastMessage?

    init(row: ProjectsListRow, groups: [StackProjectGroup]) {
        projectId = row.id
        projectName = row.name
        currentGroupId = row.groupId
        self.groups = groups
        allowsSearch = !groups.isEmpty
    }

    var isSearching: Bool { StackSearch.isActive(query) }

    /// No Group first, then every group; none at all without groups (the
    /// empty state). Narrowed to the search.
    var visibleChoices: [ProjectMoveToGroupChoice] {
        guard !groups.isEmpty else { return [] }
        let all = [ProjectMoveToGroupChoice(groupId: nil, title: StackProjectGroupCopy.noGroup, isCurrent: currentGroupId == nil)]
            + groups.map { ProjectMoveToGroupChoice(groupId: $0.id, title: $0.name, isCurrent: $0.id == currentGroupId) }
        return StackSearch.filter(all, query: query) { [$0.title] }
    }

    /// No group yet: "No Groups Yet" with "Create Group".
    var showsEmptyState: Bool { groups.isEmpty }

    /// Groups exist but none matches the search.
    var showsNoResults: Bool { !groups.isEmpty && isSearching && visibleChoices.isEmpty }

    /// The name alert's texts (the same as the list's "New Group").
    var newGroupPrompt: StackNameEntryPrompt? {
        isNamingGroup ? ProjectsListGroupNamePrompt.create(moving: nil).prompt : nil
    }
}

// MARK: - Implementation

@MainActor
final class ProjectMoveToGroupViewModel: ProjectMoveToGroupViewModelProtocol {

    @Published var uiState: ProjectMoveToGroupUiState

    private let store: StackProjectStoring

    init(row: ProjectsListRow, groups: [StackProjectGroup], store: StackProjectStoring) {
        self.uiState = ProjectMoveToGroupUiState(row: row, groups: groups)
        self.store = store
    }

    func load() async {
        do {
            let groups = try await store.groups()
            if groups != uiState.groups {
                uiState.groups = groups
            }
        } catch {
            // The list's copy stays.
            Log.print.error("[Projects] Failed to read the groups to move to: \(error.localizedDescription, privacy: .public)")
        }
    }

    func select(_ groupId: UUID?) async {
        guard !uiState.isSaving else { return }
        guard groupId != uiState.currentGroupId else {
            uiState.isFinished = true
            return
        }
        uiState.isSaving = true
        defer { uiState.isSaving = false }
        do {
            try await store.moveProject(id: uiState.projectId, toGroup: groupId)
            uiState.isFinished = true
        } catch {
            showError(error, action: "move a project")
        }
    }

    func requestNewGroup() {
        guard !uiState.isSaving else { return }
        uiState.isNamingGroup = true
    }

    func cancelNewGroup() {
        uiState.isNamingGroup = false
    }

    func createGroup(named name: String) async {
        uiState.isNamingGroup = false
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !uiState.isSaving else { return }
        uiState.isSaving = true
        defer { uiState.isSaving = false }
        do {
            let group = try await store.createGroup(name: name)
            uiState.groups.append(group)
            try await store.moveProject(id: uiState.projectId, toGroup: group.id)
            uiState.isFinished = true
        } catch {
            showError(error, action: "create a group and move a project")
        }
    }

    private func showError(_ error: Error, action: StaticString) {
        Log.print.error("[Projects] Failed to \(String(describing: action), privacy: .public): \(error.localizedDescription, privacy: .public)")
        uiState.toastMessage = ToastMessage(error.userFacingMessage, icon: "exclamationmark.triangle.fill")
    }
}
