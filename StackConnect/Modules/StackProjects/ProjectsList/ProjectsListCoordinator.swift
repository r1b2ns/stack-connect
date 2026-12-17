import SwiftUI

/// Presentations of the projects list. Navigation to a project goes through
/// the enclosing `HomeCoordinator` (`HomeRoute.stackProject`).
@MainActor
final class ProjectsListCoordinator: ObservableObject {

    /// The project editor on screen (sheet), if any.
    @Published var editorMode: StackProjectEditorMode?

    func presentCreate() {
        editorMode = .create
    }

    /// An empty group's "Add Project" (or its "New Project"): the new project
    /// lands in `groupId`.
    func presentCreate(inGroup groupId: UUID) {
        editorMode = .createInGroup(groupId)
    }

    func dismissEditor() {
        editorMode = nil
    }

    // MARK: Groups

    /// The name-entry alert on screen (new group, rename), if any.
    @Published var groupNamePrompt: ProjectsListGroupNamePrompt?
    /// The reorder groups sheet.
    @Published var isReorderingGroups = false
    /// The project whose "Move to Group" sheet is on screen, if any.
    @Published var movingRow: ProjectsListRow?

    /// "New Group"; `row`: "New Group…" while moving that project.
    func presentNewGroup(moving row: ProjectsListRow? = nil) {
        groupNamePrompt = .create(moving: row)
    }

    func presentRename(_ group: StackProjectGroup) {
        groupNamePrompt = .rename(group)
    }

    func dismissGroupNamePrompt() {
        groupNamePrompt = nil
    }

    func presentReorderGroups() {
        isReorderingGroups = true
    }

    func dismissReorderGroups() {
        isReorderingGroups = false
    }

    func presentMove(_ row: ProjectsListRow) {
        movingRow = row
    }

    func dismissMove() {
        movingRow = nil
    }

    /// The group whose "Move Existing Project…" sheet is on screen, if any.
    @Published var movingIntoGroup: StackProjectGroup?

    func presentMoveExisting(into group: StackProjectGroup) {
        movingIntoGroup = group
    }

    func dismissMoveExisting() {
        movingIntoGroup = nil
    }
}

/// What the projects list's name-entry alert is for.
enum ProjectsListGroupNamePrompt: Identifiable, Equatable {
    /// A new group; `moving`: the project to move into it once created.
    case create(moving: ProjectsListRow?)
    case rename(StackProjectGroup)

    var id: String {
        switch self {
        case .create(let row):    return "create.\(row?.id.uuidString ?? "")"
        case .rename(let group):  return "rename.\(group.id.uuidString)"
        }
    }

    var prompt: StackNameEntryPrompt {
        switch self {
        case .create:
            return StackNameEntryPrompt(
                title: StackProjectGroupCopy.newGroup,
                placeholder: StackProjectGroupCopy.namePlaceholder,
                fieldIdentifier: "projects.group.nameField",
                confirmIdentifier: "projects.group.saveName"
            )
        case .rename(let group):
            return StackNameEntryPrompt(
                title: StackProjectGroupCopy.renameTitle,
                placeholder: StackProjectGroupCopy.namePlaceholder,
                initialText: group.name,
                fieldIdentifier: "projects.group.nameField",
                confirmIdentifier: "projects.group.saveName"
            )
        }
    }
}
