import Foundation

// MARK: - Permission kind

/// A permission a code host refused for lack of a role or setting that only a
/// manager or admin of the repository can grant. Shared from the error as a
/// ready-to-send request (`PermissionRequestMessage`).
///
/// Token scopes are not here: the person fixes their own token (the
/// "This Token Only Reads" sheet), there is nobody to ask.
enum CodeHostPermissionKind: String, CaseIterable, Sendable {
    /// Create the webhook / service hooks that feed live CI runs and alerts
    /// (Settings › Push).
    case manageWebhooks = "manage_webhooks"
    /// Approve or reject a deployment waiting for approval (push action, Live
    /// Activity).
    case approveDeployments = "approve_deployments"
    /// Re-run, cancel or run CI (code browsing).
    case runPipelines = "run_pipelines"
    /// Comment on and review pull requests (code browsing).
    case reviewPullRequests = "review_pull_requests"
    /// Merge / complete pull requests (code browsing).
    case mergePullRequests = "merge_pull_requests"
}

// MARK: - Request

/// What to ask for, and where: the permission, the host and the repository
/// (by its full path, as the host names it). Holds display values only —
/// never a token, an account id, a device detail or a StackConnect URL.
struct CodeHostPermissionRequest: Hashable, Sendable {

    let kind: CodeHostPermissionKind
    let host: CodeHostKind
    /// "owner/name" (GitHub), "group/subgroup/name" (GitLab),
    /// "organization/project/repository" (Azure DevOps).
    let repositoryPath: String
    /// The deployment environment (or Azure DevOps stage), when known.
    var environment: String?

    init(kind: CodeHostPermissionKind, host: CodeHostKind, repositoryPath: String, environment: String? = nil) {
        self.kind = kind
        self.host = host
        self.repositoryPath = repositoryPath
        self.environment = environment.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    init(kind: CodeHostPermissionKind, repository: CodeRepository, environment: String? = nil) {
        self.init(kind: kind, host: repository.host, repositoryPath: repository.fullPath, environment: environment)
    }

    /// From a repository id ("github:owner/name"); `nil` when it names no
    /// known host or no path.
    init?(kind: CodeHostPermissionKind, repositoryId: String, environment: String? = nil) {
        guard let separator = repositoryId.firstIndex(of: ":"),
              let host = CodeHostKind(rawValue: String(repositoryId[..<separator])) else { return nil }
        let path = String(repositoryId[repositoryId.index(after: separator)...])
        guard !path.isEmpty else { return nil }
        self.init(kind: kind, host: host, repositoryPath: path, environment: environment)
    }

    private var components: [String] {
        repositoryPath.split(separator: "/").map(String.init)
    }

    /// The repository's own name (the last path component).
    var repositoryName: String { components.last ?? repositoryPath }

    /// GitHub: the owner. GitLab: the group path. Azure DevOps: the
    /// organization. `nil` when the path has no namespace.
    var namespace: String? {
        let parts = components
        guard parts.count > 1 else { return nil }
        switch host {
        case .azureDevOps:
            return parts.first
        case .github, .gitlab:
            return parts.dropLast().joined(separator: "/")
        }
    }

    /// Azure DevOps: the project ("organization/project/repository").
    var project: String? {
        let parts = components
        guard host == .azureDevOps, parts.count >= 3 else { return nil }
        return parts[1]
    }

    // MARK: - Userinfo (local notifications)

    private enum Key {
        static let kind = "kind"
        static let host = "host"
        static let repository = "repository"
        static let environment = "environment"
    }

    /// For a local notification's `userInfo`: display values only.
    var userInfo: [String: String] {
        var info = [Key.kind: kind.rawValue, Key.host: host.rawValue, Key.repository: repositoryPath]
        if let environment { info[Key.environment] = environment }
        return info
    }

    init?(userInfo: [String: Any]) {
        guard let kind = (userInfo[Key.kind] as? String).flatMap(CodeHostPermissionKind.init(rawValue:)),
              let host = (userInfo[Key.host] as? String).flatMap(CodeHostKind.init(rawValue:)),
              let path = userInfo[Key.repository] as? String, !path.isEmpty else { return nil }
        self.init(kind: kind, host: host, repositoryPath: path, environment: userInfo[Key.environment] as? String)
    }
}

// MARK: - Message

/// The plain-text message asking a manager or admin to grant a permission,
/// shared through the system share sheet (Mail, Messages, Slack, Teams, …).
///
/// The single place where that text lives. Pure value type built only from a
/// `CodeHostPermissionRequest`: it can never pick up a token, credentials,
/// device details or StackConnect infrastructure, and it never explains how
/// StackConnect signs in.
struct PermissionRequestMessage: Equatable, Sendable {

    /// StackConnect on the App Store.
    static let appStoreLink = "https://apps.apple.com/app/id6761390987"

    let text: String
    /// Subject line for activities that support one (e.g. Mail).
    let subject: String

    static func make(_ request: CodeHostPermissionRequest) -> PermissionRequestMessage {
        let hostName = request.host.displayName

        var contextLines: [String] = []
        switch request.host {
        case .github:
            if let owner = request.namespace {
                contextLines.append(String(localized: "Owner: \(owner)", comment: "Permission request message line. Argument: the GitHub owner (organization or user) of the repository."))
            }
        case .gitlab:
            if let group = request.namespace {
                contextLines.append(String(localized: "Group: \(group)", comment: "Permission request message line. Argument: the GitLab group path of the project."))
            }
        case .azureDevOps:
            if let organization = request.namespace {
                contextLines.append(String(localized: "Organization: \(organization)", comment: "Permission request message line. Argument: the Azure DevOps organization."))
            }
            if let project = request.project {
                contextLines.append(String(localized: "Project: \(project)", comment: "Permission request message line. Argument: the Azure DevOps project."))
            }
        }
        contextLines.append(String(localized: "Repository: \(request.repositoryName)", comment: "Permission request message line. Argument: the repository's name."))
        if let environment = request.environment {
            contextLines.append(String(localized: "Environment: \(environment)", comment: "Permission request message line. Argument: the deployment environment (or Azure DevOps stage) name."))
        }

        let sections = [
            String(localized: "Hi, could you grant me a permission in \(hostName)?",
                   comment: "First line of the message asking a manager or admin to grant a permission. Argument: GitHub, GitLab or Azure DevOps."),
            contextLines.joined(separator: "\n"),
            [
                String(localized: "What I need: \(need(request.kind, host: request.host))",
                       comment: "Permission request message line. Argument: the permission or role, and what it is for (a full sentence)."),
                String(localized: "Where to set it: \(location(request.kind, host: request.host))",
                       comment: "Permission request message line. Argument: where in the host's settings an admin grants it.")
            ].joined(separator: "\n"),
            String(localized: "Why: to follow CI runs and get alerts on my phone with StackConnect.",
                   comment: "Permission request message line: why the permission is asked for."),
            String(localized: "Download StackConnect: \(appStoreLink)",
                   comment: "Permission request message line. Argument: StackConnect's App Store link."),
            String(localized: "Thanks!", comment: "Last line of the message asking a manager or admin to grant a permission.")
        ]

        return PermissionRequestMessage(
            text: sections.joined(separator: "\n\n"),
            subject: String(localized: "Permission request: \(request.repositoryPath)",
                            comment: "Subject line (e.g. for Mail) of the message asking an admin to grant a permission. Argument: the repository's full path, e.g. acme/web.")
        )
    }

    // MARK: - Templates

    /// The permission (as the host names it) and what it is for.
    static func need(_ kind: CodeHostPermissionKind, host: CodeHostKind) -> String {
        switch (host, kind) {
        case (.github, .manageWebhooks):
            return String(localized: "The Admin role on this repository, so I can manage its webhooks.",
                          comment: "Permission request, GitHub webhooks. 'Admin' is GitHub's role name.")
        case (.github, .approveDeployments):
            return String(localized: "To be a required reviewer of this deployment environment, so I can approve deployments.",
                          comment: "Permission request, GitHub deployment approvals. 'Required reviewer' is GitHub's setting name.")
        case (.github, .runPipelines):
            return String(localized: "The Write role on this repository, so I can re-run, cancel and run workflows.",
                          comment: "Permission request, GitHub Actions writes. 'Write' is GitHub's role name.")
        case (.github, .reviewPullRequests):
            return String(localized: "The Write role on this repository, so I can comment on and review pull requests.",
                          comment: "Permission request, GitHub pull request reviews. 'Write' is GitHub's role name.")
        case (.github, .mergePullRequests):
            return String(localized: "The Write role on this repository, and to be allowed to merge by its branch protection rules, so I can merge pull requests.",
                          comment: "Permission request, GitHub merges. 'Write' is GitHub's role name.")
        case (.gitlab, .manageWebhooks):
            return String(localized: "The Maintainer role in this project, so I can manage its webhooks.",
                          comment: "Permission request, GitLab webhooks. 'Maintainer' is GitLab's role name.")
        case (.gitlab, .approveDeployments):
            return String(localized: "To be an approver in the approval rules of this protected environment, so I can approve deployments.",
                          comment: "Permission request, GitLab deployment approvals. 'Approval rules' and 'protected environment' are GitLab's names.")
        case (.gitlab, .runPipelines):
            return String(localized: "The Developer role in this project, so I can retry, cancel and run pipelines.",
                          comment: "Permission request, GitLab pipeline writes. 'Developer' is GitLab's role name.")
        case (.gitlab, .reviewPullRequests):
            return String(localized: "The Developer role in this project, so I can comment on and approve merge requests.",
                          comment: "Permission request, GitLab merge request reviews. 'Developer' is GitLab's role name.")
        case (.gitlab, .mergePullRequests):
            return String(localized: "The Developer or Maintainer role in this project, as the protected branch's Allowed to merge setting requires, so I can merge merge requests.",
                          comment: "Permission request, GitLab merges. 'Developer', 'Maintainer' and 'Allowed to merge' are GitLab's names.")
        case (.azureDevOps, .manageWebhooks):
            return String(localized: "The View subscriptions, Edit subscriptions and Delete subscriptions permissions for service hooks in this project, or membership in Project Administrators, so I can create and remove service hooks.",
                          comment: "Permission request, Azure DevOps service hooks. 'View subscriptions', 'Edit subscriptions', 'Delete subscriptions' and 'Project Administrators' are Azure DevOps names.")
        case (.azureDevOps, .approveDeployments):
            return String(localized: "To be an approver in the approvals of this environment or stage, so I can approve pipeline runs.",
                          comment: "Permission request, Azure DevOps pipeline approvals.")
        case (.azureDevOps, .runPipelines):
            return String(localized: "The Queue builds and Stop builds permissions on this pipeline, so I can re-run, cancel and run it.",
                          comment: "Permission request, Azure DevOps pipeline writes. 'Queue builds' and 'Stop builds' are Azure DevOps permission names.")
        case (.azureDevOps, .reviewPullRequests):
            return String(localized: "The Contribute to pull requests permission on this repository, so I can comment on and review pull requests.",
                          comment: "Permission request, Azure DevOps pull request reviews. 'Contribute to pull requests' is an Azure DevOps permission name.")
        case (.azureDevOps, .mergePullRequests):
            return String(localized: "The Contribute and Contribute to pull requests permissions on this repository, so I can complete pull requests.",
                          comment: "Permission request, Azure DevOps pull request completion. 'Contribute' and 'Contribute to pull requests' are Azure DevOps permission names.")
        }
    }

    /// Where a manager or admin grants it, in the host's own menus.
    static func location(_ kind: CodeHostPermissionKind, host: CodeHostKind) -> String {
        switch (host, kind) {
        case (.github, .approveDeployments):
            return String(localized: "the repository's Settings › Environments › the environment › Required reviewers.",
                          comment: "Permission request, GitHub: where deployment reviewers are set. GitHub menu names: keep them as GitHub shows them.")
        case (.github, .mergePullRequests):
            return String(localized: "the repository's Settings › Collaborators and teams, and its branch rules in Settings › Branches.",
                          comment: "Permission request, GitHub: where roles and branch protection are set. GitHub menu names.")
        case (.github, _):
            return String(localized: "the repository's Settings › Collaborators and teams.",
                          comment: "Permission request, GitHub: where repository roles are set. GitHub menu names.")
        case (.gitlab, .approveDeployments):
            return String(localized: "the project's Settings › CI/CD › Protected environments.",
                          comment: "Permission request, GitLab: where deployment approval rules are set. GitLab menu names.")
        case (.gitlab, .mergePullRequests):
            return String(localized: "the project's Manage › Members, and Settings › Repository › Protected branches.",
                          comment: "Permission request, GitLab: where roles and protected branches are set. GitLab menu names.")
        case (.gitlab, _):
            return String(localized: "the project's Manage › Members.",
                          comment: "Permission request, GitLab: where project roles are set. GitLab menu names.")
        case (.azureDevOps, .manageWebhooks):
            return String(localized: "Project Settings › Service hooks › Security, or Project Settings › Permissions.",
                          comment: "Permission request, Azure DevOps: where service hook permissions are set. Azure DevOps menu names.")
        case (.azureDevOps, .approveDeployments):
            return String(localized: "Pipelines › Environments › the environment › Approvals and checks, or the stage's pre-deployment approvals.",
                          comment: "Permission request, Azure DevOps: where pipeline approvers are set. Azure DevOps menu names.")
        case (.azureDevOps, .runPipelines):
            return String(localized: "Pipelines › the pipeline › More actions › Manage security.",
                          comment: "Permission request, Azure DevOps: where pipeline permissions are set. Azure DevOps menu names.")
        case (.azureDevOps, .reviewPullRequests), (.azureDevOps, .mergePullRequests):
            return String(localized: "Project Settings › Repositories › the repository › Security.",
                          comment: "Permission request, Azure DevOps: where repository permissions are set. Azure DevOps menu names.")
        }
    }
}
