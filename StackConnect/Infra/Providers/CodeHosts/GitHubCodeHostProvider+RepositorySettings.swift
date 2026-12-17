import Foundation

/// GitHub REST v3 repository settings.
///
/// - Read: `GET /repos/{r}` (settings, `permissions`, `security_and_analysis`
///   for admins; `X-OAuth-Scopes` tells a classic token's scopes),
///   `GET /vulnerability-alerts` (204 on, 404 off), `GET /rulesets` (active
///   ones counted) and the default branch's protection.
/// - Write: `PATCH /repos/{r}` (name, description, homepage, default branch,
///   visibility, archived, features, merge options, security toggles; the
///   answer is checked, as GitHub ignores fields it doesn't take),
///   `PUT /topics` `{names}`, `PUT / DELETE /vulnerability-alerts`.
/// - Branch protection: `GET / PUT / DELETE /branches/{b}/protection`
///   (classic). A private repository on the Free plan answers 403 "Upgrade
///   to GitHub Pro" → `.planRequired`.
///
/// Permissions: fine-grained "Administration: Read and write" (classic
/// `repo` / `public_repo`) and the admin role. A 403 is `.missingScope` (the
/// token), except an archived repository's (`.rejected`) and a plan's.
extension GitHubCodeHostProvider: CodeRepositorySettingsManaging {

    func repositorySettings(of repository: CodeRepository) async throws -> CodeRepositorySettings {
        let (data, response) = try await client.get(try url("/repos/\(repository.fullPath)"))
        let wire = try CodeHostHTTPClient.decode(GitHubRepositorySettingsWire.self, from: data)
        var settings = Self.map(wire, scopesHeader: response.value(forHTTPHeaderField: "X-OAuth-Scopes"))
        guard wire.permissions?.admin == true else { return settings }
        if let alerts = try? await dependabotAlertsEnabled(repository) {
            settings.flags[.dependabotAlerts] = alerts
        }
        // A plan limit (403 "Upgrade to GitHub Pro…") on either read only marks
        // the protection section: never the screen's access.
        do {
            settings.github?.activeRulesets = try await activeRulesetCount(repository)
        } catch CodeRepositorySettingsError.planRequired {
            settings.github?.protectionNeedsPaidPlan = true
        } catch {
            settings.github?.activeRulesets = nil
        }
        if let branch = settings.defaultBranch, !wire.archived.orFalse {
            do {
                if case .github(let protection)? = try await branchRules(for: branch, in: repository) {
                    settings.github?.defaultBranchProtection = protection
                }
            } catch CodeRepositorySettingsError.planRequired {
                settings.github?.protectionNeedsPaidPlan = true
            } catch {
                // Unread: shown as not protected, the sheet reads it again.
            }
        }
        return settings
    }

    func apply(_ change: CodeRepositorySettingChange, to repository: CodeRepository) async throws {
        let base = "/repos/\(repository.fullPath)"
        switch change {
        case .topics(let names):
            _ = try await client.settingsWrite(.put, try url("\(base)/topics"), json: GitHubTopicsBody(names: names),
                                               classify: Self.classifySettingsRefusal)
        case .flag(.dependabotAlerts, let isOn):
            _ = try await client.settingsWrite(isOn ? .put : .delete, try url("\(base)/vulnerability-alerts"), body: nil,
                                               classify: Self.classifySettingsRefusal)
        default:
            guard let fields = Self.patchFields(for: change) else { throw CodeHostError.actionRejected }
            let data = try await client.settingsWrite(.patch, try url(base), json: CodeHostJSON.object(fields),
                                                      classify: Self.classifySettingsRefusal)
            if let answer = try? CodeHostHTTPClient.decode(GitHubRepositorySettingsWire.self, from: data) {
                try Self.check(change, appliedIn: answer)
            }
        }
    }

    func branchRules(for branch: String, in repository: CodeRepository) async throws -> CodeBranchRules? {
        guard let data = try await client.settingsRead(try protectionURL(branch, in: repository),
                                                       classify: Self.classifySettingsRefusal) else { return nil }
        let wire = try CodeHostHTTPClient.decode(GitHubBranchProtectionWire.self, from: data)
        return .github(Self.map(wire, branch: branch))
    }

    func saveBranchRules(_ rules: CodeBranchRules, in repository: CodeRepository) async throws -> CodeBranchRules {
        guard case .github(let protection) = rules else { throw CodeHostError.actionRejected }
        let data = try await client.settingsWrite(.put, try protectionURL(protection.branch, in: repository),
                                                  json: Self.protectionBody(protection), classify: Self.classifySettingsRefusal)
        guard let wire = try? CodeHostHTTPClient.decode(GitHubBranchProtectionWire.self, from: data) else { return rules }
        return .github(Self.map(wire, branch: protection.branch))
    }

    func removeBranchRules(for branch: String, in repository: CodeRepository) async throws {
        _ = try await client.settingsWrite(.delete, try protectionURL(branch, in: repository), body: nil,
                                           classify: Self.classifySettingsRefusal)
    }

    // MARK: - Reads

    private func dependabotAlertsEnabled(_ repository: CodeRepository) async throws -> Bool {
        try await client.settingsRead(try url("/repos/\(repository.fullPath)/vulnerability-alerts")) != nil
    }

    private func activeRulesetCount(_ repository: CodeRepository) async throws -> Int? {
        guard let data = try await client.settingsRead(try url("/repos/\(repository.fullPath)/rulesets", query: [("per_page", "100")]),
                                                       classify: Self.classifySettingsRefusal)
        else { return 0 }
        let rulesets = try CodeHostHTTPClient.decode([GitHubRulesetWire].self, from: data)
        return rulesets.filter { $0.enforcement == "active" }.count
    }

    private func protectionURL(_ branch: String, in repository: CodeRepository) throws -> URL {
        try url("/repos/\(repository.fullPath)/branches/\(CodeHostHTTPClient.segment(branch))/protection")
    }

    // MARK: - Mapping

    static func map(_ wire: GitHubRepositorySettingsWire, scopesHeader: String?) -> CodeRepositorySettings {
        let permissions = wire.permissions
        let access: CodeRepositorySettingsAccess
        if permissions?.admin == false {
            access = .notAdmin
        } else if let scopesHeader, !Self.scopesAllowSettings(scopesHeader, isPublic: wire.visibility == "public") {
            access = .readOnlyToken
        } else {
            access = .canEdit
        }
        var flags: [CodeRepositorySettingFlag: Bool] = [:]
        flags[.template] = wire.isTemplate
        flags[.issues] = wire.hasIssues
        flags[.projects] = wire.hasProjects
        flags[.wiki] = wire.hasWiki
        flags[.discussions] = wire.hasDiscussions
        flags[.autoMerge] = wire.allowAutoMerge
        flags[.deleteBranchOnMerge] = wire.deleteBranchOnMerge
        flags[.suggestUpdateBranch] = wire.allowUpdateBranch
        flags[.webCommitSignoff] = wire.webCommitSignoffRequired
        let isOrganization = wire.owner?.type == "Organization"
        if isOrganization, wire.visibility != "public" {
            flags[.forking] = wire.allowForking
        }
        if let security = wire.securityAndAnalysis {
            flags[.secretScanning] = security.secretScanning.map { $0.status == "enabled" }
            flags[.pushProtection] = security.secretScanningPushProtection.map { $0.status == "enabled" }
        }
        let merge = GitHubMergeOptions(
            allowMergeCommit: wire.allowMergeCommit ?? true,
            allowSquashMerge: wire.allowSquashMerge ?? true,
            allowRebaseMerge: wire.allowRebaseMerge ?? true,
            squashTitle: wire.squashMergeCommitTitle.flatMap(GitHubSquashTitle.init(rawValue:)) ?? .commitOrPullRequestTitle,
            squashMessage: wire.squashMergeCommitMessage.flatMap(GitHubSquashMessage.init(rawValue:)) ?? .commitMessages,
            mergeTitle: wire.mergeCommitTitle.flatMap(GitHubMergeTitle.init(rawValue:)) ?? .mergeMessage,
            mergeMessage: wire.mergeCommitMessage.flatMap(GitHubMergeMessage.init(rawValue:)) ?? .pullRequestTitle
        )
        return CodeRepositorySettings(
            host: .github,
            name: wire.name,
            description: wire.description ?? "",
            homepage: wire.homepage ?? "",
            topics: wire.topics ?? [],
            defaultBranch: wire.defaultBranch,
            visibility: visibility(wire),
            isArchived: wire.archived.orFalse,
            roleName: roleName(permissions),
            access: access,
            canArchive: true,
            flags: flags,
            github: GitHubRepositorySettings(merge: merge, isOrganizationOwned: isOrganization, activeRulesets: nil,
                                             defaultBranchProtection: nil)
        )
    }

    /// A classic token's scopes allow settings writes (`repo`, or
    /// `public_repo` on a public repository). Fine-grained tokens send no
    /// header: the write decides.
    static func scopesAllowSettings(_ header: String, isPublic: Bool) -> Bool {
        let scopes = Set(header.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        return scopes.contains("repo") || (isPublic && scopes.contains("public_repo"))
    }

    static func roleName(_ permissions: GitHubRepositorySettingsWire.Permissions?) -> String? {
        guard let permissions else { return nil }
        if permissions.admin == true { return "Admin" }
        if permissions.maintain == true { return "Maintain" }
        if permissions.push == true { return "Write" }
        if permissions.triage == true { return "Triage" }
        return "Read"
    }

    private static func visibility(_ wire: GitHubRepositorySettingsWire) -> CodeRepositoryVisibility {
        switch wire.visibility {
        case "public"?:   return .public
        case "internal"?: return .internal
        case "private"?:  return .private
        default:          return wire.isPrivate == false ? .public : .private
        }
    }

    /// The `PATCH /repos` fields of `change`; `nil` for one that isn't sent
    /// there (topics, Dependabot alerts) or another host's.
    static func patchFields(for change: CodeRepositorySettingChange) -> [String: CodeHostJSON]? {
        switch change {
        case .name(let value):          return ["name": .string(value)]
        case .description(let value):   return ["description": .string(value)]
        case .homepage(let value):      return ["homepage": .string(value)]
        case .defaultBranch(let value): return ["default_branch": .string(value)]
        case .visibility(let value):    return ["visibility": .string(value.rawValue)]
        case .archived(let value):      return ["archived": .bool(value)]
        case .gitHubMerge(let merge):
            let merge = merge.normalized()
            return [
                "allow_merge_commit": .bool(merge.allowMergeCommit),
                "allow_squash_merge": .bool(merge.allowSquashMerge),
                "allow_rebase_merge": .bool(merge.allowRebaseMerge),
                "squash_merge_commit_title": .string(merge.squashTitle.rawValue),
                "squash_merge_commit_message": .string(merge.squashMessage.rawValue),
                "merge_commit_title": .string(merge.mergeTitle.rawValue),
                "merge_commit_message": .string(merge.mergeMessage.rawValue)
            ]
        case .flag(let flag, let value):
            switch flag {
            case .secretScanning:
                return ["security_and_analysis": .object(["secret_scanning": .object(["status": .string(value ? "enabled" : "disabled")])])]
            case .pushProtection:
                return ["security_and_analysis": .object([
                    "secret_scanning_push_protection": .object(["status": .string(value ? "enabled" : "disabled")])
                ])]
            default:
                return patchField(for: flag).map { [$0: .bool(value)] }
            }
        case .topics, .gitLabAccess, .gitLabMergeMethod, .gitLabSquash:
            return nil
        }
    }

    /// The boolean `PATCH /repos` field of `flag`.
    static func patchField(for flag: CodeRepositorySettingFlag) -> String? {
        switch flag {
        case .template:            return "is_template"
        case .issues:              return "has_issues"
        case .projects:            return "has_projects"
        case .wiki:                return "has_wiki"
        case .discussions:         return "has_discussions"
        case .autoMerge:           return "allow_auto_merge"
        case .deleteBranchOnMerge: return "delete_branch_on_merge"
        case .suggestUpdateBranch: return "allow_update_branch"
        case .forking:             return "allow_forking"
        case .webCommitSignoff:    return "web_commit_signoff_required"
        default:                   return nil
        }
    }

    /// Throws `.notApplied` when GitHub's answer kept the old value of a
    /// toggle or the archive state (a field it doesn't take, a policy).
    static func check(_ change: CodeRepositorySettingChange, appliedIn answer: GitHubRepositorySettingsWire) throws {
        let settings = map(answer, scopesHeader: nil)
        switch change {
        case .flag(let flag, let value):
            if let now = settings.flags[flag], now != value { throw CodeRepositorySettingsError.notApplied }
        case .archived(let value):
            if answer.archived != nil, settings.isArchived != value { throw CodeRepositorySettingsError.notApplied }
        case .visibility(let value):
            if answer.visibility != nil, settings.visibility != value { throw CodeRepositorySettingsError.notApplied }
        default:
            break
        }
    }

    static func map(_ wire: GitHubBranchProtectionWire, branch: String) -> GitHubBranchProtection {
        var protection = GitHubBranchProtection(branch: branch)
        if let reviews = wire.requiredPullRequestReviews {
            protection.requirePullRequest = true
            protection.requiredApprovals = min(max(reviews.requiredApprovingReviewCount ?? 0, 0), 6)
            protection.dismissStaleReviews = reviews.dismissStaleReviews ?? false
            protection.requireCodeOwnerReviews = reviews.requireCodeOwnerReviews ?? false
        } else {
            protection.requirePullRequest = false
            protection.requiredApprovals = 0
        }
        if let checks = wire.requiredStatusChecks {
            protection.requireStatusChecks = true
            protection.requireUpToDate = checks.strict ?? false
            let contexts = checks.contexts ?? []
            protection.statusChecks = contexts.isEmpty ? (checks.checks ?? []).map(\.context) : contexts
        }
        protection.enforceAdmins = wire.enforceAdmins?.enabled ?? false
        protection.requireLinearHistory = wire.requiredLinearHistory?.enabled ?? false
        protection.allowForcePushes = wire.allowForcePushes?.enabled ?? false
        protection.allowDeletions = wire.allowDeletions?.enabled ?? false
        protection.requireConversationResolution = wire.requiredConversationResolution?.enabled ?? false
        if let restrictions = wire.restrictions {
            protection.restrictions = GitHubPushRestrictions(users: (restrictions.users ?? []).compactMap(\.login),
                                                             teams: (restrictions.teams ?? []).compactMap(\.slug),
                                                             apps: (restrictions.apps ?? []).compactMap(\.slug))
        }
        return protection
    }

    /// The `PUT /protection` body: every required key, `null` for what's off.
    static func protectionBody(_ protection: GitHubBranchProtection) -> CodeHostJSON {
        var body: [String: CodeHostJSON] = [
            "enforce_admins": .bool(protection.enforceAdmins),
            "required_linear_history": .bool(protection.requireLinearHistory),
            "allow_force_pushes": .bool(protection.allowForcePushes),
            "allow_deletions": .bool(protection.allowDeletions),
            "required_conversation_resolution": .bool(protection.requireConversationResolution)
        ]
        body["required_status_checks"] = protection.requireStatusChecks
            ? .object(["strict": .bool(protection.requireUpToDate), "contexts": .array(protection.statusChecks.map(CodeHostJSON.string))])
            : .null
        body["required_pull_request_reviews"] = protection.requirePullRequest
            ? .object([
                "dismiss_stale_reviews": .bool(protection.dismissStaleReviews),
                "require_code_owner_reviews": .bool(protection.requireCodeOwnerReviews),
                "required_approving_review_count": .number(Double(min(max(protection.requiredApprovals, 0), 6)))
            ])
            : .null
        if let restrictions = protection.restrictions {
            body["restrictions"] = .object([
                "users": .array(restrictions.users.map(CodeHostJSON.string)),
                "teams": .array(restrictions.teams.map(CodeHostJSON.string)),
                "apps": .array(restrictions.apps.map(CodeHostJSON.string))
            ])
        } else {
            body["restrictions"] = .null
        }
        return .object(body)
    }

    /// GitHub's refusals of a settings write.
    static func classifySettingsRefusal(status: Int, message: String?, data: Data) -> Error? {
        let text = message ?? ""
        switch status {
        case 403:
            if text.containsAny(["upgrade to github pro", "make this repository public", "upgrade to"]) {
                return CodeRepositorySettingsError.planRequired
            }
            if text.containsAny(["archived"]) {
                return CodeRepositorySettingsError.rejected(hostMessage: message)
            }
            return CodeHostError.missingScope
        default:
            return nil
        }
    }
}

private extension Optional where Wrapped == Bool {
    var orFalse: Bool { self ?? false }
}

// MARK: - Wire types

/// `GET /repos/{r}` as the settings read it (admins get every field).
struct GitHubRepositorySettingsWire: Decodable {
    let name: String
    let description: String?
    let homepage: String?
    let topics: [String]?
    let defaultBranch: String?
    let visibility: String?
    let isPrivate: Bool?
    let archived: Bool?
    let isTemplate: Bool?
    let hasIssues: Bool?
    let hasProjects: Bool?
    let hasWiki: Bool?
    let hasDiscussions: Bool?
    let allowMergeCommit: Bool?
    let allowSquashMerge: Bool?
    let allowRebaseMerge: Bool?
    let allowAutoMerge: Bool?
    let deleteBranchOnMerge: Bool?
    let allowUpdateBranch: Bool?
    let allowForking: Bool?
    let webCommitSignoffRequired: Bool?
    let squashMergeCommitTitle: String?
    let squashMergeCommitMessage: String?
    let mergeCommitTitle: String?
    let mergeCommitMessage: String?
    let owner: Owner?
    let permissions: Permissions?
    let securityAndAnalysis: Security?

    struct Owner: Decodable {
        let type: String?
    }

    struct Permissions: Decodable {
        let admin: Bool?
        let maintain: Bool?
        let push: Bool?
        let triage: Bool?
    }

    struct Security: Decodable {
        let secretScanning: Status?
        let secretScanningPushProtection: Status?

        enum CodingKeys: String, CodingKey {
            case secretScanning = "secret_scanning"
            case secretScanningPushProtection = "secret_scanning_push_protection"
        }
    }

    struct Status: Decodable {
        let status: String?
    }

    enum CodingKeys: String, CodingKey {
        case name, description, homepage, topics, visibility, archived, owner, permissions
        case defaultBranch = "default_branch"
        case isPrivate = "private"
        case isTemplate = "is_template"
        case hasIssues = "has_issues"
        case hasProjects = "has_projects"
        case hasWiki = "has_wiki"
        case hasDiscussions = "has_discussions"
        case allowMergeCommit = "allow_merge_commit"
        case allowSquashMerge = "allow_squash_merge"
        case allowRebaseMerge = "allow_rebase_merge"
        case allowAutoMerge = "allow_auto_merge"
        case deleteBranchOnMerge = "delete_branch_on_merge"
        case allowUpdateBranch = "allow_update_branch"
        case allowForking = "allow_forking"
        case webCommitSignoffRequired = "web_commit_signoff_required"
        case squashMergeCommitTitle = "squash_merge_commit_title"
        case squashMergeCommitMessage = "squash_merge_commit_message"
        case mergeCommitTitle = "merge_commit_title"
        case mergeCommitMessage = "merge_commit_message"
        case securityAndAnalysis = "security_and_analysis"
    }
}

struct GitHubTopicsBody: Encodable {
    let names: [String]
}

struct GitHubRulesetWire: Decodable {
    let id: Int
    let enforcement: String?
}

/// `GET /branches/{b}/protection`.
struct GitHubBranchProtectionWire: Decodable {
    let requiredStatusChecks: StatusChecks?
    let enforceAdmins: Enabled?
    let requiredPullRequestReviews: Reviews?
    let restrictions: Restrictions?
    let requiredLinearHistory: Enabled?
    let allowForcePushes: Enabled?
    let allowDeletions: Enabled?
    let requiredConversationResolution: Enabled?

    struct Enabled: Decodable {
        let enabled: Bool?
    }

    struct StatusChecks: Decodable {
        let strict: Bool?
        let contexts: [String]?
        let checks: [Check]?

        struct Check: Decodable {
            let context: String
        }
    }

    struct Reviews: Decodable {
        let dismissStaleReviews: Bool?
        let requireCodeOwnerReviews: Bool?
        let requiredApprovingReviewCount: Int?

        enum CodingKeys: String, CodingKey {
            case dismissStaleReviews = "dismiss_stale_reviews"
            case requireCodeOwnerReviews = "require_code_owner_reviews"
            case requiredApprovingReviewCount = "required_approving_review_count"
        }
    }

    struct Restrictions: Decodable {
        let users: [Named]?
        let teams: [Named]?
        let apps: [Named]?
    }

    struct Named: Decodable {
        let login: String?
        let slug: String?
    }

    enum CodingKeys: String, CodingKey {
        case restrictions
        case requiredStatusChecks = "required_status_checks"
        case enforceAdmins = "enforce_admins"
        case requiredPullRequestReviews = "required_pull_request_reviews"
        case requiredLinearHistory = "required_linear_history"
        case allowForcePushes = "allow_force_pushes"
        case allowDeletions = "allow_deletions"
        case requiredConversationResolution = "required_conversation_resolution"
    }
}
