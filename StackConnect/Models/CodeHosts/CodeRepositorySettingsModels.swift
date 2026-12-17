import Foundation

// Repository settings ("Repository Settings" in the repository home's "…"
// menu), normalized across GitHub, GitLab and Azure DevOps. The common part
// (name, description, topics, default branch, visibility, archive) lives on
// `CodeRepositorySettings`; what only one host has hangs off `github`,
// `gitlab` or `azure`. Research: `docs/research/repository-settings-api.md`.

// MARK: - Access

/// Whether the person can change the settings with this token.
enum CodeRepositorySettingsAccess: String, Equatable, Sendable {
    /// Edits are allowed (or the host can't tell before a write: the write
    /// decides).
    case canEdit
    /// The token only reads (GitHub classic token without `repo`, GitLab
    /// without `api`, or a write answered 403 / 401 for the token's scope):
    /// the orange banner with "Update Token", every control locked.
    case readOnlyToken
    /// The person's role can't (GitHub `permissions.admin == false`, GitLab
    /// below Maintainer, Azure DevOps 403): values shown as text with locks.
    case notAdmin
}

/// A permission some settings need on top of the access above, checked up
/// front where the host can tell (Azure DevOps' Git Repositories security
/// namespace). With some of them denied the screen still edits the rest:
/// the rows that need a denied one show their value as text with a lock,
/// and the no-admin banner says what's missing.
enum CodeRepositorySettingsPermission: String, CaseIterable, Hashable, Sendable {
    /// Rename the repository.
    case rename
    /// Branch policies, the repository-wide policies and the default branch.
    case editPolicies = "edit_policies"
    /// Disable / enable the repository.
    case disable
}

// MARK: - Toggles

/// An on / off setting saved by itself. Raw values are analytics values
/// (`setting`), never shown.
enum CodeRepositorySettingFlag: String, CaseIterable, Hashable, Sendable {
    // GitHub: General / Features
    case template
    case issues
    case projects
    case wiki
    /// `has_discussions`: its writability through `PATCH /repos` is
    /// unverified; the answer is checked (`CodeRepositorySettingsError.notApplied`).
    case discussions
    // GitHub: Pull requests
    case autoMerge = "auto_merge"
    case deleteBranchOnMerge = "delete_branch_on_merge"
    case suggestUpdateBranch = "suggest_update_branch"
    // GitHub: Access & security
    case forking
    case webCommitSignoff = "web_commit_signoff"
    case dependabotAlerts = "dependabot_alerts"
    case secretScanning = "secret_scanning"
    case pushProtection = "push_protection"
    // GitLab: Merge requests
    case pipelineMustSucceed = "pipeline_must_succeed"
    case skippedPipelineSucceeds = "skipped_pipeline_succeeds"
    case allThreadsResolved = "all_threads_resolved"
    case removeSourceBranch = "remove_source_branch"
    case autocloseIssues = "autoclose_issues"
    // Azure DevOps: Repository
    case caseEnforcement = "case_enforcement"
}

// MARK: - Settings

/// One repository's settings as the host reports them.
struct CodeRepositorySettings: Equatable, Sendable {
    let host: CodeHostKind
    var name: String
    /// `nil` where the host has none (Azure DevOps).
    var description: String?
    /// GitHub only ("Website").
    var homepage: String?
    /// `nil` where the host has none (Azure DevOps).
    var topics: [String]?
    var defaultBranch: String?
    /// `nil` where the repository has none of its own (Azure DevOps: the
    /// project's).
    var visibility: CodeRepositoryVisibility?
    /// GitHub / GitLab: archived. Azure DevOps: disabled.
    var isArchived: Bool
    /// The person's role as the host names it ("Admin", "Write",
    /// "Maintainer"…), `nil` when unknown (Azure DevOps).
    var roleName: String?
    var access: CodeRepositorySettingsAccess
    /// What the person can't change though `access` allows editing (Azure
    /// DevOps). Empty when everything is allowed or the host couldn't tell
    /// (the write decides, as before).
    var deniedPermissions: Set<CodeRepositorySettingsPermission> = []
    /// Archive / unarchive is allowed (GitLab: Owner only).
    var canArchive: Bool
    /// The toggles this repository has, with their values. A flag that is
    /// missing isn't shown (another host's, a plan the repository lacks, an
    /// answer without it).
    var flags: [CodeRepositorySettingFlag: Bool]

    var github: GitHubRepositorySettings?
    var gitlab: GitLabRepositorySettings?
    var azure: AzureRepositorySettings?

    init(host: CodeHostKind, name: String, description: String? = nil, homepage: String? = nil, topics: [String]? = nil,
         defaultBranch: String? = nil, visibility: CodeRepositoryVisibility? = nil, isArchived: Bool = false,
         roleName: String? = nil, access: CodeRepositorySettingsAccess = .canEdit,
         deniedPermissions: Set<CodeRepositorySettingsPermission> = [], canArchive: Bool = true,
         flags: [CodeRepositorySettingFlag: Bool] = [:], github: GitHubRepositorySettings? = nil,
         gitlab: GitLabRepositorySettings? = nil, azure: AzureRepositorySettings? = nil) {
        self.host = host
        self.name = name
        self.description = description
        self.homepage = homepage
        self.topics = topics
        self.defaultBranch = defaultBranch
        self.visibility = visibility
        self.isArchived = isArchived
        self.roleName = roleName
        self.access = access
        self.deniedPermissions = deniedPermissions
        self.canArchive = canArchive
        self.flags = flags
        self.github = github
        self.gitlab = gitlab
        self.azure = azure
    }

    /// Applies `change` locally (the optimistic update; also how the fake
    /// provider keeps its session state).
    mutating func apply(_ change: CodeRepositorySettingChange) {
        switch change {
        case .name(let value):          name = value
        case .description(let value):   description = value
        case .homepage(let value):      homepage = value
        case .topics(let value):        topics = value
        case .defaultBranch(let value): defaultBranch = value
        case .visibility(let value):    visibility = value
        case .archived(let value):      isArchived = value
        case .flag(let flag, let value): flags[flag] = value
        case .gitHubMerge(let value):   github?.merge = value
        case .gitLabAccess(let feature, let level): gitlab?.features[feature] = level
        case .gitLabMergeMethod(let value): gitlab?.mergeMethod = value
        case .gitLabSquash(let value):  gitlab?.squashOption = value
        }
    }

    /// The value `change` would replace (to restore it after a failure).
    func reverting(_ change: CodeRepositorySettingChange) -> CodeRepositorySettingChange {
        switch change {
        case .name:          return .name(name)
        case .description:   return .description(description ?? "")
        case .homepage:      return .homepage(homepage ?? "")
        case .topics:        return .topics(topics ?? [])
        case .defaultBranch: return .defaultBranch(defaultBranch ?? "")
        case .visibility:    return .visibility(visibility ?? .private)
        case .archived:      return .archived(isArchived)
        case .flag(let flag, _): return .flag(flag, flags[flag] ?? false)
        case .gitHubMerge:   return .gitHubMerge(github?.merge ?? GitHubMergeOptions())
        case .gitLabAccess(let feature, _): return .gitLabAccess(feature, gitlab?.features[feature] ?? .enabled)
        case .gitLabMergeMethod: return .gitLabMergeMethod(gitlab?.mergeMethod ?? .merge)
        case .gitLabSquash:  return .gitLabSquash(gitlab?.squashOption ?? .defaultOff)
        }
    }
}

/// One setting change, saved by itself.
enum CodeRepositorySettingChange: Equatable, Sendable {
    case name(String)
    case description(String)
    case homepage(String)
    /// Replaces the whole list.
    case topics([String])
    case defaultBranch(String)
    case visibility(CodeRepositoryVisibility)
    /// GitHub / GitLab archive, Azure DevOps disable.
    case archived(Bool)
    case flag(CodeRepositorySettingFlag, Bool)
    /// GitHub: the allowed merge methods and commit wording, as one save.
    case gitHubMerge(GitHubMergeOptions)
    case gitLabAccess(GitLabFeature, GitLabAccessLevel)
    case gitLabMergeMethod(GitLabMergeMethod)
    case gitLabSquash(GitLabSquashOption)

    /// Fixed, non-identifying value for analytics (`setting`).
    var analyticsName: String {
        switch self {
        case .name:                      return "name"
        case .description:               return "description"
        case .homepage:                  return "homepage"
        case .topics:                    return "topics"
        case .defaultBranch:             return "default_branch"
        case .visibility:                return "visibility"
        case .archived:                  return "archived"
        case .flag(let flag, _):         return flag.rawValue
        case .gitHubMerge:               return "merge_methods"
        case .gitLabAccess(let feature, _): return "access_\(feature.rawValue)"
        case .gitLabMergeMethod:         return "merge_method"
        case .gitLabSquash:              return "squash_option"
        }
    }

    /// The row the change belongs to (its "Saving…" / "Didn't save" state).
    var rowKey: String { analyticsName }

    /// The up-front permission this change needs, `nil` when none is
    /// checked for it (`CodeRepositorySettings.deniedPermissions`).
    var requiredPermission: CodeRepositorySettingsPermission? {
        switch self {
        case .name:                       return .rename
        case .defaultBranch:              return .editPolicies
        case .flag(.caseEnforcement, _):  return .editPolicies
        case .archived:                   return .disable
        default:                          return nil
        }
    }
}

/// Why a settings write failed, beyond `CodeHostError`.
enum CodeRepositorySettingsError: Error, Equatable, Sendable {
    /// The person's role can't change this (GitLab 403 with the `api`
    /// scope, Azure DevOps 403).
    case notAdmin
    /// GitHub: branch protection on a private repository needs a paid plan.
    case planRequired
    /// The host refused the value (400 / 409 / 422), with its reason.
    case rejected(hostMessage: String?)
    /// The host answered OK but kept the old value (a field it ignores).
    case notApplied

    var category: String {
        switch self {
        case .notAdmin:     return "not_admin"
        case .planRequired: return "plan_required"
        case .rejected:     return "rejected"
        case .notApplied:   return "not_applied"
        }
    }
}

// MARK: - GitHub

struct GitHubRepositorySettings: Equatable, Sendable {
    var merge: GitHubMergeOptions
    /// Owned by an organization: "Allow forking" applies (to its private
    /// repositories).
    var isOrganizationOwned: Bool
    /// Active rulesets, `nil` when unread (shown, never edited).
    var activeRulesets: Int?
    /// The default branch's protection summary, `nil` when unread.
    var defaultBranchProtection: GitHubBranchProtection?
    /// Branch protection / rulesets answered 403 "Upgrade to GitHub Pro or
    /// make this repository public": a private repository on the Free plan.
    /// A plan limit, not a permission: the rest of the screen stays editable.
    var protectionNeedsPaidPlan = false
}

/// The allowed merge methods and the default commit wording.
struct GitHubMergeOptions: Equatable, Sendable {
    var allowMergeCommit = true
    var allowSquashMerge = true
    var allowRebaseMerge = true
    var squashTitle: GitHubSquashTitle = .commitOrPullRequestTitle
    var squashMessage: GitHubSquashMessage = .commitMessages
    var mergeTitle: GitHubMergeTitle = .mergeMessage
    var mergeMessage: GitHubMergeMessage = .pullRequestTitle

    /// GitHub refuses turning all three off.
    var hasAnyMethod: Bool { allowMergeCommit || allowSquashMerge || allowRebaseMerge }

    /// The combinations GitHub accepts: "Commit or PR title" goes with the
    /// commit messages; the default merge message with the PR title; a PR
    /// title merge commit with the PR's body or a blank message.
    func normalized() -> GitHubMergeOptions {
        var copy = self
        if copy.squashTitle == .commitOrPullRequestTitle { copy.squashMessage = .commitMessages }
        switch copy.mergeTitle {
        case .mergeMessage:     copy.mergeMessage = .pullRequestTitle
        case .pullRequestTitle: if copy.mergeMessage == .pullRequestTitle { copy.mergeMessage = .pullRequestBody }
        }
        return copy
    }
}

enum GitHubSquashTitle: String, CaseIterable, Sendable {
    case pullRequestTitle = "PR_TITLE"
    case commitOrPullRequestTitle = "COMMIT_OR_PR_TITLE"
}

enum GitHubSquashMessage: String, CaseIterable, Sendable {
    case pullRequestBody = "PR_BODY"
    case commitMessages = "COMMIT_MESSAGES"
    case blank = "BLANK"
}

enum GitHubMergeTitle: String, CaseIterable, Sendable {
    case pullRequestTitle = "PR_TITLE"
    case mergeMessage = "MERGE_MESSAGE"
}

enum GitHubMergeMessage: String, CaseIterable, Sendable {
    case pullRequestBody = "PR_BODY"
    case pullRequestTitle = "PR_TITLE"
    case blank = "BLANK"
}

/// Classic branch protection (`/branches/{b}/protection`): the options the
/// sheet edits; the push restrictions are kept as read so a save doesn't
/// drop them.
struct GitHubBranchProtection: Equatable, Sendable {
    var branch: String
    var requirePullRequest = true
    /// 0…6.
    var requiredApprovals = 1
    var dismissStaleReviews = false
    var requireCodeOwnerReviews = false
    var requireStatusChecks = false
    var statusChecks: [String] = []
    /// `strict`: the branch must be up to date before merging.
    var requireUpToDate = false
    var requireConversationResolution = false
    var requireLinearHistory = false
    var allowForcePushes = false
    var allowDeletions = false
    var enforceAdmins = false
    /// Who may push (organization repositories), kept as read.
    var restrictions: GitHubPushRestrictions?

    static let approvalRange = 0...6

    init(branch: String) {
        self.branch = branch
    }

    /// "1 approval · checks · conversations resolved".
    var ruleCount: Int {
        [requirePullRequest, requireStatusChecks, requireConversationResolution, requireLinearHistory,
         !allowForcePushes, !allowDeletions, enforceAdmins].filter { $0 }.count
    }
}

struct GitHubPushRestrictions: Equatable, Sendable {
    var users: [String] = []
    var teams: [String] = []
    var apps: [String] = []
}

// MARK: - GitLab

struct GitLabRepositorySettings: Equatable, Sendable {
    var features: [GitLabFeature: GitLabAccessLevel]
    var mergeMethod: GitLabMergeMethod
    var squashOption: GitLabSquashOption
    var protectedBranches: [GitLabProtectedBranch]
    var approvals: GitLabApprovalRules
    /// The person's access level (10 Guest … 50 Owner).
    var accessLevel: Int
}

/// A project feature with a 3-level access (`<feature>_access_level`).
enum GitLabFeature: String, CaseIterable, Hashable, Sendable {
    case issues
    case mergeRequests = "merge_requests"
    case wiki
    /// CI/CD.
    case builds
    case containerRegistry = "container_registry"
    case packageRegistry = "package_registry"

    var field: String { "\(rawValue)_access_level" }
}

/// `disabled`, `private` (members only), `enabled` (everyone with access).
enum GitLabAccessLevel: String, CaseIterable, Sendable {
    case enabled
    case `private`
    case disabled
}

enum GitLabMergeMethod: String, CaseIterable, Sendable {
    case merge
    case rebaseMerge = "rebase_merge"
    case fastForward = "ff"
}

enum GitLabSquashOption: String, CaseIterable, Sendable {
    case never
    /// "Allow" (off by default).
    case defaultOff = "default_off"
    /// "Encourage" (on by default).
    case defaultOn = "default_on"
    case always
}

/// Approval rules: a Premium / Ultimate feature.
enum GitLabApprovalRules: Equatable, Sendable {
    /// The API refused (Free tier): shown locked as Premium.
    case premiumOnly
    case available(rules: Int)
}

/// GitLab role levels a protected branch takes.
enum GitLabBranchAccessLevel: Int, CaseIterable, Sendable {
    case noOne = 0
    case developers = 30
    case maintainers = 40
    /// Shown, never offered (instance admins).
    case admins = 60

    static let offered: [GitLabBranchAccessLevel] = [.noOne, .developers, .maintainers]
}

struct GitLabProtectedBranch: Equatable, Identifiable, Sendable {
    /// The name or wildcard (`release/*`).
    var name: String
    var pushAccess: GitLabBranchAccessLevel = .maintainers
    var mergeAccess: GitLabBranchAccessLevel = .maintainers
    var allowForcePush = false

    var id: String { name }
}

/// GitLab's role levels.
enum GitLabRole {
    static let developer = 30
    static let maintainer = 40
    static let owner = 50

    static func name(_ level: Int) -> String {
        switch level {
        case 50...: return "Owner"
        case 40..<50: return "Maintainer"
        case 30..<40: return "Developer"
        case 20..<30: return "Reporter"
        case 15..<20: return "Planner"
        default:      return "Guest"
        }
    }
}

// MARK: - Azure DevOps

struct AzureRepositorySettings: Equatable, Sendable {
    /// Every policy configuration scoped to the repository (any branch, or
    /// repository-wide).
    var policies: [AzurePolicyConfiguration]
    /// "Maximum file size" (bytes), `nil` without the policy.
    var maximumFileSize: Int?

    /// The branches (`refs/heads/…` stripped) that have policies.
    var branchesWithPolicies: [String] {
        var seen: [String] = []
        for policy in policies {
            for branch in policy.branches where !seen.contains(branch) { seen.append(branch) }
        }
        return seen
    }
}

/// Azure DevOps policy types (GUIDs from `GET _apis/policy/types`).
enum AzurePolicyType {
    static let minimumReviewers = "fa4e907d-c16b-4a4c-9dfa-4906e5d171dd"
    static let workItemLinking = "40e92b44-2fe1-4dd6-b3d8-74a9c21d0c6e"
    /// "Comment requirements". *(unverified GUID)*
    static let commentRequirements = "c6a1889d-b943-4856-b76f-9e46bb6b0df2"
    static let mergeStrategy = "fa4e907d-c16b-4a4c-9dfa-4916e5d171ab"
    static let build = "0609b952-1397-4640-95ec-e00a01b2c241"
    /// "Git repository settings" (`enforceConsistentCase`). *(unverified GUID)*
    static let repositorySettings = "7ed39669-655c-494e-b4a0-a08b4da0fcce"
    /// "File size restriction" (`maximumGitBlobSizeInBytes`). *(unverified GUID)*
    static let fileSize = "2e26e725-8201-4edd-8bf5-978563c34a80"
}

/// One policy configuration, with its settings kept whole so an update
/// sends back what it didn't change.
struct AzurePolicyConfiguration: Equatable, Sendable {
    var id: Int
    var typeId: String
    var typeName: String?
    var isEnabled: Bool
    var isBlocking: Bool
    var settings: CodeHostJSON

    /// The exact branches it applies to (`refs/heads/` stripped); empty for a
    /// repository-wide policy.
    var branches: [String] {
        guard case .array(let scopes)? = settings["scope"] else { return [] }
        return scopes.compactMap { scope -> String? in
            guard case .string(let ref)? = scope["refName"] else { return nil }
            return ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
        }
    }

    func applies(to branch: String) -> Bool { branches.contains(branch) }
}

/// The policies of one branch, as the sheet edits them.
struct AzureBranchPolicies: Equatable, Sendable {
    var branch: String
    var requireMinimumReviewers = false
    var minimumReviewers = 2
    var creatorVoteCounts = false
    var resetOnSourcePush = false
    var requireLinkedWorkItems = false
    var requireCommentResolution = false
    var limitMergeTypes = false
    var allowNoFastForward = true
    var allowSquash = true
    var allowRebase = true
    var allowRebaseMerge = true
    var builds: [AzureBuildPolicy] = []

    static let reviewerRange = 1...10

    init(branch: String) {
        self.branch = branch
    }

    /// Reads the branch's policies out of `configurations`.
    init(branch: String, configurations: [AzurePolicyConfiguration]) {
        self.init(branch: branch)
        let mine = configurations.filter { $0.applies(to: branch) }
        if let reviewers = mine.first(where: { $0.typeId == AzurePolicyType.minimumReviewers }), reviewers.isEnabled {
            requireMinimumReviewers = true
            minimumReviewers = reviewers.settings["minimumApproverCount"]?.intValue ?? minimumReviewers
            creatorVoteCounts = reviewers.settings["creatorVoteCounts"]?.boolValue ?? false
            resetOnSourcePush = reviewers.settings["resetOnSourcePush"]?.boolValue ?? false
        }
        requireLinkedWorkItems = mine.contains { $0.typeId == AzurePolicyType.workItemLinking && $0.isEnabled }
        requireCommentResolution = mine.contains { $0.typeId == AzurePolicyType.commentRequirements && $0.isEnabled }
        if let merge = mine.first(where: { $0.typeId == AzurePolicyType.mergeStrategy }), merge.isEnabled {
            limitMergeTypes = true
            allowNoFastForward = merge.settings["allowNoFastForward"]?.boolValue ?? false
            allowSquash = merge.settings["allowSquash"]?.boolValue ?? false
            allowRebase = merge.settings["allowRebase"]?.boolValue ?? false
            allowRebaseMerge = merge.settings["allowRebaseMerge"]?.boolValue ?? false
        }
        builds = mine.filter { $0.typeId == AzurePolicyType.build }.map { config in
            AzureBuildPolicy(id: config.id, displayName: config.settings["displayName"]?.stringValue,
                             isEnabled: config.isEnabled, isBlocking: config.isBlocking,
                             validDuration: config.settings["validDuration"]?.doubleValue)
        }
    }

    /// At least one merge type stays allowed when merge types are limited.
    var hasAnyMergeType: Bool { allowNoFastForward || allowSquash || allowRebase || allowRebaseMerge }
}

/// A build validation policy: shown, and turned on / off or made
/// optional; the pipeline itself is picked on the web.
struct AzureBuildPolicy: Equatable, Identifiable, Sendable {
    var id: Int
    var displayName: String?
    var isEnabled: Bool
    var isBlocking: Bool
    /// Minutes the build stays valid (0: never expires).
    var validDuration: Double?
}

// MARK: - Branch rules

/// The rules of one branch, per host: what the protection sheets edit.
enum CodeBranchRules: Equatable, Sendable {
    case github(GitHubBranchProtection)
    case gitlab(GitLabProtectedBranch)
    case azure(AzureBranchPolicies)

    var branch: String {
        switch self {
        case .github(let value): return value.branch
        case .gitlab(let value): return value.name
        case .azure(let value):  return value.branch
        }
    }
}

// MARK: - JSON

/// Any JSON value, to keep a host's object whole across a read and a write.
enum CodeHostJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([CodeHostJSON])
    case object([String: CodeHostJSON])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([CodeHostJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: CodeHostJSON].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:              try container.encodeNil()
        case .bool(let value):   try container.encode(value)
        case .number(let value):
            if value.rounded() == value, abs(value) < 1e15 {
                try container.encode(Int64(value))
            } else {
                try container.encode(value)
            }
        case .string(let value): try container.encode(value)
        case .array(let value):  try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    subscript(key: String) -> CodeHostJSON? {
        get {
            guard case .object(let object) = self else { return nil }
            return object[key]
        }
        set {
            guard case .object(var object) = self else { return }
            object[key] = newValue
            self = .object(object)
        }
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var doubleValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    var intValue: Int? { doubleValue.map { Int($0) } }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}
