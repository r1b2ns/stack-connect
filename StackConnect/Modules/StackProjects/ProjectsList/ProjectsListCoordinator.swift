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

    func dismissEditor() {
        editorMode = nil
    }

    // MARK: Groups

    /// The name-entry alert on screen (new group, rename), if any.
    @Published var groupNamePrompt: ProjectsListGroupNamePrompt?
    /// The reorder groups sheet.
    @Published var isReorderingGroups = false
    /// The project whose "Move" dialog is on screen, if any.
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

    /// "New Group…" from the Move dialog (or the row's context menu): asks
    /// for the name once the dialog is gone, since SwiftUI drops an alert
    /// presented while a dialog or menu is still closing.
    func presentNewGroupAfterDismissal(moving row: ProjectsListRow) {
        movingRow = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            self?.presentNewGroup(moving: row)
        }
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
