import XCTest
@testable import StackConnect

/// Repository settings of the three live adapters, over a stubbed
/// transport: what each read maps to (values, toggles, access: admin,
/// read-only token, not admin), the method, path and body of each write,
/// the answers checked (`.notApplied`), branch protection / protected
/// branches / branch policies, and the refusals mapped (`.missingScope`,
/// `.notAdmin`, `.planRequired`, `.rejected`).
final class CodeRepositorySettingsAdapterTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    private func object(of request: URLRequest?) throws -> [String: Any] {
        let data = try XCTUnwrap(request?.httpBody, "no body")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func assertThrows<T>(_ expected: Error, _ body: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await body()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(String(describing: error), String(describing: expected), file: file, line: line)
        }
    }

    func testTheLiveFactoryServesSettingsOnEveryHost() {
        for host in CodeHostKind.allCases {
            let credentials = CodeHostCredentials(host: host, token: "t", instanceURL: URL(string: "https://gitlab.example.com"), organization: "org")
            XCTAssertNotNil(LiveCodeHostProviderFactory().makeCapability((any CodeRepositorySettingsManaging).self, credentials: credentials),
                            "\(host)")
        }
    }

    // MARK: - GitHub

    private var github: GitHubCodeHostProvider { GitHubCodeHostProvider(token: "ghp_secret", transport: transport) }
    private let githubRepository = CodeHostFixtures.repository(.github, path: "octocat/hello", id: "1")

    private static func githubRepositoryJSON(admin: Bool = true, extra: String = "") -> String {
        """
        {"name":"hello","description":"Hi","homepage":"https://hello.dev","topics":["ios","swift"],"default_branch":"main",
         "visibility":"private","private":true,"archived":false,"is_template":false,"has_issues":true,"has_projects":false,
         "has_wiki":true,"allow_merge_commit":false,"allow_squash_merge":true,"allow_rebase_merge":true,"allow_auto_merge":true,
         "delete_branch_on_merge":true,"allow_update_branch":false,"allow_forking":true,"web_commit_signoff_required":false,
         "squash_merge_commit_title":"PR_TITLE","squash_merge_commit_message":"PR_BODY","merge_commit_title":"MERGE_MESSAGE",
         "merge_commit_message":"PR_TITLE","owner":{"type":"Organization"},
         "permissions":{"admin":\(admin),"maintain":true,"push":true,"triage":true,"pull":true},
         "security_and_analysis":{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"disabled"}}\(extra)}
        """
    }

    func testGitHubReadMapsTheSettingsTheTogglesAndAnAdmin() async throws {
        transport.on("/repos/octocat/hello", method: "GET", body: Self.githubRepositoryJSON())
        transport.on("/repos/octocat/hello/vulnerability-alerts", method: "GET", status: 204, body: "")
        transport.on("/repos/octocat/hello/rulesets", method: "GET",
                     body: #"[{"id":1,"enforcement":"active"},{"id":2,"enforcement":"disabled"},{"id":3,"enforcement":"active"}]"#)
        transport.on("/repos/octocat/hello/branches/main/protection", method: "GET", body: """
            {"required_pull_request_reviews":{"required_approving_review_count":2,"dismiss_stale_reviews":true},
             "required_status_checks":{"strict":true,"contexts":["build"]},"enforce_admins":{"enabled":false},
             "required_conversation_resolution":{"enabled":true},"allow_force_pushes":{"enabled":false},"allow_deletions":{"enabled":false},
             "required_linear_history":{"enabled":true}}
            """)

        let settings = try await github.repositorySettings(of: githubRepository)

        XCTAssertEqual(settings.access, .canEdit)
        XCTAssertEqual(settings.roleName, "Admin")
        XCTAssertEqual(settings.name, "hello")
        XCTAssertEqual(settings.homepage, "https://hello.dev")
        XCTAssertEqual(settings.topics, ["ios", "swift"])
        XCTAssertEqual(settings.visibility, .private)
        XCTAssertEqual(settings.flags[.issues], true)
        XCTAssertEqual(settings.flags[.projects], false)
        XCTAssertEqual(settings.flags[.forking], true, "Organization-owned private repository")
        XCTAssertEqual(settings.flags[.dependabotAlerts], true)
        XCTAssertEqual(settings.flags[.secretScanning], true)
        XCTAssertEqual(settings.flags[.pushProtection], false)
        XCTAssertNil(settings.flags[.discussions], "Not in the answer: not shown")
        XCTAssertEqual(settings.github?.merge.allowMergeCommit, false)
        XCTAssertEqual(settings.github?.merge.squashTitle, .pullRequestTitle)
        XCTAssertEqual(settings.github?.activeRulesets, 2)
        let protection = try XCTUnwrap(settings.github?.defaultBranchProtection)
        XCTAssertEqual(protection.requiredApprovals, 2)
        XCTAssertTrue(protection.requireStatusChecks)
        XCTAssertEqual(protection.statusChecks, ["build"])
        XCTAssertTrue(protection.requireLinearHistory)
    }

    func testGitHubNonAdminIsNotAdminAndReadsNothingElse() async throws {
        transport.on("/repos/octocat/hello", method: "GET", body: Self.githubRepositoryJSON(admin: false))

        let settings = try await github.repositorySettings(of: githubRepository)

        XCTAssertEqual(settings.access, .notAdmin)
        XCTAssertEqual(settings.roleName, "Maintain")
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testGitHubPlanLimitOnProtectionAndRulesetsMarksOnlyTheProtectionSection() async throws {
        let plan = #"{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","documentation_url":"https://docs.github.com/rest/branches/branch-protection#get-branch-protection","status":"403"}"#
        transport.on("/repos/octocat/hello", method: "GET", headers: ["X-OAuth-Scopes": "repo, admin:repo_hook"], body: Self.githubRepositoryJSON())
        transport.on("/repos/octocat/hello/vulnerability-alerts", method: "GET", status: 204, body: "")
        transport.on("/repos/octocat/hello/rulesets", method: "GET", status: 403, body: plan)
        transport.on("/repos/octocat/hello/branches/main/protection", method: "GET", status: 403, body: plan)

        let settings = try await github.repositorySettings(of: githubRepository)

        XCTAssertEqual(settings.access, .canEdit, "A plan limit is neither the token nor the role")
        XCTAssertEqual(settings.github?.protectionNeedsPaidPlan, true)
        XCTAssertNil(settings.github?.defaultBranchProtection)
        XCTAssertNil(settings.github?.activeRulesets)
        XCTAssertEqual(settings.flags[.dependabotAlerts], true, "The other reads still map")
    }

    func testGitHubPlan403IsClassifiedApartFromScopeAndArchive() {
        func classify(_ message: String) -> String {
            String(describing: GitHubCodeHostProvider.classifySettingsRefusal(status: 403, message: message, data: Data()))
        }
        XCTAssertEqual(classify("Upgrade to GitHub Pro or make this repository public to enable this feature."),
                       String(describing: CodeRepositorySettingsError.planRequired as Error?))
        XCTAssertEqual(classify("Resource not accessible by personal access token"), String(describing: CodeHostError.missingScope as Error?))
        XCTAssertEqual(classify("Repository was archived so is read-only."),
                       String(describing: CodeRepositorySettingsError.rejected(hostMessage: "Repository was archived so is read-only.") as Error?))
    }

    func testGitHubClassicTokenWithoutRepoOnlyReads() {
        XCTAssertFalse(GitHubCodeHostProvider.scopesAllowSettings("read:org, notifications", isPublic: false))
        XCTAssertFalse(GitHubCodeHostProvider.scopesAllowSettings("public_repo", isPublic: false))
        XCTAssertTrue(GitHubCodeHostProvider.scopesAllowSettings("public_repo", isPublic: true))
        XCTAssertTrue(GitHubCodeHostProvider.scopesAllowSettings("repo, workflow", isPublic: false))
    }

    func testGitHubToggleIsOnePatchAndItsAnswerIsChecked() async throws {
        transport.on("/repos/octocat/hello", method: "PATCH", body: Self.githubRepositoryJSON(), bodyContains: "has_wiki")
        try await github.apply(.flag(.wiki, true), to: githubRepository)
        XCTAssertEqual(try object(of: transport.requests(to: "/repos/octocat/hello").last) as NSDictionary, ["has_wiki": true] as NSDictionary)

        // The answer kept the old value: GitHub ignored the field.
        await assertThrows(CodeRepositorySettingsError.notApplied) {
            try await github.apply(.flag(.wiki, false), to: githubRepository)
        }
    }

    func testGitHubSecurityTogglesAreNestedAndDependabotHasItsOwnEndpoint() async throws {
        transport.on("/repos/octocat/hello", method: "PATCH", body: Self.githubRepositoryJSON())
        transport.on("/repos/octocat/hello/vulnerability-alerts", method: "PUT", status: 204, body: "")
        transport.on("/repos/octocat/hello/vulnerability-alerts", method: "DELETE", status: 204, body: "")

        try await github.apply(.flag(.pushProtection, false), to: githubRepository)
        let sent = try object(of: transport.requests(to: "/repos/octocat/hello").last)
        let security = try XCTUnwrap(sent["security_and_analysis"] as? [String: Any])
        XCTAssertEqual((security["secret_scanning_push_protection"] as? [String: String])?["status"], "disabled")

        try await github.apply(.flag(.dependabotAlerts, true), to: githubRepository)
        try await github.apply(.flag(.dependabotAlerts, false), to: githubRepository)
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/vulnerability-alerts").map(\.httpMethod), ["PUT", "DELETE"])
    }

    func testGitHubTopicsReplaceTheList() async throws {
        transport.on("/repos/octocat/hello/topics", method: "PUT", body: #"{"names":["ios"]}"#)
        try await github.apply(.topics(["ios", "swiftui"]), to: githubRepository)
        XCTAssertEqual(try object(of: transport.requests.last)["names"] as? [String], ["ios", "swiftui"])
    }

    func testGitHubMergeOptionsAreSentAsAValidCombination() async throws {
        transport.on("/repos/octocat/hello", method: "PATCH", body: Self.githubRepositoryJSON())
        var merge = GitHubMergeOptions(allowMergeCommit: true, allowSquashMerge: false, allowRebaseMerge: true)
        merge.squashTitle = .commitOrPullRequestTitle
        merge.squashMessage = .pullRequestBody
        merge.mergeTitle = .mergeMessage
        merge.mergeMessage = .blank

        try await github.apply(.gitHubMerge(merge), to: githubRepository)

        let sent = try object(of: transport.requests.last)
        XCTAssertEqual(sent["allow_squash_merge"] as? Bool, false)
        XCTAssertEqual(sent["squash_merge_commit_title"] as? String, "COMMIT_OR_PR_TITLE")
        XCTAssertEqual(sent["squash_merge_commit_message"] as? String, "COMMIT_MESSAGES", "Commit-or-PR title takes the commit messages")
        XCTAssertEqual(sent["merge_commit_title"] as? String, "MERGE_MESSAGE")
        XCTAssertEqual(sent["merge_commit_message"] as? String, "PR_TITLE", "The default merge message goes with the PR title")
    }

    func testGitHubForbiddenIsAMissingScopeAndArchivedIsRejected() async {
        transport.on("/repos/octocat/hello", method: "PATCH", status: 403, body: #"{"message":"Repository was archived so is read-only."}"#,
                     bodyContains: "description")
        transport.on("/repos/octocat/hello", method: "PATCH", status: 403, body: #"{"message":"Resource not accessible by personal access token"}"#)

        await assertThrows(CodeRepositorySettingsError.rejected(hostMessage: "Repository was archived so is read-only.")) {
            try await github.apply(.description("New"), to: githubRepository)
        }
        await assertThrows(CodeHostError.missingScope) {
            try await github.apply(.name("renamed"), to: githubRepository)
        }
    }

    func testGitHubUnprotectedBranchIsNilAndAFreePrivateRepositoryNeedsAPlan() async throws {
        transport.on("/repos/octocat/hello/branches/dev/protection", method: "GET", status: 404, body: #"{"message":"Branch not protected"}"#)
        transport.on("/repos/octocat/hello/branches/main/protection", method: "GET", status: 403,
                     body: #"{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature."}"#)

        let rules = try await github.branchRules(for: "dev", in: githubRepository)
        XCTAssertNil(rules)
        await assertThrows(CodeRepositorySettingsError.planRequired) {
            try await github.branchRules(for: "main", in: githubRepository)
        }
    }

    func testGitHubProtectionPutSendsEveryRequiredKey() async throws {
        transport.on("/repos/octocat/hello/branches/release/1/protection", method: "PUT", body: "{}")
        var protection = GitHubBranchProtection(branch: "release/1")
        protection.requiredApprovals = 9
        protection.requireStatusChecks = false
        protection.allowForcePushes = true
        protection.restrictions = GitHubPushRestrictions(users: ["octocat"], teams: [], apps: [])

        _ = try await github.saveBranchRules(.github(protection), in: githubRepository)

        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url?.absoluteString.contains("release%2F1"), true)
        let sent = try object(of: request)
        XCTAssertTrue(sent["required_status_checks"] is NSNull)
        XCTAssertEqual(sent["enforce_admins"] as? Bool, false)
        XCTAssertEqual(sent["allow_force_pushes"] as? Bool, true)
        let reviews = try XCTUnwrap(sent["required_pull_request_reviews"] as? [String: Any])
        XCTAssertEqual(reviews["required_approving_review_count"] as? Int, 6, "Capped at 6")
        XCTAssertEqual((sent["restrictions"] as? [String: Any])?["users"] as? [String], ["octocat"], "Kept as read")
    }

    func testGitHubRemoveProtectionIsADelete() async throws {
        transport.on("/repos/octocat/hello/branches/main/protection", method: "DELETE", status: 204, body: "")
        try await github.removeBranchRules(for: "main", in: githubRepository)
        XCTAssertEqual(transport.requests.last?.httpMethod, "DELETE")
    }

    // MARK: - GitLab

    private var gitlab: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)
    }
    private let gitlabRepository = CodeHostFixtures.repository(.gitlab, path: "mobile/app", id: "42")

    private static func gitlabProjectJSON(level: Int = 40) -> String {
        """
        {"name":"app","description":"Mobile","topics":["ios"],"default_branch":"main","visibility":"internal","archived":false,
         "issues_access_level":"enabled","merge_requests_access_level":"enabled","wiki_access_level":"private",
         "builds_access_level":"disabled","container_registry_access_level":"disabled","merge_method":"rebase_merge",
         "squash_option":"default_on","only_allow_merge_if_pipeline_succeeds":true,"allow_merge_on_skipped_pipeline":false,
         "only_allow_merge_if_all_discussions_are_resolved":true,"remove_source_branch_after_merge":true,"autoclose_referenced_issues":false,
         "permissions":{"project_access":{"access_level":\(level)},"group_access":null}}
        """
    }

    func testGitLabReadMapsAccessLevelsMergeOptionsAndProtectedBranches() async throws {
        transport.on("/api/v4/projects/42", method: "GET", body: Self.gitlabProjectJSON())
        transport.on("/api/v4/personal_access_tokens/self", body: #"{"scopes":["api"]}"#)
        transport.on("/api/v4/projects/42/protected_branches", method: "GET", body: """
            [{"name":"main","push_access_levels":[{"access_level":40},{"access_level":30,"user_id":7}],
              "merge_access_levels":[{"access_level":30}],"allow_force_push":false},
             {"name":"release/*","push_access_levels":[{"access_level":0}],"merge_access_levels":[{"access_level":40}],"allow_force_push":true}]
            """)
        transport.on("/api/v4/projects/42/approval_rules", status: 403, body: #"{"message":"403 Forbidden"}"#)

        let settings = try await gitlab.repositorySettings(of: gitlabRepository)

        XCTAssertEqual(settings.access, .canEdit)
        XCTAssertEqual(settings.roleName, "Maintainer")
        XCTAssertFalse(settings.canArchive, "Owner only")
        XCTAssertEqual(settings.visibility, .internal)
        XCTAssertNil(settings.homepage)
        let details = try XCTUnwrap(settings.gitlab)
        XCTAssertEqual(details.features[.wiki], .private)
        XCTAssertEqual(details.features[.builds], .disabled)
        XCTAssertNil(details.features[.packageRegistry], "Not in the answer")
        XCTAssertEqual(details.mergeMethod, .rebaseMerge)
        XCTAssertEqual(details.squashOption, .defaultOn)
        XCTAssertEqual(details.approvals, .premiumOnly)
        XCTAssertEqual(details.protectedBranches, [
            GitLabProtectedBranch(name: "main", pushAccess: .maintainers, mergeAccess: .developers, allowForcePush: false),
            GitLabProtectedBranch(name: "release/*", pushAccess: .noOne, mergeAccess: .maintainers, allowForcePush: true)
        ])
        XCTAssertEqual(settings.flags[.pipelineMustSucceed], true)
        XCTAssertEqual(settings.flags[.autocloseIssues], false)
    }

    func testGitLabReadOnlyTokenAndDeveloperRole() {
        let wire = { (level: Int) in
            try! JSONDecoder().decode(GitLabProjectSettingsWire.self, from: Data(Self.gitlabProjectJSON(level: level).utf8))
        }
        XCTAssertEqual(GitLabCodeHostProvider.map(wire(40), scopes: ["read_api"], protectedBranches: [], approvals: .premiumOnly).access,
                       .readOnlyToken)
        let developer = GitLabCodeHostProvider.map(wire(30), scopes: ["api"], protectedBranches: [], approvals: .premiumOnly)
        XCTAssertEqual(developer.access, .notAdmin)
        XCTAssertEqual(developer.roleName, "Developer")
        XCTAssertTrue(GitLabCodeHostProvider.map(wire(50), scopes: nil, protectedBranches: [], approvals: .available(rules: 1)).canArchive)
    }

    func testGitLabAnswerWithoutPermissionsIsUnknownAndKeepsEditing() throws {
        // The answer without `permissions` (renamed, so the key is unknown).
        let json = Self.gitlabProjectJSON().replacingOccurrences(of: #""permissions":"#, with: #""unused_permissions":"#)
        let wire = try JSONDecoder().decode(GitLabProjectSettingsWire.self, from: Data(json.utf8))
        XCTAssertNil(wire.accessLevel)
        XCTAssertEqual(GitLabCodeHostProvider.map(wire, scopes: nil, protectedBranches: [], approvals: .premiumOnly).access, .canEdit,
                       "An unknown role never locks the screen: the write decides")
    }

    func testGitLabMaintainerOfTheGroupCountsOverAGuestProjectRole() throws {
        let json = Self.gitlabProjectJSON(level: 10).replacingOccurrences(of: #""group_access":null"#,
                                                                         with: #""group_access":{"access_level":40}"#)
        let wire = try JSONDecoder().decode(GitLabProjectSettingsWire.self, from: Data(json.utf8))
        XCTAssertEqual(GitLabCodeHostProvider.map(wire, scopes: ["api"], protectedBranches: [], approvals: .premiumOnly).access, .canEdit)
    }

    func testGitLabChangeIsOnePutAndArchiveHasItsEndpoint() async throws {
        transport.on("/api/v4/projects/42", method: "PUT", body: Self.gitlabProjectJSON())
        transport.on("/api/v4/projects/42/archive", method: "POST", status: 201, body: Self.gitlabProjectJSON())

        try await gitlab.apply(.gitLabAccess(.wiki, .private), to: gitlabRepository)
        XCTAssertEqual(try object(of: transport.requests.last) as NSDictionary, ["wiki_access_level": "private"] as NSDictionary)
        try await gitlab.apply(.topics(["ios", "kmp"]), to: gitlabRepository)
        XCTAssertEqual(try object(of: transport.requests.last)["topics"] as? [String], ["ios", "kmp"])
        try await gitlab.apply(.archived(true), to: gitlabRepository)
        XCTAssertEqual(transport.requests.last?.url?.path, "/api/v4/projects/42/archive")

        await assertThrows(CodeRepositorySettingsError.notApplied) {
            try await gitlab.apply(.gitLabMergeMethod(.fastForward), to: gitlabRepository)
        }
    }

    func testGitLabForbiddenIsAScopeOrARole() async {
        transport.on("/api/v4/projects/42", method: "PUT", status: 403, body: #"{"error":"insufficient_scope"}"#, bodyContains: "name")
        transport.on("/api/v4/projects/42", method: "PUT", status: 403, body: #"{"message":"403 Forbidden"}"#)

        await assertThrows(CodeHostError.missingScope) { try await gitlab.apply(.name("x"), to: gitlabRepository) }
        await assertThrows(CodeRepositorySettingsError.notAdmin) { try await gitlab.apply(.flag(.removeSourceBranch, true), to: gitlabRepository) }
    }

    func testGitLabSavingAProtectedBranchUnprotectsAndProtectsAgain() async throws {
        transport.on("/api/v4/projects/42/protected_branches/release/*", method: "DELETE", status: 404, body: #"{"message":"404 Not found"}"#)
        transport.on("/api/v4/projects/42/protected_branches", method: "POST", status: 201, body: """
            {"name":"release/*","push_access_levels":[{"access_level":30}],"merge_access_levels":[{"access_level":40}],"allow_force_push":true}
            """)

        let saved = try await gitlab.saveBranchRules(
            .gitlab(GitLabProtectedBranch(name: "release/*", pushAccess: .developers, mergeAccess: .maintainers, allowForcePush: true)),
            in: gitlabRepository)

        XCTAssertEqual(transport.requests.map(\.httpMethod), ["DELETE", "POST"])
        XCTAssertEqual(try object(of: transport.requests.last) as NSDictionary,
                       ["name": "release/*", "push_access_level": 30, "merge_access_level": 40, "allow_force_push": true] as NSDictionary)
        XCTAssertEqual(saved, .gitlab(GitLabProtectedBranch(name: "release/*", pushAccess: .developers, mergeAccess: .maintainers,
                                                            allowForcePush: true)))
    }

    // MARK: - Azure DevOps

    private var azure: AzureDevOpsCodeHostProvider { AzureDevOpsCodeHostProvider(token: "pat", organization: "org", transport: transport) }
    private let azureRepository = CodeHostFixtures.repository(.azureDevOps, path: "org/Mobile/app", id: "repo-guid")
    private let repoPath = "/org/Mobile/_apis/git/repositories/repo-guid"
    private let policiesPath = "/org/Mobile/_apis/git/policy/configurations"
    private let policyPath = "/org/Mobile/_apis/policy/configurations"

    private static let policiesJSON = """
        {"value":[
         {"id":1,"type":{"id":"FA4E907D-C16B-4A4C-9DFA-4906E5D171DD","displayName":"Minimum number of reviewers"},"isEnabled":true,"isBlocking":true,
          "settings":{"minimumApproverCount":2,"creatorVoteCounts":false,"resetOnSourcePush":true,
                      "scope":[{"repositoryId":"repo-guid","refName":"refs/heads/main","matchKind":"exact"}]}},
         {"id":2,"type":{"id":"40e92b44-2fe1-4dd6-b3d8-74a9c21d0c6e"},"isEnabled":true,"isBlocking":true,
          "settings":{"scope":[{"repositoryId":"repo-guid","refName":"refs/heads/main","matchKind":"exact"},
                               {"repositoryId":"repo-guid","refName":"refs/heads/develop","matchKind":"exact"}]}},
         {"id":3,"type":{"id":"0609b952-1397-4640-95ec-e00a01b2c241"},"isEnabled":true,"isBlocking":false,
          "settings":{"buildDefinitionId":5,"displayName":"iOS CI","validDuration":720,
                      "scope":[{"repositoryId":"repo-guid","refName":"refs/heads/main","matchKind":"exact"}]}},
         {"id":4,"type":{"id":"7ed39669-655c-494e-b4a0-a08b4da0fcce"},"isEnabled":true,"isBlocking":true,
          "settings":{"enforceConsistentCase":true,"scope":[{"repositoryId":"repo-guid"}]}},
         {"id":5,"type":{"id":"40e92b44-2fe1-4dd6-b3d8-74a9c21d0c6e"},"isEnabled":true,"isBlocking":true,
          "settings":{"scope":[{"repositoryId":"other-repo","refName":"refs/heads/main","matchKind":"exact"}]}}
        ]}
        """

    func testAzureReadMapsTheRepositoryAndItsOwnPolicies() async throws {
        transport.on(repoPath, method: "GET", body: #"{"id":"repo-guid","name":"app","defaultBranch":"refs/heads/main","isDisabled":false}"#)
        transport.on(policiesPath, method: "GET", body: Self.policiesJSON)

        let settings = try await azure.repositorySettings(of: azureRepository)

        XCTAssertEqual(settings.name, "app")
        XCTAssertEqual(settings.defaultBranch, "main")
        XCTAssertNil(settings.description)
        XCTAssertNil(settings.visibility)
        XCTAssertEqual(settings.flags[.caseEnforcement], true)
        XCTAssertEqual(settings.azure?.policies.map(\.id), [1, 2, 3, 4], "Another repository's policy is left out")
        XCTAssertEqual(settings.azure?.branchesWithPolicies, ["main", "develop"])
        XCTAssertEqual(transport.requests(to: policiesPath).first?.queryValue("repositoryId"), "repo-guid")

        let main = AzureBranchPolicies(branch: "main", configurations: settings.azure?.policies ?? [])
        XCTAssertTrue(main.requireMinimumReviewers)
        XCTAssertEqual(main.minimumReviewers, 2)
        XCTAssertTrue(main.resetOnSourcePush)
        XCTAssertTrue(main.requireLinkedWorkItems)
        XCTAssertFalse(main.requireCommentResolution)
        XCTAssertEqual(main.builds, [AzureBuildPolicy(id: 3, displayName: "iOS CI", isEnabled: true, isBlocking: false, validDuration: 720)])
    }

    func testAzureRepositoryChangesArePatches() async throws {
        transport.on(repoPath, method: "PATCH", body: #"{"id":"repo-guid","name":"app"}"#)

        try await azure.apply(.defaultBranch("develop"), to: azureRepository)
        XCTAssertEqual(try object(of: transport.requests.last) as NSDictionary, ["defaultBranch": "refs/heads/develop"] as NSDictionary)
        try await azure.apply(.archived(true), to: azureRepository)
        XCTAssertEqual(try object(of: transport.requests.last) as NSDictionary, ["isDisabled": true] as NSDictionary)
    }

    func testAzureForbiddenIsNotAdminAndUnauthorizedIsAMissingScope() async {
        transport.on(repoPath, method: "PATCH", status: 403, body: #"{"message":"TF401027: You need the Git 'ManageRepository' permission"}"#,
                     bodyContains: "name")
        transport.on(repoPath, method: "PATCH", status: 401, body: "")

        await assertThrows(CodeRepositorySettingsError.notAdmin) { try await azure.apply(.name("x"), to: azureRepository) }
        await assertThrows(CodeHostError.missingScope) { try await azure.apply(.archived(true), to: azureRepository) }
    }

    func testAzureSavingBranchPoliciesUpdatesCreatesAndRemovesEachPolicy() async throws {
        transport.on(policiesPath, method: "GET", body: Self.policiesJSON)
        transport.on("\(policyPath)/1", method: "PUT", body: "{}")
        transport.on("\(policyPath)/2", method: "PUT", body: "{}")
        transport.on("\(policyPath)/3", method: "PUT", body: "{}")
        transport.on(policyPath, method: "POST", body: "{}")

        var wanted = AzureBranchPolicies(branch: "main", configurations: try await azure.policyConfigurations(azureRepository))
        wanted.minimumReviewers = 3
        wanted.requireLinkedWorkItems = false
        wanted.requireCommentResolution = true
        wanted.builds[0].isBlocking = true

        _ = try await azure.saveBranchRules(.azure(wanted), in: azureRepository)

        let reviewers = try object(of: transport.requests(to: "\(policyPath)/1").first)
        XCTAssertEqual((reviewers["settings"] as? [String: Any])?["minimumApproverCount"] as? Int, 3)
        XCTAssertEqual(reviewers["id"] as? Int, 1)

        // The work item policy also covers `develop`: only `main` is dropped.
        let workItems = try object(of: transport.requests(to: "\(policyPath)/2").first)
        let scopes = try XCTUnwrap((workItems["settings"] as? [String: Any])?["scope"] as? [[String: Any]])
        XCTAssertEqual(scopes.compactMap { $0["refName"] as? String }, ["refs/heads/develop"])

        let created = try object(of: transport.requests(to: policyPath).first { $0.httpMethod == "POST" })
        XCTAssertEqual((created["type"] as? [String: Any])?["id"] as? String, AzurePolicyType.commentRequirements)
        let createdScope = try XCTUnwrap((created["settings"] as? [String: Any])?["scope"] as? [[String: Any]])
        XCTAssertEqual(createdScope.first?["refName"] as? String, "refs/heads/main")
        XCTAssertEqual(createdScope.first?["matchKind"] as? String, "exact")

        let build = try object(of: transport.requests(to: "\(policyPath)/3").first)
        XCTAssertEqual(build["isBlocking"] as? Bool, true)
        XCTAssertEqual((build["settings"] as? [String: Any])?["buildDefinitionId"] as? Int, 5, "Unknown settings sent back")
    }

    // MARK: Azure DevOps: permissions checked up front

    private let permissionsPath = "/org/_apis/permissions/2e9eb7ed-3c0a-47d4-87c1-0ffdd275fd87"
    private static let repositoryWithProjectJSON =
        #"{"id":"repo-guid","name":"app","defaultBranch":"refs/heads/main","isDisabled":false,"project":{"id":"proj-guid","name":"Mobile"}}"#

    private func stubPermissions(rename: Bool?, editPolicies: Bool?, disable: Bool?) {
        for (bit, allowed) in [(1024, rename), (2048, editPolicies), (512, disable)] {
            if let allowed {
                transport.on("\(permissionsPath)/\(bit)", method: "GET", body: #"{"count":1,"value":[\#(allowed)]}"#)
            } else {
                transport.on("\(permissionsPath)/\(bit)", method: "GET", status: 401, body: "")
            }
        }
    }

    func testAzureEveryPermissionAllowedEditsEverything() async throws {
        transport.on(repoPath, method: "GET", body: Self.repositoryWithProjectJSON)
        transport.on(policiesPath, method: "GET", body: Self.policiesJSON)
        stubPermissions(rename: true, editPolicies: true, disable: true)

        let settings = try await azure.repositorySettings(of: azureRepository)

        XCTAssertEqual(settings.access, .canEdit)
        XCTAssertEqual(settings.deniedPermissions, [])
        let check = try XCTUnwrap(transport.requests(to: "\(permissionsPath)/2048").first)
        XCTAssertEqual(check.queryValue("tokens"), "repoV2/proj-guid/repo-guid")
        XCTAssertEqual(check.queryValue("api-version"), "7.1")
    }

    func testAzureWithoutEditPoliciesLocksOnlyThoseRows() async throws {
        transport.on(repoPath, method: "GET", body: Self.repositoryWithProjectJSON)
        transport.on(policiesPath, method: "GET", body: Self.policiesJSON)
        stubPermissions(rename: true, editPolicies: false, disable: true)

        let settings = try await azure.repositorySettings(of: azureRepository)

        XCTAssertEqual(settings.access, .canEdit)
        XCTAssertEqual(settings.deniedPermissions, [.editPolicies])
    }

    func testAzureWithNoPermissionIsNotAdmin() async throws {
        transport.on(repoPath, method: "GET", body: Self.repositoryWithProjectJSON)
        transport.on(policiesPath, method: "GET", body: Self.policiesJSON)
        stubPermissions(rename: false, editPolicies: false, disable: false)

        let settings = try await azure.repositorySettings(of: azureRepository)

        XCTAssertEqual(settings.access, .notAdmin)
    }

    func testAzurePermissionCheckThatFailsIsUnknownAndNeverLocks() async throws {
        transport.on(repoPath, method: "GET", body: Self.repositoryWithProjectJSON)
        transport.on(policiesPath, method: "GET", body: Self.policiesJSON)
        stubPermissions(rename: nil, editPolicies: nil, disable: false)

        let settings = try await azure.repositorySettings(of: azureRepository)

        XCTAssertEqual(settings.access, .canEdit, "A refused check (the PAT's scope) is unknown, not a denial")
        XCTAssertEqual(settings.deniedPermissions, [.disable])
    }

    func testAzureWithoutProjectIdSkipsTheCheck() async throws {
        transport.on(repoPath, method: "GET", body: #"{"id":"repo-guid","name":"app","defaultBranch":"refs/heads/main"}"#)
        transport.on(policiesPath, method: "GET", body: Self.policiesJSON)

        let settings = try await azure.repositorySettings(of: azureRepository)

        XCTAssertEqual(settings.access, .canEdit)
        XCTAssertTrue(transport.requests.filter { $0.url?.path.hasPrefix(permissionsPath) == true }.isEmpty)
    }

    func testAzureAccessMapping() {
        XCTAssertEqual(AzureDevOpsCodeHostProvider.access(allowed: [:]).access, .canEdit)
        XCTAssertEqual(AzureDevOpsCodeHostProvider.access(allowed: [.rename: false]).denied, [.rename])
        XCTAssertEqual(AzureDevOpsCodeHostProvider.access(allowed: [.rename: false, .editPolicies: false, .disable: false]).access, .notAdmin)
        XCTAssertEqual(AzureDevOpsCodeHostProvider.access(allowed: [.rename: false, .editPolicies: false]).access, .canEdit,
                       "A permission left unknown keeps the screen editable")
    }
}
