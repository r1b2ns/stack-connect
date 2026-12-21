import Foundation

/// The texts of the projects list's groups (user-made sections).
enum StackProjectGroupCopy {

    /// The section of the projects that are in no group (shown last, only
    /// when there are groups).
    static var noGroup: String {
        String(localized: "projects.groups.noGroup", defaultValue: "No Group",
               comment: "Projects list: header of the section of projects that are in no group; also the choice that takes a project out of its group.")
    }

    /// Toolbar menu item and title of the alert that names a new group.
    static var newGroup: String {
        String(localized: "projects.groups.new", defaultValue: "New Group",
               comment: "Projects list: menu item and alert title that create a group (a user-made section of the projects list).")
    }

    static var newProject: String {
        // The editor sheet's title, already translated.
        String(localized: "New Project", comment: "Projects: title of the sheet that creates a project.")
    }

    /// VoiceOver label of the toolbar's "+" menu.
    static var addMenu: String {
        String(localized: "projects.groups.addMenu", defaultValue: "Add",
               comment: "Projects list: VoiceOver label of the toolbar's + menu (New Project, New Group).")
    }

    static var reorderGroups: String {
        String(localized: "projects.groups.reorder", defaultValue: "Reorder Groups",
               comment: "Projects list: toolbar menu item and sheet title to reorder the groups.")
    }

    /// The group header menu's rename item.
    static var renameEllipsis: String {
        String(localized: "projects.groups.renameEllipsis", defaultValue: "Rename…",
               comment: "Projects list: group header menu item that renames the group.")
    }

    static var renameTitle: String {
        String(localized: "projects.groups.renameTitle", defaultValue: "Rename Group",
               comment: "Projects list: title of the alert that renames a group.")
    }

    /// The group header menu's delete item and the confirmation's button.
    static var deleteGroup: String {
        String(localized: "projects.groups.delete", defaultValue: "Delete Group",
               comment: "Projects list: group header menu item, and button of its confirmation, that deletes a group (its projects stay).")
    }

    static func deleteTitle(_ name: String) -> String {
        String(localized: "projects.groups.delete.title", defaultValue: "Delete “\(name)”?",
               comment: "Projects list: title of the confirmation before deleting a group. The placeholder is its name.")
    }

    static var deleteMessage: String {
        String(localized: "projects.groups.delete.message",
               defaultValue: "Its projects move to No Group. They are not deleted.",
               comment: "Projects list: message of the confirmation before deleting a group.")
    }

    static var namePlaceholder: String {
        String(localized: "projects.groups.name.placeholder", defaultValue: "Group Name",
               comment: "Projects list: placeholder of the name field when creating or renaming a group.")
    }

    /// Placeholder row of a group without projects.
    static var emptyGroup: String {
        String(localized: "projects.groups.empty", defaultValue: "No projects in this group",
               comment: "Projects list: placeholder row of a group that has no project.")
    }

    /// The empty group's button under `emptyGroup`: a new project in the
    /// group, or a menu (New Project, Move Existing Project…).
    static var addProject: String {
        String(localized: "projects.groups.empty.addProject", defaultValue: "Add Project",
               comment: "Projects list: button inside the placeholder of an empty group that adds a project to that group (a new one, or an existing one moved there).")
    }

    /// The empty group's menu item that opens the picker of the projects in
    /// other groups (or in none).
    static var moveExistingProject: String {
        String(localized: "projects.groups.empty.moveExisting", defaultValue: "Move Existing Project…",
               comment: "Projects list: menu item of an empty group's Add Project button that opens a list of the projects in other groups, to move some into this group.")
    }

    /// Title of the sheet that moves existing projects into `name`.
    static func moveIntoTitle(_ name: String) -> String {
        String(localized: "projects.groups.moveInto.title", defaultValue: "Move to “\(name)”",
               comment: "Projects list: title of the sheet listing the projects that can be moved into a group. The placeholder is the group's name.")
    }

    /// Footer of that sheet's list.
    static var moveIntoFooter: String {
        String(localized: "projects.groups.moveInto.footer", defaultValue: "The selected projects leave their current group.",
               comment: "Projects list: footer of the sheet listing the projects that can be moved into a group; explains that selected projects leave their current group.")
    }

    /// Placeholder of that sheet's search field.
    static var searchProjects: String {
        // The projects list's own search prompt, already translated.
        String(localized: "Search projects", comment: "Projects list: placeholder of the search field.")
    }

    /// The row's swipe action and press-and-hold menu item that moves a
    /// project to another group.
    static var move: String {
        String(localized: "projects.groups.move", defaultValue: "Move",
               comment: "Projects list: swipe action and press-and-hold menu item that move a project to another group.")
    }

    /// The move sheet's title.
    static var moveToGroup: String {
        String(localized: "projects.groups.moveTo", defaultValue: "Move to Group",
               comment: "Projects list: title of the sheet listing the groups a project can be moved to.")
    }

    /// VoiceOver label of a group header's "…" menu.
    static var groupOptions: String {
        String(localized: "projects.groups.options", defaultValue: "Group Options",
               comment: "Projects list: VoiceOver label of the … menu in a group's header (Rename, Delete Group).")
    }

    // MARK: Move to Group sheet

    /// Placeholder of the Move to Group sheet's search field.
    static var searchGroups: String {
        String(localized: "projects.groups.search", defaultValue: "Search groups",
               comment: "Projects list, Move to Group sheet: placeholder of the field that searches the groups by name.")
    }

    /// Title of the Move to Group sheet when there is no group yet.
    static var noGroupsTitle: String {
        String(localized: "projects.groups.emptyTitle", defaultValue: "No Groups Yet",
               comment: "Projects list, Move to Group sheet: title of the empty state shown when the user has no group yet.")
    }

    /// What groups are, under `noGroupsTitle`.
    static var noGroupsMessage: String {
        String(localized: "projects.groups.emptyMessage",
               defaultValue: "Groups organize your projects into sections on this list, like a client or a team. Create one and this project moves into it.",
               comment: "Projects list, Move to Group sheet: message of the empty state explaining what groups are (sections of the projects list).")
    }

    /// The empty state's button: names a group, creates it and moves the
    /// project into it.
    static var createGroup: String {
        String(localized: "projects.groups.create", defaultValue: "Create Group",
               comment: "Projects list, Move to Group sheet: empty state button that creates the first group and moves the project into it.")
    }
}
