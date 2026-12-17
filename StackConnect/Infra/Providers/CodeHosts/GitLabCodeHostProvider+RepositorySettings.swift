import Foundation

/// GitLab REST v4 project settings.
///
/// - Read: `GET /projects/:id` (settings, `permissions`), the token's scopes
///   (`GET /personal_access_tokens/self`), `GET /protected_branches` and
///   `GET /approval_rules` (Premium / Ultimate: a refusal shows them locked).
/// - Write: `PUT /projects/:id` with one field (the answer is checked),
///   `POST /archive` / `/unarchive` (Owner).
/// - Protected branches: `GET / POST / DELETE /protected_branches[/:name]`.
///   Changing the push / merge roles of a protected branch is only possible
///   through per-entry ids (`allowed_to_push` with `_destroy`), so a save
///   unprotects and protects the branch again.
///
/// Permissions: the `api` scope (else 403 `insufficient_scope` →
/// `.missingScope`) and Maintainer or above (else 403 → `.notAdmin`).
extension GitLabCodeHostProvider: CodeRepositorySettingsManaging {

    func repositorySettings(of repository: CodeRepository) async throws -> CodeRepositorySettings {
        let project = "/projects/\(repository.externalId)"
        let (wire, _) = try await client.get(GitLabProjectSettingsWire.self, from: try url(project))
        let scopes = try? await client.get(GitLabTokenSelf.self, from: try url("/personal_access_tokens/self")).0.scopes
        let branches = (try? await client.getAllPages([GitLabProtectedBranchWire].self,
                                                      from: try url("\(project)/protected_branches", query: [("per_page", "100")]))) ?? []
        let approvals: GitLabApprovalRules
        if let data = try? await client.settingsRead(try url("\(project)/approval_rules")),
           let rules = try? CodeHostHTTPClient.decode([GitLabApprovalRuleWire].self, from: data) {
            approvals = .available(rules: rules.count)
        } else {
            approvals = .premiumOnly
        }
        return Self.map(wire, scopes: scopes, protectedBranches: branches, approvals: approvals)
    }

    func apply(_ change: CodeRepositorySettingChange, to repository: CodeRepository) async throws {
        let project = "/projects/\(repository.externalId)"
        if case .archived(let archive) = change {
            _ = try await client.settingsWrite(.post, try url("\(project)/\(archive ? "archive" : "unarchive")"), body: nil,
                                               classify: Self.classifySettingsRefusal)
            return
        }
        guard let fields = Self.putFields(for: change) else { throw CodeHostError.actionRejected }
        let data = try await client.settingsWrite(.put, try url(project), json: CodeHostJSON.object(fields),
                                                  classify: Self.classifySettingsRefusal)
        if let answer = try? CodeHostHTTPClient.decode(GitLabProjectSettingsWire.self, from: data) {
            try Self.check(change, appliedIn: answer)
        }
    }

    func branchRules(for branch: String, in repository: CodeRepository) async throws -> CodeBranchRules? {
        guard let data = try await client.settingsRead(try protectedBranchURL(branch, in: repository),
                                                       classify: Self.classifySettingsRefusal) else { return nil }
        return .gitlab(Self.map(try CodeHostHTTPClient.decode(GitLabProtectedBranchWire.self, from: data)))
    }

    func saveBranchRules(_ rules: CodeBranchRules, in repository: CodeRepository) async throws -> CodeBranchRules {
        guard case .gitlab(let branch) = rules else { throw CodeHostError.actionRejected }
        do {
            try await removeBranchRules(for: branch.name, in: repository)
        } catch CodeHostError.notFound {
            // Not protected yet.
        }
        let body = GitLabProtectBranchBody(name: branch.name, pushAccessLevel: branch.pushAccess.rawValue,
                                           mergeAccessLevel: branch.mergeAccess.rawValue, allowForcePush: branch.allowForcePush)
        let data = try await client.settingsWrite(.post, try url("/projects/\(repository.externalId)/protected_branches"), json: body,
                                                  classify: Self.classifySettingsRefusal)
        guard let wire = try? CodeHostHTTPClient.decode(GitLabProtectedBranchWire.self, from: data) else { return rules }
        return .gitlab(Self.map(wire))
    }

    func removeBranchRules(for branch: String, in repository: CodeRepository) async throws {
        _ = try await client.settingsWrite(.delete, try protectedBranchURL(branch, in: repository), body: nil,
                                           classify: Self.classifySettingsRefusal)
    }

    private func protectedBranchURL(_ branch: String, in repository: CodeRepository) throws -> URL {
        try url("/projects/\(repository.externalId)/protected_branches/\(CodeHostHTTPClient.segment(branch))")
    }

    // MARK: - Mapping

    static func map(_ wire: GitLabProjectSettingsWire, scopes: [String]?, protectedBranches: [GitLabProtectedBranchWire],
                    approvals: GitLabApprovalRules) -> CodeRepositorySettings {
        let level = wire.accessLevel ?? 0
        let access: CodeRepositorySettingsAccess
        if let scopes, !scopesAllowWrites(scopes) {
            access = .readOnlyToken
        } else if wire.accessLevel != nil, level < GitLabRole.maintainer {
            // No `permissions` in the answer: unknown, the write decides.
            access = .notAdmin
        } else {
            access = .canEdit
        }
        var features: [GitLabFeature: GitLabAccessLevel] = [:]
        for feature in GitLabFeature.allCases {
            if let raw = wire.accessLevels[feature.field], let value = GitLabAccessLevel(rawValue: raw) {
                features[feature] = value
            }
        }
        var flags: [CodeRepositorySettingFlag: Bool] = [:]
        flags[.pipelineMustSucceed] = wire.onlyAllowMergeIfPipelineSucceeds
        flags[.skippedPipelineSucceeds] = wire.allowMergeOnSkippedPipeline
        flags[.allThreadsResolved] = wire.onlyAllowMergeIfAllDiscussionsAreResolved
        flags[.removeSourceBranch] = wire.removeSourceBranchAfterMerge
        flags[.autocloseIssues] = wire.autocloseReferencedIssues
        let visibility: CodeRepositoryVisibility
        switch wire.visibility {
        case "public"?:   visibility = .public
        case "internal"?: visibility = .internal
        default:          visibility = .private
        }
        return CodeRepositorySettings(
            host: .gitlab,
            name: wire.name,
            description: wire.description ?? "",
            topics: wire.topics ?? [],
            defaultBranch: wire.defaultBranch,
            visibility: visibility,
            isArchived: wire.archived ?? false,
            roleName: level > 0 ? GitLabRole.name(level) : nil,
            access: access,
            canArchive: level >= GitLabRole.owner,
            flags: flags,
            gitlab: GitLabRepositorySettings(
                features: features,
                mergeMethod: wire.mergeMethod.flatMap(GitLabMergeMethod.init(rawValue:)) ?? .merge,
                squashOption: wire.squashOption.flatMap(GitLabSquashOption.init(rawValue:)) ?? .defaultOff,
                protectedBranches: protectedBranches.map(map),
                approvals: approvals,
                accessLevel: level
            )
        )
    }

    static func map(_ wire: GitLabProtectedBranchWire) -> GitLabProtectedBranch {
        GitLabProtectedBranch(name: wire.name, pushAccess: level(of: wire.pushAccessLevels),
                              mergeAccess: level(of: wire.mergeAccessLevels), allowForcePush: wire.allowForcePush ?? false)
    }

    /// The role entry (not a user's or a group's) of a protected branch's
    /// access list: the lowest role allowed; "No one" without one.
    private static func level(of entries: [GitLabProtectedBranchWire.Access]?) -> GitLabBranchAccessLevel {
        let roles = (entries ?? []).filter { $0.userId == nil && $0.groupId == nil }.compactMap(\.accessLevel)
        guard let lowest = roles.min() else { return .noOne }
        return GitLabBranchAccessLevel(rawValue: lowest) ?? (lowest >= 60 ? .admins : lowest >= 40 ? .maintainers : .developers)
    }

    /// The `PUT /projects/:id` fields of `change`; `nil` for another host's.
    static func putFields(for change: CodeRepositorySettingChange) -> [String: CodeHostJSON]? {
        switch change {
        case .name(let value):          return ["name": .string(value)]
        case .description(let value):   return ["description": .string(value)]
        case .topics(let value):        return ["topics": .array(value.map(CodeHostJSON.string))]
        case .defaultBranch(let value): return ["default_branch": .string(value)]
        case .visibility(let value):    return ["visibility": .string(value.rawValue)]
        case .gitLabAccess(let feature, let level): return [feature.field: .string(level.rawValue)]
        case .gitLabMergeMethod(let method): return ["merge_method": .string(method.rawValue)]
        case .gitLabSquash(let option): return ["squash_option": .string(option.rawValue)]
        case .flag(let flag, let value):
            return putField(for: flag).map { [$0: .bool(value)] }
        case .homepage, .archived, .gitHubMerge:
            return nil
        }
    }

    static func putField(for flag: CodeRepositorySettingFlag) -> String? {
        switch flag {
        case .pipelineMustSucceed:     return "only_allow_merge_if_pipeline_succeeds"
        case .skippedPipelineSucceeds: return "allow_merge_on_skipped_pipeline"
        case .allThreadsResolved:      return "only_allow_merge_if_all_discussions_are_resolved"
        case .removeSourceBranch:      return "remove_source_branch_after_merge"
        case .autocloseIssues:         return "autoclose_referenced_issues"
        default:                       return nil
        }
    }

    /// Throws `.notApplied` when GitLab's answer kept the old value.
    static func check(_ change: CodeRepositorySettingChange, appliedIn answer: GitLabProjectSettingsWire) throws {
        let settings = map(answer, scopes: nil, protectedBranches: [], approvals: .premiumOnly)
        switch change {
        case .flag(let flag, let value):
            if let now = settings.flags[flag], now != value { throw CodeRepositorySettingsError.notApplied }
        case .gitLabAccess(let feature, let level):
            if let now = settings.gitlab?.features[feature], now != level { throw CodeRepositorySettingsError.notApplied }
        case .gitLabMergeMethod(let method):
            if answer.mergeMethod != nil, settings.gitlab?.mergeMethod != method { throw CodeRepositorySettingsError.notApplied }
        case .gitLabSquash(let option):
            if answer.squashOption != nil, settings.gitlab?.squashOption != option { throw CodeRepositorySettingsError.notApplied }
        default:
            break
        }
    }

    /// GitLab's refusals of a settings write.
    static func classifySettingsRefusal(status: Int, message: String?, data: Data) -> Error? {
        switch status {
        case 403:
            let raw = String(decoding: data, as: UTF8.self)
            if raw.containsAny(["insufficient_scope"]) || (message ?? "").containsAny(["insufficient_scope", "scope"]) {
                return CodeHostError.missingScope
            }
            return CodeRepositorySettingsError.notAdmin
        default:
            return nil
        }
    }
}

// MARK: - Wire types

/// `GET /projects/:id` as the settings read it.
struct GitLabProjectSettingsWire: Decodable {
    let name: String
    let description: String?
    let topics: [String]?
    let defaultBranch: String?
    let visibility: String?
    let archived: Bool?
    let mergeMethod: String?
    let squashOption: String?
    let onlyAllowMergeIfPipelineSucceeds: Bool?
    let allowMergeOnSkippedPipeline: Bool?
    let onlyAllowMergeIfAllDiscussionsAreResolved: Bool?
    let removeSourceBranchAfterMerge: Bool?
    let autocloseReferencedIssues: Bool?
    let permissions: GitLabProjectAccess.Permissions?
    /// `<feature>_access_level` → `enabled` / `private` / `disabled`.
    let accessLevels: [String: String]

    var accessLevel: Int? {
        [permissions?.projectAccess?.accessLevel, permissions?.groupAccess?.accessLevel].compactMap { $0 }.max()
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        func value<T: Decodable>(_ key: String) -> T? {
            try? container.decodeIfPresent(T.self, forKey: AnyKey(stringValue: key))
        }
        guard let name: String = value("name") else {
            throw DecodingError.keyNotFound(AnyKey(stringValue: "name"), .init(codingPath: [], debugDescription: "name"))
        }
        self.name = name
        description = value("description")
        topics = value("topics")
        defaultBranch = value("default_branch")
        visibility = value("visibility")
        archived = value("archived")
        mergeMethod = value("merge_method")
        squashOption = value("squash_option")
        onlyAllowMergeIfPipelineSucceeds = value("only_allow_merge_if_pipeline_succeeds")
        allowMergeOnSkippedPipeline = value("allow_merge_on_skipped_pipeline")
        onlyAllowMergeIfAllDiscussionsAreResolved = value("only_allow_merge_if_all_discussions_are_resolved")
        removeSourceBranchAfterMerge = value("remove_source_branch_after_merge")
        autocloseReferencedIssues = value("autoclose_referenced_issues")
        permissions = value("permissions")
        var levels: [String: String] = [:]
        for feature in GitLabFeature.allCases {
            if let raw: String = value(feature.field) { levels[feature.field] = raw }
        }
        accessLevels = levels
    }
}

/// One protected branch (`/protected_branches`).
struct GitLabProtectedBranchWire: Decodable {
    let name: String
    let pushAccessLevels: [Access]?
    let mergeAccessLevels: [Access]?
    let allowForcePush: Bool?

    struct Access: Decodable {
        let accessLevel: Int?
        let userId: Int?
        let groupId: Int?

        enum CodingKeys: String, CodingKey {
            case accessLevel = "access_level"
            case userId = "user_id"
            case groupId = "group_id"
        }
    }

    enum CodingKeys: String, CodingKey {
        case name
        case pushAccessLevels = "push_access_levels"
        case mergeAccessLevels = "merge_access_levels"
        case allowForcePush = "allow_force_push"
    }
}

struct GitLabApprovalRuleWire: Decodable {
    let id: Int
}

struct GitLabProtectBranchBody: Encodable {
    let name: String
    let pushAccessLevel: Int
    let mergeAccessLevel: Int
    let allowForcePush: Bool

    enum CodingKeys: String, CodingKey {
        case name
        case pushAccessLevel = "push_access_level"
        case mergeAccessLevel = "merge_access_level"
        case allowForcePush = "allow_force_push"
    }
}
