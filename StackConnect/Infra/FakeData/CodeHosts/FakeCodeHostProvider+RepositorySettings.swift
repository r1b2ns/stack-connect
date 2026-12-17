#if DEBUG
import Foundation

/// Repository settings in the fake data mode, kept in memory for the session
/// by `FakeRepositorySettingsStore`: every change sticks until the app quits.
/// GitHub repositories are admin, GitLab ones Maintainer (archive needs
/// Owner, approvals are Premium), Azure DevOps ones have policies on the
/// default branch. Turning on "Wiki" on GitHub fails once, to show the
/// "Didn't save" state.
extension FakeCodeHostProvider: CodeRepositorySettingsManaging {

    func repositorySettings(of repository: CodeRepository) async throws -> CodeRepositorySettings {
        _ = try entry(repository)
        try await Task.sleep(for: .milliseconds(250))
        return FakeRepositorySettingsStore.shared.settings(for: repository) { Self.initialSettings(for: repository) }
    }

    func apply(_ change: CodeRepositorySettingChange, to repository: CodeRepository) async throws {
        _ = try entry(repository)
        try await Task.sleep(for: .milliseconds(400))
        if host == .github, change == .flag(.wiki, true), FakeRepositorySettingsStore.shared.failOnce("wiki.\(repository.id)") {
            throw CodeRepositorySettingsError.rejected(hostMessage: nil)
        }
        FakeRepositorySettingsStore.shared.update(repository) { $0.apply(change) }
    }

    func branchRules(for branch: String, in repository: CodeRepository) async throws -> CodeBranchRules? {
        _ = try entry(repository)
        try await Task.sleep(for: .milliseconds(200))
        return FakeRepositorySettingsStore.shared.rules(branch: branch, in: repository) { Self.initialRules(branch: branch, in: repository) }
    }

    func saveBranchRules(_ rules: CodeBranchRules, in repository: CodeRepository) async throws -> CodeBranchRules {
        _ = try entry(repository)
        try await Task.sleep(for: .milliseconds(400))
        FakeRepositorySettingsStore.shared.setRules(rules, in: repository)
        return rules
    }

    func removeBranchRules(for branch: String, in repository: CodeRepository) async throws {
        _ = try entry(repository)
        try await Task.sleep(for: .milliseconds(300))
        FakeRepositorySettingsStore.shared.removeRules(branch: branch, in: repository)
    }

    // MARK: - Initial data

    static func initialSettings(for repository: CodeRepository) -> CodeRepositorySettings {
        let branch = repository.defaultBranch ?? "main"
        switch repository.host {
        case .github:
            var protection = GitHubBranchProtection(branch: branch)
            protection.requireStatusChecks = true
            protection.statusChecks = ["build", "unit-tests"]
            protection.requireConversationResolution = true
            return CodeRepositorySettings(
                host: .github, name: repository.name, description: repository.summary ?? "",
                homepage: "https://northwind.example", topics: ["ios", "swiftui", "app-store"], defaultBranch: branch,
                visibility: repository.visibility, roleName: "Admin",
                flags: [.template: false, .issues: true, .projects: false, .wiki: false, .discussions: false,
                        .autoMerge: true, .deleteBranchOnMerge: true, .suggestUpdateBranch: true, .forking: true,
                        .webCommitSignoff: false, .dependabotAlerts: true, .secretScanning: true, .pushProtection: false],
                github: GitHubRepositorySettings(
                    merge: GitHubMergeOptions(allowMergeCommit: false, allowSquashMerge: true, allowRebaseMerge: true,
                                               squashTitle: .pullRequestTitle, squashMessage: .commitMessages),
                    isOrganizationOwned: true, activeRulesets: 2, defaultBranchProtection: protection)
            )
        case .gitlab:
            return CodeRepositorySettings(
                host: .gitlab, name: repository.name, description: repository.summary ?? "", topics: ["ios", "swiftui"],
                defaultBranch: branch, visibility: repository.visibility, roleName: "Maintainer", canArchive: false,
                flags: [.pipelineMustSucceed: true, .skippedPipelineSucceeds: false, .allThreadsResolved: true,
                        .removeSourceBranch: true, .autocloseIssues: true],
                gitlab: GitLabRepositorySettings(
                    features: [.issues: .enabled, .mergeRequests: .enabled, .wiki: .private, .builds: .enabled,
                               .containerRegistry: .disabled, .packageRegistry: .enabled],
                    mergeMethod: .merge, squashOption: .defaultOff,
                    protectedBranches: [GitLabProtectedBranch(name: branch, pushAccess: .maintainers, mergeAccess: .developers),
                                        GitLabProtectedBranch(name: "release/*", pushAccess: .noOne, mergeAccess: .maintainers)],
                    approvals: .premiumOnly, accessLevel: GitLabRole.maintainer)
            )
        case .azureDevOps:
            return CodeRepositorySettings(
                host: .azureDevOps, name: repository.name, defaultBranch: branch,
                flags: [.caseEnforcement: false],
                azure: AzureRepositorySettings(policies: [], maximumFileSize: nil)
            )
        }
    }

    static func initialRules(branch: String, in repository: CodeRepository) -> CodeBranchRules? {
        let isDefault = branch == (repository.defaultBranch ?? "main")
        switch repository.host {
        case .github:
            guard isDefault else { return nil }
            var protection = GitHubBranchProtection(branch: branch)
            protection.requireStatusChecks = true
            protection.statusChecks = ["build", "unit-tests"]
            protection.requireConversationResolution = true
            return .github(protection)
        case .gitlab:
            if isDefault { return .gitlab(GitLabProtectedBranch(name: branch, pushAccess: .maintainers, mergeAccess: .developers)) }
            if branch == "release/*" { return .gitlab(GitLabProtectedBranch(name: branch, pushAccess: .noOne, mergeAccess: .maintainers)) }
            return nil
        case .azureDevOps:
            var policies = AzureBranchPolicies(branch: branch)
            if isDefault {
                policies.requireMinimumReviewers = true
                policies.minimumReviewers = 2
                policies.resetOnSourcePush = true
                policies.requireLinkedWorkItems = true
                policies.requireCommentResolution = true
                policies.limitMergeTypes = true
                policies.allowNoFastForward = false
                policies.builds = [AzureBuildPolicy(id: 7, displayName: "iOS CI", isEnabled: true, isBlocking: true, validDuration: 720)]
            }
            return .azure(policies)
        }
    }
}

/// The fake repository settings changed this session.
final class FakeRepositorySettingsStore: @unchecked Sendable {

    static let shared = FakeRepositorySettingsStore()

    private let lock = NSLock()
    private var settings: [String: CodeRepositorySettings] = [:]
    private var rules: [String: CodeBranchRules?] = [:]
    private var failedOnce: Set<String> = []

    func settings(for repository: CodeRepository, initial: () -> CodeRepositorySettings) -> CodeRepositorySettings {
        lock.withLock {
            if let stored = settings[repository.id] { return stored }
            let value = initial()
            settings[repository.id] = value
            return value
        }
    }

    func update(_ repository: CodeRepository, _ change: (inout CodeRepositorySettings) -> Void) {
        lock.withLock {
            guard var value = settings[repository.id] else { return }
            change(&value)
            settings[repository.id] = value
        }
    }

    func rules(branch: String, in repository: CodeRepository, initial: () -> CodeBranchRules?) -> CodeBranchRules? {
        lock.withLock {
            let key = "\(repository.id)|\(branch)"
            if let stored = rules[key] { return stored }
            let value = initial()
            rules[key] = .some(value)
            return value
        }
    }

    func setRules(_ value: CodeBranchRules, in repository: CodeRepository) {
        lock.withLock {
            rules["\(repository.id)|\(value.branch)"] = .some(value)
            if case .github(let protection) = value, protection.branch == settings[repository.id]?.defaultBranch {
                settings[repository.id]?.github?.defaultBranchProtection = protection
            }
            if case .gitlab(let branch) = value, var gitlab = settings[repository.id]?.gitlab {
                gitlab.protectedBranches.removeAll { $0.name == branch.name }
                gitlab.protectedBranches.append(branch)
                settings[repository.id]?.gitlab = gitlab
            }
        }
    }

    func removeRules(branch: String, in repository: CodeRepository) {
        lock.withLock {
            let key = "\(repository.id)|\(branch)"
            switch repository.host {
            case .azureDevOps:     rules[key] = .some(.azure(AzureBranchPolicies(branch: branch)))
            case .github, .gitlab: rules[key] = .some(nil)
            }
            if repository.host == .github, branch == settings[repository.id]?.defaultBranch {
                settings[repository.id]?.github?.defaultBranchProtection = nil
            }
            settings[repository.id]?.gitlab?.protectedBranches.removeAll { $0.name == branch }
        }
    }

    /// `true` the first time `key` is asked this session.
    func failOnce(_ key: String) -> Bool {
        lock.withLock { failedOnce.insert(key).inserted }
    }
}
#endif
