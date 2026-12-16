import Foundation

/// The user-facing strings of the repository home's actions (plan
/// `code-repositories-and-feed.md`, phase 4): Star, Watch, Fork, Project,
/// the watch note, the fork sheet, the projects sheet and the "This token
/// only reads" message of these writes. Keyed `code.actions.*`,
/// `code.fork.*`, `code.projects.*`.
enum CodeRepositoryActionsCopy {

    // MARK: Action row

    static let star = String(localized: "code.actions.star", defaultValue: "Star",
                             comment: "Repository home: action button that stars the repository on GitHub / GitLab.")
    static let starred = String(localized: "code.actions.starred", defaultValue: "Starred",
                                comment: "Repository home: the Star action button once the user starred the repository (tap unstars).")
    static let watch = String(localized: "code.actions.watch", defaultValue: "Watch",
                              comment: "Repository home: action button that watches the repository (all its notifications) on GitHub / GitLab.")
    static let watching = String(localized: "code.actions.watching", defaultValue: "Watching",
                                 comment: "Repository home: the Watch action button while the user watches the repository (tap stops watching).")
    static let fork = String(localized: "code.actions.fork", defaultValue: "Fork",
                             comment: "Repository home: action button that opens the sheet creating a fork of the repository.")

    /// "Fork · 14".
    static func forkCount(_ count: String) -> String {
        String(localized: "code.actions.forkCount", defaultValue: "Fork · \(count)",
               comment: "Repository home: the Fork action button with how many forks the repository has. The placeholder is a number, e.g. 14 or 1.2K.")
    }

    static let project = String(localized: "code.actions.project", defaultValue: "Project",
                                comment: "Repository home: action button that adds the repository to a StackConnect project. Short: it sits in a row of four buttons.")
    static let inProject = String(localized: "code.actions.inProject", defaultValue: "In Project",
                                  comment: "Repository home: the Project action button once the repository is in a StackConnect project. Short: it sits in a row of four buttons.")

    /// What watching changes, under the action row while watching.
    static func watchNote(_ host: CodeHostKind) -> String {
        switch host {
        case .gitlab:
            return String(localized: "code.actions.watchNote.gitlab",
                          defaultValue: "GitLab’s Watch notification level: you get every notification of the project. The app keeps it under “Watching”.",
                          comment: "Repository home, GitLab: what watching changes, shown under the action buttons while watching. Watch is GitLab's notification level; “Watching” is the repository list's chip.")
        case .github, .azureDevOps:
            return String(localized: "code.actions.watchNote.github",
                          defaultValue: "Watching on GitHub: the repository shows under “Watching” in the account’s list and you get its notifications.",
                          comment: "Repository home, GitHub: what watching changes, shown under the action buttons while watching. “Watching” is the repository list's chip.")
        }
    }

    static let errorTitle = String(localized: "code.actions.error.title", defaultValue: "Couldn’t Do It",
                                   comment: "Repository home: title of the alert when starring, watching or adding to a project failed.")

    // MARK: Read-only token

    /// Why star, watch and fork need another token.
    static func readOnlyMessage(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.actions.readOnly.github",
                          defaultValue: "To star, watch or fork, the token needs the Starring, Watching and Administration permissions with read and write access (classic tokens: the public_repo or repo scope). Browsing keeps working without them.",
                          comment: "Repository home, GitHub: why starring, watching or forking needs a new token. Starring, Watching, Administration, public_repo and repo are GitHub's permission and scope names.")
        case .gitlab:
            return String(localized: "code.actions.readOnly.gitlab",
                          defaultValue: "To star, watch or fork, the token needs the api scope. Browsing keeps working without it.",
                          comment: "Repository home, GitLab: why starring, watching or forking needs a new token. api is GitLab's scope name.")
        case .azureDevOps:
            return String(localized: "code.actions.readOnly.azure",
                          defaultValue: "To fork, the token needs the Code scope with Read, write & manage. Browsing keeps working without it.",
                          comment: "Repository home, Azure DevOps: why forking needs a new token. Code and Read, write & manage are Azure DevOps' scope names.")
        }
    }

    /// The permission's own name, as the host writes it (not translated).
    static func writePermission(_ host: CodeHostKind) -> String {
        switch host {
        case .github:      return "Starring, Watching, Administration: Read and write"
        case .gitlab:      return "api"
        case .azureDevOps: return "Code: Read, write & manage"
        }
    }

    // MARK: Fork sheet

    static let forkTitle = String(localized: "code.fork.title", defaultValue: "Create Fork",
                                  comment: "Fork sheet: title, and its button that creates the fork.")
    static let destination = String(localized: "code.fork.destination", defaultValue: "Destination",
                                    comment: "Fork sheet: section header of where the fork goes (account, organization, group or project).")
    static let forkSection = String(localized: "code.fork.section", defaultValue: "Fork",
                                    comment: "Fork sheet: section header of the fork's name and options.")
    static let name = String(localized: "code.fork.name", defaultValue: "Name",
                             comment: "Fork sheet: the fork's name field.")
    static let defaultBranchOnly = String(localized: "code.fork.defaultBranchOnly", defaultValue: "Default Branch Only",
                                          comment: "Fork sheet: switch that copies only the default branch (GitHub, GitLab).")

    /// "Creates northwind-sandbox/trailhead-ios."
    static func createsPath(_ path: String) -> String {
        String(localized: "code.fork.createsPath", defaultValue: "Creates \(path).",
               comment: "Fork sheet: footer under the name with where the fork will be. The placeholder is the fork's path, e.g. my-org/trailhead-ios.")
    }

    static let needsWrites = String(localized: "code.fork.needsWrites", defaultValue: "Forking needs a token that writes.",
                                    comment: "Fork sheet: note under Create Fork.")
    static let noDestinations = String(localized: "code.fork.noDestinations", defaultValue: "There’s nowhere this token can fork to.",
                                       comment: "Fork sheet: no account, organization, group or project to fork into.")

    /// The note under a destination.
    static func destinationNote(_ destination: CodeForkDestination, host: CodeHostKind) -> String {
        switch destination.kind {
        case .personal where destination.isDisabled:
            return String(localized: "code.fork.note.personal.owner", defaultValue: "Your account · owner of this repository",
                          comment: "Fork sheet, GitHub: the user's own account, which can't take a fork of their own repository.")
        case .personal where host == .gitlab:
            return destination.isSource
                ? String(localized: "code.fork.note.namespace.source", defaultValue: "Your namespace · with another path",
                         comment: "Fork sheet, GitLab: the user's namespace, where the project already is: the fork needs another path.")
                : String(localized: "code.fork.note.namespace", defaultValue: "Your namespace",
                         comment: "Fork sheet, GitLab: the user's own namespace.")
        case .personal:
            return String(localized: "code.fork.note.personal", defaultValue: "Your account",
                          comment: "Fork sheet, GitHub: the user's own account.")
        case .organization where destination.isDisabled:
            return String(localized: "code.fork.note.organization.owner", defaultValue: "Organization · owner of this repository",
                          comment: "Fork sheet, GitHub: the organization that owns the repository, which can't take a fork of it.")
        case .organization:
            return String(localized: "code.fork.note.organization", defaultValue: "Organization",
                          comment: "Fork sheet, GitHub: an organization the fork can go to.")
        case .group where destination.isSource:
            return String(localized: "code.fork.note.group.source", defaultValue: "Group · where the project is",
                          comment: "Fork sheet, GitLab: the group that holds the project: the fork needs another path.")
        case .group:
            return String(localized: "code.fork.note.group", defaultValue: "Group",
                          comment: "Fork sheet, GitLab: a group the fork can go to.")
        case .project where destination.isSource:
            return String(localized: "code.fork.note.project.source", defaultValue: "Project · where the repository is",
                          comment: "Fork sheet, Azure DevOps: the project that holds the repository: the fork needs another name.")
        case .project:
            return String(localized: "code.fork.note.project", defaultValue: "Project",
                          comment: "Fork sheet, Azure DevOps: a project of the organization the fork can go to.")
        }
    }

    /// The footer of the destinations, `nil` when there's nothing to say.
    static func destinationsFooter(_ host: CodeHostKind, hasDisabled: Bool) -> String? {
        switch host {
        case .github:
            guard hasDisabled else { return nil }
            return String(localized: "code.fork.footer.github",
                          defaultValue: "GitHub doesn’t fork a repository into the account or organization that owns it: pick another one.",
                          comment: "Fork sheet, GitHub: why the owner of the repository can't be picked.")
        case .gitlab:
            return String(localized: "code.fork.footer.gitlab",
                          defaultValue: "On GitLab the fork can go to your namespace, with another path when the project is already there, or to a group.",
                          comment: "Fork sheet, GitLab: where a fork can go.")
        case .azureDevOps:
            return String(localized: "code.fork.footer.azure",
                          defaultValue: "On Azure DevOps the fork stays in the same organization: pick the project it goes to.",
                          comment: "Fork sheet, Azure DevOps: a fork stays in the organization.")
        }
    }

    static let creatingTitle = String(localized: "code.fork.creating.title", defaultValue: "Creating Fork…",
                                      comment: "Fork sheet: title while the host creates the fork.")

    /// "GitHub creates the fork in the background…"
    static func creatingMessage(_ host: CodeHostKind) -> String {
        String(localized: "code.fork.creating.message",
               defaultValue: "\(host.displayName) creates the fork in the background. It may take a few seconds.",
               comment: "Fork sheet: while the fork is created. The placeholder is the host, e.g. GitHub, GitLab or Azure DevOps.")
    }

    static let doneTitle = String(localized: "code.fork.done.title", defaultValue: "Fork Created",
                                  comment: "Fork sheet: title once the fork exists.")
    static let openFork = String(localized: "code.fork.open", defaultValue: "Open Fork",
                                 comment: "Fork sheet: button that opens the new fork's repository home.")
    static let failedTitle = String(localized: "code.fork.failed.title", defaultValue: "Couldn’t Create the Fork",
                                    comment: "Fork sheet: title when the host refused or failed to create the fork.")
    static let editFork = String(localized: "code.fork.edit", defaultValue: "Change Name or Destination",
                                 comment: "Fork sheet: button back to the form after the fork failed.")
    static let tryAgain = String(localized: "Try Again")

    // MARK: Projects sheet

    static let projectsTitle = String(localized: "code.projects.title", defaultValue: "Add to Project",
                                      comment: "Repository home: title of the sheet that adds the repository to StackConnect projects.")
    static let projectsFooter = String(localized: "code.projects.footer",
                                       defaultValue: "Projects live only in StackConnect: they group this repository with apps and other repositories.",
                                       comment: "Repository home, Add to Project sheet: footer under the projects.")
    static let noProjects = String(localized: "code.projects.empty", defaultValue: "No projects yet. Create one in Projects.",
                                   comment: "Repository home, Add to Project sheet: the user has no StackConnect project. Projects is the projects screen.")
    static let projectUpdateFailed = String(localized: "code.projects.error", defaultValue: "The project couldn’t be updated. Try again.",
                                            comment: "Repository home, Add to Project sheet: linking or unlinking the repository failed.")
    static let done = String(localized: "Done")
}
