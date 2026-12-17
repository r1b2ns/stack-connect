import Foundation

/// Azure DevOps REST 7.1 repository settings. Azure Repos has almost no flat
/// settings: the repository object (name, default branch, disabled) and
/// policies, most of them per branch.
///
/// - Repository: `GET / PATCH {project}/_apis/git/repositories/{id}`
///   (`name`, `defaultBranch` as `refs/heads/…`, `isDisabled`).
/// - Policies: read with `GET {project}/_apis/git/policy/configurations
///   ?repositoryId={id}` *(unverified route; falls back to the project's
///   `_apis/policy/configurations`, filtered by scope)*; written with `POST /
///   PUT / DELETE {project}/_apis/policy/configurations[/{id}]`. An update
///   sends the whole configuration back, its unknown settings included.
///   A configuration shared by several branches loses only this branch's
///   scope entry when its policy is turned off here.
///
/// Permissions: "Code (Read, write, & manage)" for the repository, "Edit
/// policies" for the policies. 401 → `.missingScope` (the token), 403 →
/// `.notAdmin` (the person's permissions). The read also asks, up front, which
/// of the person's Git Repositories permissions are allowed on this
/// repository (`GET {org}/_apis/permissions/{namespace}/{bit}?tokens=
/// repoV2/{projectId}/{repositoryId}`, one boolean per call): Rename
/// repository, Edit policies (policies and the default branch) and Delete or
/// disable repository. A check that fails (the PAT's scope, a proxy) leaves
/// that permission unknown, so the write decides as before. Setting names of the minimum
/// reviewers (`creatorVoteCounts`, `resetOnSourcePush`) and merge strategy
/// (`allowNoFastForward`, `allowSquash`, `allowRebase`, `allowRebaseMerge`)
/// policies are unverified against the REST docs.
extension AzureDevOpsCodeHostProvider: CodeRepositorySettingsManaging {

    func repositorySettings(of repository: CodeRepository) async throws -> CodeRepositorySettings {
        let (data, response) = try await client.get(try repositoryURL(repository))
        try Self.requireJSON(data, response: response)
        let wire = try CodeHostHTTPClient.decode(AzureRepositorySettingsWire.self, from: data)
        async let policies = (try? await policyConfigurations(repository)) ?? []
        async let allowed = callerPermissions(projectId: wire.project?.id, repositoryId: wire.id ?? repository.externalId)
        return Self.map(wire, policies: await policies, allowed: await allowed)
    }

    func apply(_ change: CodeRepositorySettingChange, to repository: CodeRepository) async throws {
        switch change {
        case .name(let value):
            _ = try await write(.patch, try repositoryURL(repository), json: CodeHostJSON.object(["name": .string(value)]))
        case .defaultBranch(let value):
            _ = try await write(.patch, try repositoryURL(repository),
                                json: CodeHostJSON.object(["defaultBranch": .string(CodeRef.branch(value).fullName)]))
        case .archived(let disabled):
            _ = try await write(.patch, try repositoryURL(repository), json: CodeHostJSON.object(["isDisabled": .bool(disabled)]))
        case .flag(.caseEnforcement, let isOn):
            let existing = try await policyConfigurations(repository).first { $0.typeId == AzurePolicyType.repositorySettings }
            var settings = existing?.settings ?? .object(["scope": .array([Self.scope(repository: repository, branch: nil)])])
            settings["enforceConsistentCase"] = .bool(isOn)
            try await upsert(existing, type: AzurePolicyType.repositorySettings, settings: settings, isBlocking: true, in: repository)
        default:
            throw CodeHostError.actionRejected
        }
    }

    func branchRules(for branch: String, in repository: CodeRepository) async throws -> CodeBranchRules? {
        .azure(AzureBranchPolicies(branch: branch, configurations: try await policyConfigurations(repository)))
    }

    func saveBranchRules(_ rules: CodeBranchRules, in repository: CodeRepository) async throws -> CodeBranchRules {
        guard case .azure(let wanted) = rules else { throw CodeHostError.actionRejected }
        let branch = wanted.branch
        let current = try await policyConfigurations(repository).filter { $0.applies(to: branch) }
        func existing(_ type: String) -> AzurePolicyConfiguration? { current.first { $0.typeId == type } }
        let scope = CodeHostJSON.array([Self.scope(repository: repository, branch: branch)])

        // Minimum reviewers.
        if wanted.requireMinimumReviewers {
            var settings = existing(AzurePolicyType.minimumReviewers)?.settings ?? .object(["scope": scope])
            settings["minimumApproverCount"] = .number(Double(wanted.minimumReviewers))
            settings["creatorVoteCounts"] = .bool(wanted.creatorVoteCounts)
            settings["resetOnSourcePush"] = .bool(wanted.resetOnSourcePush)
            try await upsert(existing(AzurePolicyType.minimumReviewers), type: AzurePolicyType.minimumReviewers, settings: settings,
                             isBlocking: true, in: repository)
        } else if let config = existing(AzurePolicyType.minimumReviewers) {
            try await turnOff(config, branch: branch, in: repository)
        }

        // Linked work items, comment resolution: on / off.
        for (type, isOn) in [(AzurePolicyType.workItemLinking, wanted.requireLinkedWorkItems),
                             (AzurePolicyType.commentRequirements, wanted.requireCommentResolution)] {
            if isOn {
                if let config = existing(type), config.isEnabled, config.isBlocking { continue }
                try await upsert(existing(type), type: type, settings: existing(type)?.settings ?? .object(["scope": scope]),
                                 isBlocking: true, in: repository)
            } else if let config = existing(type) {
                try await turnOff(config, branch: branch, in: repository)
            }
        }

        // Merge strategy.
        if wanted.limitMergeTypes {
            var settings = existing(AzurePolicyType.mergeStrategy)?.settings ?? .object(["scope": scope])
            settings["allowNoFastForward"] = .bool(wanted.allowNoFastForward)
            settings["allowSquash"] = .bool(wanted.allowSquash)
            settings["allowRebase"] = .bool(wanted.allowRebase)
            settings["allowRebaseMerge"] = .bool(wanted.allowRebaseMerge)
            try await upsert(existing(AzurePolicyType.mergeStrategy), type: AzurePolicyType.mergeStrategy, settings: settings,
                             isBlocking: true, in: repository)
        } else if let config = existing(AzurePolicyType.mergeStrategy) {
            try await turnOff(config, branch: branch, in: repository)
        }

        // Build validation: on / off and required / optional only.
        for build in wanted.builds {
            guard var config = current.first(where: { $0.id == build.id }),
                  config.isEnabled != build.isEnabled || config.isBlocking != build.isBlocking else { continue }
            config.isEnabled = build.isEnabled
            config.isBlocking = build.isBlocking
            _ = try await write(.put, try policyURL(repository, id: config.id), json: Self.body(of: config))
        }

        return .azure(AzureBranchPolicies(branch: branch, configurations: try await policyConfigurations(repository)))
    }

    func removeBranchRules(for branch: String, in repository: CodeRepository) async throws {
        for config in try await policyConfigurations(repository) where config.applies(to: branch) {
            try await turnOff(config, branch: branch, in: repository)
        }
    }

    // MARK: - Permissions

    /// Whether the caller holds each permission on the repository; a
    /// permission missing from the answer couldn't be checked (unknown).
    func callerPermissions(projectId: String?, repositoryId: String) async -> [CodeRepositorySettingsPermission: Bool] {
        guard let projectId, !projectId.isEmpty, !repositoryId.isEmpty else { return [:] }
        let token = "repoV2/\(projectId)/\(repositoryId)"
        async let rename = hasPermission(AzureGitPermission.renameRepository, token: token)
        async let editPolicies = hasPermission(AzureGitPermission.editPolicies, token: token)
        async let disable = hasPermission(AzureGitPermission.deleteRepository, token: token)
        var allowed: [CodeRepositorySettingsPermission: Bool] = [:]
        allowed[.rename] = await rename
        allowed[.editPolicies] = await editPolicies
        allowed[.disable] = await disable
        return allowed
    }

    /// `true` / `false` from the security service, `nil` when it couldn't
    /// tell (any refusal or an unexpected answer).
    private func hasPermission(_ bit: Int, token: String) async -> Bool? {
        do {
            let url = try url("/_apis/permissions/\(AzureGitPermission.namespace)/\(bit)",
                              query: [("tokens", token), ("alwaysAllowAdministrators", "true"), ("api-version", Self.apiVersion)])
            let (data, response) = try await client.get(url)
            try Self.requireJSON(data, response: response)
            return try CodeHostHTTPClient.decode(AzureList<Bool>.self, from: data).value.first
        } catch {
            Log.print.notice("[CodeHosts] azure permission check skipped: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    // MARK: - Policies

    /// The configurations scoped to `repository` (any branch, or
    /// repository-wide).
    func policyConfigurations(_ repository: CodeRepository) async throws -> [AzurePolicyConfiguration] {
        let project = projectPath(repository)
        var wires: [AzurePolicyConfigurationWire]
        do {
            let url = try url(project + "/_apis/git/policy/configurations",
                              query: [("repositoryId", repository.externalId), ("api-version", Self.apiVersion)])
            wires = try await client.get(AzureList<AzurePolicyConfigurationWire>.self, from: url).0.value
        } catch CodeHostError.notFound {
            let url = try url(project + "/_apis/policy/configurations", query: [("api-version", Self.apiVersion)])
            wires = try await client.get(AzureList<AzurePolicyConfigurationWire>.self, from: url).0.value
        }
        return wires.compactMap { Self.map($0) }.filter { config in
            guard case .array(let scopes)? = config.settings["scope"] else { return false }
            return scopes.contains { scope in
                guard let id = scope["repositoryId"]?.stringValue else { return false }
                return id.caseInsensitiveCompare(repository.externalId) == .orderedSame
            }
        }
    }

    /// Updates `existing` (enabled, with `settings`) or creates the policy.
    private func upsert(_ existing: AzurePolicyConfiguration?, type: String, settings: CodeHostJSON, isBlocking: Bool,
                        in repository: CodeRepository) async throws {
        if var config = existing {
            config.isEnabled = true
            config.isBlocking = isBlocking
            config.settings = settings
            _ = try await write(.put, try policyURL(repository, id: config.id), json: Self.body(of: config))
        } else {
            let config = AzurePolicyConfiguration(id: 0, typeId: type, isEnabled: true, isBlocking: isBlocking, settings: settings)
            _ = try await write(.post, try policyURL(repository, id: nil), json: Self.body(of: config))
        }
    }

    /// Deletes `config`, or only drops `branch` from it when it also scopes
    /// other branches.
    private func turnOff(_ config: AzurePolicyConfiguration, branch: String, in repository: CodeRepository) async throws {
        guard case .array(let scopes)? = config.settings["scope"], scopes.count > 1 else {
            _ = try await write(.delete, try policyURL(repository, id: config.id), body: nil)
            return
        }
        var updated = config
        updated.settings["scope"] = .array(scopes.filter { scope in
            let ref = scope["refName"]?.stringValue
            return ref != CodeRef.branch(branch).fullName && ref != branch
        })
        _ = try await write(.put, try policyURL(repository, id: config.id), json: Self.body(of: updated))
    }

    // MARK: - HTTP

    private func repositoryURL(_ repository: CodeRepository) throws -> URL {
        try url(projectPath(repository) + "/_apis/git/repositories/\(CodeHostHTTPClient.segment(repository.externalId))",
                query: [("api-version", Self.apiVersion)])
    }

    private func policyURL(_ repository: CodeRepository, id: Int?) throws -> URL {
        let suffix = id.map { "/\($0)" } ?? ""
        return try url(projectPath(repository) + "/_apis/policy/configurations\(suffix)", query: [("api-version", Self.apiVersion)])
    }

    private func write(_ method: CodeHostHTTPClient.WriteMethod, _ url: URL, json: CodeHostJSON) async throws -> Data {
        let body: Data
        do {
            body = try JSONEncoder().encode(json)
        } catch {
            throw CodeHostError.invalidResponse
        }
        return try await write(method, url, body: body)
    }

    private func write(_ method: CodeHostHTTPClient.WriteMethod, _ url: URL, body: Data?) async throws -> Data {
        let data = try await client.settingsWrite(method, url, body: body, classify: Self.classifySettingsRefusal)
        // A sign-in page instead of JSON: the token wasn't accepted.
        if let first = String(data: data.prefix(64), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           first.hasPrefix("<") {
            throw CodeHostError.missingScope
        }
        return data
    }

    // MARK: - Mapping

    /// The settings' access from the up-front permission check: every
    /// checked permission denied → `.notAdmin` (the whole screen as text);
    /// some → `.canEdit` with those rows locked; unknown ones never lock.
    static func access(allowed: [CodeRepositorySettingsPermission: Bool])
        -> (access: CodeRepositorySettingsAccess, denied: Set<CodeRepositorySettingsPermission>) {
        let denied = Set(allowed.filter { $0.value == false }.keys)
        if denied == Set(CodeRepositorySettingsPermission.allCases) { return (.notAdmin, denied) }
        return (.canEdit, denied)
    }

    static func map(_ wire: AzureRepositorySettingsWire, policies: [AzurePolicyConfiguration],
                    allowed: [CodeRepositorySettingsPermission: Bool] = [:]) -> CodeRepositorySettings {
        let repositoryWide = policies.filter { $0.branches.isEmpty }
        let caseConfig = repositoryWide.first { $0.typeId == AzurePolicyType.repositorySettings }
        let sizeConfig = repositoryWide.first { $0.typeId == AzurePolicyType.fileSize && $0.isEnabled }
        var flags: [CodeRepositorySettingFlag: Bool] = [:]
        flags[.caseEnforcement] = (caseConfig?.isEnabled ?? false) && (caseConfig?.settings["enforceConsistentCase"]?.boolValue ?? false)
        let (access, denied) = access(allowed: allowed)
        return CodeRepositorySettings(
            host: .azureDevOps,
            name: wire.name,
            defaultBranch: wire.defaultBranch?.removingPrefix("refs/heads/"),
            isArchived: wire.isDisabled ?? false,
            access: access,
            deniedPermissions: denied,
            canArchive: true,
            flags: flags,
            azure: AzureRepositorySettings(
                policies: policies,
                maximumFileSize: sizeConfig?.settings["maximumGitBlobSizeInBytes"]?.intValue
            )
        )
    }

    static func map(_ wire: AzurePolicyConfigurationWire) -> AzurePolicyConfiguration? {
        guard let typeId = wire.type?.id else { return nil }
        return AzurePolicyConfiguration(id: wire.id, typeId: typeId.lowercased(), typeName: wire.type?.displayName,
                                        isEnabled: wire.isEnabled ?? false, isBlocking: wire.isBlocking ?? false,
                                        settings: wire.settings ?? .object([:]))
    }

    /// A configuration as `POST` / `PUT` take it.
    static func body(of config: AzurePolicyConfiguration) -> CodeHostJSON {
        var body: [String: CodeHostJSON] = [
            "isEnabled": .bool(config.isEnabled),
            "isBlocking": .bool(config.isBlocking),
            "type": .object(["id": .string(config.typeId)]),
            "settings": config.settings
        ]
        if config.id > 0 { body["id"] = .number(Double(config.id)) }
        return .object(body)
    }

    /// A policy scope: the repository, and `branch` exactly (none for a
    /// repository-wide policy).
    static func scope(repository: CodeRepository, branch: String?) -> CodeHostJSON {
        var scope: [String: CodeHostJSON] = ["repositoryId": .string(repository.externalId)]
        if let branch {
            scope["refName"] = .string(CodeRef.branch(branch).fullName)
            scope["matchKind"] = .string("exact")
        }
        return .object(scope)
    }

    /// Azure DevOps' refusals of a settings write.
    static func classifySettingsRefusal(status: Int, message: String?, data: Data) -> Error? {
        switch status {
        case 401: return CodeHostError.missingScope
        case 403: return CodeRepositorySettingsError.notAdmin
        default:  return nil
        }
    }
}

// MARK: - Wire types

struct AzureRepositorySettingsWire: Decodable {
    let id: String?
    let name: String
    let defaultBranch: String?
    let isDisabled: Bool?
    /// The project, whose id the permission check's token needs.
    var project: AzureProject? = nil
}

/// The Git Repositories security namespace and the permission bits the
/// settings need (Azure DevOps security namespace reference).
enum AzureGitPermission {
    static let namespace = "2e9eb7ed-3c0a-47d4-87c1-0ffdd275fd87"
    /// "Delete or disable repository".
    static let deleteRepository = 512
    static let renameRepository = 1024
    static let editPolicies = 2048
}

struct AzurePolicyConfigurationWire: Decodable {
    let id: Int
    let type: PolicyType?
    let isEnabled: Bool?
    let isBlocking: Bool?
    let isDeleted: Bool?
    let settings: CodeHostJSON?

    struct PolicyType: Decodable {
        let id: String?
        let displayName: String?
    }
}
