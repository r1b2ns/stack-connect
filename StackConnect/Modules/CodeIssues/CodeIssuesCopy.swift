import Foundation

/// The user-facing strings of Issues / Work items (plan
/// `code-repositories-and-feed.md`, phase 5): the repository home's row,
/// the list, the detail and the New Issue sheet. Keyed (`code.issues.*`)
/// like `CodeDiscoveryCopy`. Azure DevOps says "work item" where GitHub and
/// GitLab say "issue".
enum CodeIssuesCopy {

    // MARK: Names

    /// "Issues" / "Work items": the home's row and the list's title.
    static func title(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .gitlab:
            return String(localized: "code.issues.title", defaultValue: "Issues",
                          comment: "Repository home: menu row that opens the repository's issues (GitHub, GitLab); also the Issues screen's title.")
        case .azureDevOps:
            return String(localized: "code.issues.title.azure", defaultValue: "Work Items",
                          comment: "Repository home, Azure DevOps: menu row that opens the project's work items; also the Work Items screen's title. \"Work items\" is Azure DevOps' name.")
        }
    }

    /// "New Issue" / "New Work Item": the "+" and the sheet's title.
    static func newTitle(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .gitlab:
            return String(localized: "code.issues.new", defaultValue: "New Issue",
                          comment: "Issues: the + button that creates an issue, and the title of the sheet that creates it.")
        case .azureDevOps:
            return String(localized: "code.issues.new.azure", defaultValue: "New Work Item",
                          comment: "Work Items (Azure DevOps): the + button that creates a work item, and the title of the sheet that creates it.")
        }
    }

    // MARK: List

    static func filter(_ filter: CodeIssueFilter) -> String {
        switch filter {
        case .open:
            return String(localized: "code.issues.filter.open", defaultValue: "Open",
                          comment: "Issues: filter chip of the open issues / work items.")
        case .assignedToMe:
            return String(localized: "code.issues.filter.assigned", defaultValue: "Assigned to Me",
                          comment: "Issues: filter chip of the open issues / work items assigned to the token's user.")
        case .mine:
            return String(localized: "code.issues.filter.mine", defaultValue: "Mine",
                          comment: "Issues: filter chip of the open issues / work items the token's user opened.")
        case .closed:
            return String(localized: "code.issues.filter.closed", defaultValue: "Closed",
                          comment: "Issues: filter chip of the closed issues / work items.")
        case .active:
            return String(localized: "code.issues.filter.active", defaultValue: "Active",
                          comment: "Work Items (Azure DevOps): filter chip of the work items in progress (Active, Committed, Doing).")
        case .new:
            return String(localized: "code.issues.filter.new", defaultValue: "New",
                          comment: "Work Items (Azure DevOps): filter chip of the work items not started yet (New, To Do).")
        case .resolved:
            return String(localized: "code.issues.filter.resolved", defaultValue: "Resolved",
                          comment: "Work Items (Azure DevOps): filter chip of the resolved or closed work items.")
        }
    }

    /// "Open · 4" (the count once read).
    static func filterTitle(_ filter: CodeIssueFilter, count: String?) -> String {
        guard let count else { return self.filter(filter) }
        return "\(self.filter(filter)) · \(count)"
    }

    static func empty(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .gitlab:
            return String(localized: "code.issues.empty", defaultValue: "No issues with this filter.",
                          comment: "Issues: the selected filter lists nothing.")
        case .azureDevOps:
            return String(localized: "code.issues.empty.azure", defaultValue: "No work items with this filter.",
                          comment: "Work Items (Azure DevOps): the selected filter lists nothing.")
        }
    }

    /// "0/5 tasks".
    static func tasks(_ progress: CodeTaskProgress) -> String {
        let done = String(progress.completed)
        let total = String(progress.total)
        return String(localized: "code.issues.tasks", defaultValue: "\(done)/\(total) tasks",
                      comment: "Issues: a row's task list progress, after the number, author and time. The placeholders are numbers: tasks done, tasks in all.")
    }

    /// "2 comments".
    static func comments(_ count: Int) -> String {
        String(localized: "code.issues.comments", defaultValue: "\(count) comments",
               comment: "Issues: how many comments a row's issue has, after the number, author and time.")
    }

    /// "Bug 4821": an Azure DevOps work item's type and id.
    static func workItem(type: String, number: Int) -> String {
        let id = String(number)
        return String(localized: "code.issues.workItem", defaultValue: "\(type) \(id)",
                      comment: "Work Items (Azure DevOps): a row's type and id, e.g. Bug 4821. The first placeholder is the work item type (Bug, User Story, Task, Feature) as Azure DevOps names it, the second the id.")
    }

    /// VoiceOver: "Open issue" / "Closed issue".
    static func stateAccessibility(_ state: CodeIssueState) -> String {
        switch state {
        case .open:
            return String(localized: "code.issues.state.open.accessibility", defaultValue: "Open",
                          comment: "Issues, VoiceOver: the row's issue is open.")
        case .closed:
            return String(localized: "code.issues.state.closed.accessibility", defaultValue: "Closed",
                          comment: "Issues, VoiceOver: the row's issue is closed.")
        }
    }

    // MARK: Detail

    /// "Open" / "Closed" badge (Azure DevOps shows its process state).
    static func state(_ state: CodeIssueState) -> String {
        switch state {
        case .open:
            return String(localized: "code.issues.state.open", defaultValue: "Open",
                          comment: "Issue detail: badge of an open issue.")
        case .closed:
            return String(localized: "code.issues.state.closed", defaultValue: "Closed",
                          comment: "Issue detail: badge of a closed issue.")
        }
    }

    static let closedNotPlanned = String(localized: "code.issues.state.notPlanned", defaultValue: "Not Planned",
                                         comment: "Issue detail, GitHub: badge of an issue closed as not planned.")

    /// "2 of 5 tasks".
    static func tasksOf(_ progress: CodeTaskProgress) -> String {
        let done = String(progress.completed)
        let total = String(progress.total)
        return String(localized: "code.issues.tasksOf", defaultValue: "\(done) of \(total) tasks",
                      comment: "Issue detail: how many tasks of the body's task list are checked. The placeholders are numbers: tasks done, tasks in all.")
    }

    static let labels = String(localized: "code.issues.labels", defaultValue: "Labels",
                               comment: "Issue detail and New Issue: the issue's labels (Azure DevOps: tags).")
    static let tags = String(localized: "code.issues.tags", defaultValue: "Tags",
                             comment: "Work item detail (Azure DevOps): the work item's tags. \"Tags\" is Azure DevOps' name.")
    static let assignee = String(localized: "code.issues.assignee", defaultValue: "Assignee",
                                 comment: "Issue detail and New Issue: who the issue is assigned to.")
    static let project = String(localized: "code.issues.project", defaultValue: "Project",
                                comment: "Issue detail: the StackConnect project the repository belongs to.")
    static let area = String(localized: "code.issues.area", defaultValue: "Area",
                             comment: "Work item detail (Azure DevOps): the work item's area path.")
    static let iteration = String(localized: "code.issues.iteration", defaultValue: "Iteration",
                                  comment: "Work item detail (Azure DevOps): the work item's iteration (sprint) path.")
    static let type = String(localized: "code.issues.type", defaultValue: "Type",
                             comment: "Work item detail and New Work Item (Azure DevOps): the work item type (Bug, User Story, Task, Feature).")
    static let none = String(localized: "code.issues.none", defaultValue: "None",
                             comment: "Issue detail: no labels, no assignee or no project.")
    static let noDescription = String(localized: "code.issues.noDescription", defaultValue: "No description.",
                                      comment: "Issue detail: the issue has no body.")

    static func subIssues(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .gitlab:
            return String(localized: "code.issues.subIssues", defaultValue: "Sub-issues",
                          comment: "Issue detail: section of the issues under this one (GitHub sub-issues).")
        case .azureDevOps:
            return String(localized: "code.issues.subIssues.azure", defaultValue: "Child Work Items",
                          comment: "Work item detail (Azure DevOps): section of the work items under this one.")
        }
    }

    static let commentsHeader = String(localized: "code.issues.commentsHeader", defaultValue: "Comments",
                                       comment: "Issue detail: section header of the comments.")
    static let noComments = String(localized: "code.issues.noComments", defaultValue: "No comments yet.",
                                   comment: "Issue detail: the issue has no comment.")
    static let commentPlaceholder = String(localized: "code.issues.commentPlaceholder", defaultValue: "Add a comment",
                                           comment: "Issue detail: placeholder of the comment field.")
    static let send = String(localized: "code.issues.send", defaultValue: "Send",
                             comment: "Issue detail: sends the comment typed.")
    static let commentSent = String(localized: "code.issues.commentSent", defaultValue: "Comment sent",
                                    comment: "Issue detail: toast once a comment was posted.")
    static let someone = String(localized: "code.issues.someone", defaultValue: "Someone",
                                comment: "Issue detail: author of a comment the host names no one for.")

    static let closeCompleted = String(localized: "code.issues.closeCompleted", defaultValue: "Close as Completed",
                                       comment: "Issue detail (GitHub, GitLab): closes the issue as done.")
    static let closeNotPlanned = String(localized: "code.issues.closeNotPlanned", defaultValue: "Close as Not Planned",
                                        comment: "Issue detail (GitHub): closes the issue as won't do.")
    static let closeWorkItem = String(localized: "code.issues.closeWorkItem", defaultValue: "Close Work Item",
                                      comment: "Work item detail (Azure DevOps): moves the work item to its closed state.")

    static func reopen(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .gitlab:
            return String(localized: "code.issues.reopen", defaultValue: "Reopen Issue",
                          comment: "Issue detail: reopens a closed issue.")
        case .azureDevOps:
            return String(localized: "code.issues.reopen.azure", defaultValue: "Reopen Work Item",
                          comment: "Work item detail (Azure DevOps): moves a closed work item back to its new state.")
        }
    }

    static let writeNote = String(localized: "code.issues.writeNote", defaultValue: "Closing, editing and commenting need a token that writes issues.",
                                  comment: "Issue detail: note under the close / reopen button.")

    static let updateFailed = String(localized: "code.issues.updateFailed", defaultValue: "Couldn't Update the Issue",
                                     comment: "Issue detail: title of the alert when a task toggle, close, reopen or comment failed.")

    // MARK: New issue

    static let repository = String(localized: "code.issues.repository", defaultValue: "Repository",
                                   comment: "New Issue: the repository the issue goes to.")
    static let titleField = String(localized: "code.issues.titleField", defaultValue: "Title",
                                   comment: "New Issue: the title field's label.")
    static let titlePlaceholder = String(localized: "code.issues.titlePlaceholder", defaultValue: "Short summary",
                                         comment: "New Issue: placeholder of the title field.")
    static let description = String(localized: "code.issues.description", defaultValue: "Description",
                                     comment: "New Issue: the Markdown body field (VoiceOver label and placeholder).")
    static let write = String(localized: "code.issues.write", defaultValue: "Write",
                              comment: "New Issue: segment that edits the Markdown body.")
    static let preview = String(localized: "code.issues.preview", defaultValue: "Preview",
                                comment: "New Issue: segment that shows the Markdown body rendered.")
    static let nothingToPreview = String(localized: "code.issues.nothingToPreview", defaultValue: "Nothing to preview.",
                                         comment: "New Issue: the preview of an empty body.")
    static let bold = String(localized: "code.issues.bold", defaultValue: "Bold",
                             comment: "New Issue: Markdown toolbar button that adds bold text (VoiceOver).")
    static let code = String(localized: "code.issues.code", defaultValue: "Code",
                             comment: "New Issue: Markdown toolbar button that adds inline code (VoiceOver).")
    static let taskList = String(localized: "code.issues.taskList", defaultValue: "Task List",
                                 comment: "New Issue: Markdown toolbar button that adds a task list item (VoiceOver).")
    /// The text the toolbar inserts.
    static let boldSample = String(localized: "code.issues.boldSample", defaultValue: "bold",
                                   comment: "New Issue: the word the Bold button inserts between ** marks, to be typed over.")
    static let codeSample = String(localized: "code.issues.codeSample", defaultValue: "code",
                                   comment: "New Issue: the word the Code button inserts between ` marks, to be typed over.")
    static let taskSample = String(localized: "code.issues.taskSample", defaultValue: "Task",
                                   comment: "New Issue: the text of the task item the Task List button inserts, to be typed over.")
    static let noOne = String(localized: "code.issues.noOne", defaultValue: "No One",
                              comment: "New Issue: the issue is assigned to nobody.")

    /// "Me (octocat)".
    static func me(_ name: String) -> String {
        String(localized: "code.issues.me", defaultValue: "Me (\(name))",
               comment: "New Issue: assigns the issue to the token's user. The placeholder is their login or name.")
    }

    static let create = String(localized: "code.issues.create", defaultValue: "Create",
                               comment: "New Issue: creates the issue / work item.")
    static let noLabels = String(localized: "code.issues.noLabels", defaultValue: "This repository has no labels.",
                                 comment: "New Issue: the repository defines no label to pick.")

    /// "Issue #118 Created" / "Work Item 4822 Created".
    static func created(_ issue: CodeIssue, host: CodeHostKind) -> String {
        let number = String(issue.number)
        switch host {
        case .github, .gitlab:
            return String(localized: "code.issues.created", defaultValue: "Issue #\(number) Created",
                          comment: "New Issue: title once the issue was created. The placeholder is its number.")
        case .azureDevOps:
            return String(localized: "code.issues.created.azure", defaultValue: "Work Item \(number) Created",
                          comment: "New Work Item (Azure DevOps): title once the work item was created. The placeholder is its id.")
        }
    }

    static func open(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .gitlab:
            return String(localized: "code.issues.openIssue", defaultValue: "Open Issue",
                          comment: "New Issue: opens the issue just created.")
        case .azureDevOps:
            return String(localized: "code.issues.openWorkItem", defaultValue: "Open Work Item",
                          comment: "New Work Item (Azure DevOps): opens the work item just created.")
        }
    }

    static let createFailed = String(localized: "code.issues.createFailed", defaultValue: "Couldn't Create the Issue",
                                     comment: "New Issue: title of the alert when creating failed.")

    // MARK: Read-only token

    static let readOnlyTitle = String(localized: "code.issues.readOnly.title", defaultValue: "This Token Only Reads",
                                      comment: "New Issue: title of the banner shown when the token can't create issues.")

    static func readOnlyBanner(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .gitlab:
            return String(localized: "code.issues.readOnly.banner", defaultValue: "To create issues, the token needs write access to issues. Everything else keeps reading.",
                          comment: "New Issue: banner shown when the token can't create issues.")
        case .azureDevOps:
            return String(localized: "code.issues.readOnly.banner.azure", defaultValue: "To create work items, the token needs write access to work items. Everything else keeps reading.",
                          comment: "New Work Item (Azure DevOps): banner shown when the token can't create work items.")
        }
    }

    static func readOnlyMessage(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.issues.readOnly.github",
                          defaultValue: "To create, edit, close or comment on issues, the token needs the Issues permission with read and write access (classic tokens: the public_repo or repo scope). Reading keeps working without it.",
                          comment: "Issues, GitHub: why writing issues needs a new token. Issues, public_repo and repo are GitHub's permission and scope names.")
        case .gitlab:
            return String(localized: "code.issues.readOnly.gitlab",
                          defaultValue: "To create, edit, close or comment on issues, the token needs the api scope. Reading keeps working without it.",
                          comment: "Issues, GitLab: why writing issues needs a new token. api is GitLab's scope name.")
        case .azureDevOps:
            return String(localized: "code.issues.readOnly.azure",
                          defaultValue: "To create, edit, close or comment on work items, the token needs the Work Items scope with Read & write. Reading keeps working without it.",
                          comment: "Work Items, Azure DevOps: why writing work items needs a new token. Work Items and Read & write are Azure DevOps' scope names.")
        }
    }

    /// The permission's own name, as the host writes it (not translated).
    static func writePermission(_ host: CodeHostKind) -> String {
        switch host {
        case .github:      return "Issues: Read and write"
        case .gitlab:      return "api"
        case .azureDevOps: return "Work Items: Read & write"
        }
    }

    static let updateToken = String(localized: "code.issues.updateToken", defaultValue: "Update Token",
                                    comment: "New Issue: opens the account's token update, from the read-only banner.")
}
