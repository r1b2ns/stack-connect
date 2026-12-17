import XCTest
@testable import StackConnect

/// Star, watch and fork of the three live adapters (plan
/// `code-repositories-and-feed.md`, phase 4): method, path and body of each
/// write, the fork destinations, the fork readiness, and the error mapping
/// (403 → `.missingScope`), over a stubbed transport.
final class CodeDiscoveryWritingAdapterTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    private func body(of request: URLRequest?) throws -> [String: Any] {
        let data = try XCTUnwrap(request?.httpBody, "no body")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testTheLiveFactoryServesADiscoveryWriterForEveryHost() {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let credentials = CodeHostCredentials(host: host, token: "t", instanceURL: URL(string: "https://gitlab.example.com"), organization: "org")
            XCTAssertNotNil(LiveCodeHostProviderFactory().makeCapability((any CodeRepositoryDiscoveryWriting).self, credentials: credentials),
                            "\(host)")
        }
    }

    // MARK: - GitHub

    private var github: GitHubCodeHostProvider { GitHubCodeHostProvider(token: "ghp_secret", transport: transport) }
    private let githubRepository = CodeHostFixtures.repository(.github, path: "octocat/hello", id: "1")

    func testGitHubStarIsAPutAndUnstarADelete() async throws {
        transport.on("/user/starred/octocat/hello", method: "PUT", status: 204, body: "")
        transport.on("/user/starred/octocat/hello", method: "DELETE", status: 204, body: "")

        try await github.setStarred(true, repository: githubRepository)
        try await github.setStarred(false, repository: githubRepository)

        XCTAssertEqual(transport.requests(to: "/user/starred/octocat/hello").map(\.httpMethod), ["PUT", "DELETE"])
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer ghp_secret")
    }

    func testGitHubWatchSubscribesAndUnwatchDeletesTheSubscription() async throws {
        let path = "/repos/octocat/hello/subscription"
        transport.on(path, method: "PUT", body: #"{"subscribed":true,"ignored":false}"#)
        transport.on(path, method: "DELETE", status: 204, body: "")

        try await github.setWatching(true, repository: githubRepository)
        try await github.setWatching(false, repository: githubRepository)

        let requests = transport.requests(to: path)
        XCTAssertEqual(requests.map(\.httpMethod), ["PUT", "DELETE"])
        let sent = try body(of: requests.first)
        XCTAssertEqual(sent["subscribed"] as? Bool, true)
        XCTAssertEqual(sent["ignored"] as? Bool, false)
        XCTAssertNil(requests.last?.httpBody)
    }

    func testGitHubAReadOnlyTokenIsAMissingScope() async {
        transport.on("/user/starred/octocat/hello", method: "PUT", status: 403, body: #"{"message":"Resource not accessible by personal access token"}"#)

        do {
            try await github.setStarred(true, repository: githubRepository)
            XCTFail("Expected a missing scope")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    func testGitHubDestinationsAreTheUserThenTheOrganizationsWithTheOwnerDisabled() async throws {
        transport.on("/user", body: #"{"login":"octocat","name":"The Octocat"}"#)
        transport.on("/user/orgs", body: #"[{"login":"octo-org"},{"login":"other-org"}]"#)

        let destinations = try await github.forkDestinations(for: githubRepository)

        XCTAssertEqual(destinations.map(\.name), ["octocat", "octo-org", "other-org"])
        XCTAssertEqual(destinations.map(\.kind), [.personal, .organization, .organization])
        XCTAssertEqual(destinations.map(\.isDisabled), [true, false, false], "GitHub doesn't fork into the owner")
        XCTAssertNil(destinations[0].namespace, "The personal account is the default")
        XCTAssertEqual(destinations[1].namespace, "octo-org")
        XCTAssertEqual(transport.requests(to: "/user/orgs").first?.queryValue("per_page"), "100")
    }

    func testGitHubForkPostsTheOrganizationNameAndDefaultBranchOnly() async throws {
        transport.on("/repos/octocat/hello/forks", method: "POST", status: 202, body: """
        {"id":99,"name":"hello-fork","full_name":"octo-org/hello-fork","default_branch":"main","private":false,
         "html_url":"https://github.com/octo-org/hello-fork"}
        """)

        let fork = try await github.fork(githubRepository, into: "octo-org", name: "hello-fork", defaultBranchOnly: true)

        XCTAssertEqual(fork.fullPath, "octo-org/hello-fork")
        XCTAssertEqual(fork.externalId, "99")
        let sent = try body(of: transport.requests(to: "/repos/octocat/hello/forks").first)
        XCTAssertEqual(sent["organization"] as? String, "octo-org")
        XCTAssertEqual(sent["name"] as? String, "hello-fork")
        XCTAssertEqual(sent["default_branch_only"] as? Bool, true)
    }

    func testGitHubForkIntoTheUserSendsNoOrganization() async throws {
        transport.on("/repos/octocat/hello/forks", method: "POST", status: 202, body: #"{"id":5,"name":"hello","full_name":"me/hello"}"#)

        _ = try await github.fork(githubRepository, into: nil, name: nil, defaultBranchOnly: false)

        let sent = try body(of: transport.requests(to: "/repos/octocat/hello/forks").first)
        XCTAssertNil(sent["organization"])
        XCTAssertNil(sent["name"])
        XCTAssertEqual(sent["default_branch_only"] as? Bool, false)
    }

    func testGitHubForkReadinessWaitsForTheRepositoryToExist() async throws {
        let fork = CodeHostFixtures.repository(.github, path: "octo-org/hello", id: "99")
        transport.on("/repos/octo-org/hello", status: 404, body: #"{"message":"Not Found"}"#)
        let creating = try await github.forkReadiness(of: fork)
        XCTAssertEqual(creating, .creating)

        transport = StubCodeHostTransport()
        transport.on("/repos/octo-org/hello", body: #"{"id":99,"name":"hello","full_name":"octo-org/hello","default_branch":"main"}"#)
        let ready = try await github.forkReadiness(of: fork)
        guard case .ready(let repository) = ready else { return XCTFail("Expected ready, got \(ready)") }
        XCTAssertEqual(repository.defaultBranch, "main")
    }

    // MARK: - GitLab

    private var gitlab: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.example.com")!, transport: transport)
    }
    private let gitlabRepository = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/app", id: "42")

    func testGitLabStarAndUnstarArePostsAndAlreadyDoneIsFine() async throws {
        transport.on("/api/v4/projects/42/star", method: "POST", status: 201, body: "{}")
        transport.on("/api/v4/projects/42/unstar", method: "POST", status: 304, body: "")

        try await gitlab.setStarred(true, repository: gitlabRepository)
        try await gitlab.setStarred(false, repository: gitlabRepository)

        XCTAssertEqual(transport.requests(to: "/api/v4/projects/42/star").first?.httpMethod, "POST")
        XCTAssertEqual(transport.requests(to: "/api/v4/projects/42/unstar").first?.httpMethod, "POST")
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "glpat-secret")
    }

    func testGitLabWatchSetsTheNotificationLevelAndUnwatchGoesBackToGlobal() async throws {
        let path = "/api/v4/projects/42/notification_settings"
        transport.on(path, method: "PUT", body: #"{"level":"watch"}"#)

        try await gitlab.setWatching(true, repository: gitlabRepository)
        try await gitlab.setWatching(false, repository: gitlabRepository)

        let requests = transport.requests(to: path)
        XCTAssertEqual(requests.map(\.httpMethod), ["PUT", "PUT"])
        XCTAssertEqual(try body(of: requests[0])["level"] as? String, "watch")
        XCTAssertEqual(try body(of: requests[1])["level"] as? String, "global")
    }

    func testGitLabAReadApiTokenIsAMissingScope() async {
        transport.on("/api/v4/projects/42/star", method: "POST", status: 403, body: #"{"error":"insufficient_scope"}"#)

        do {
            try await gitlab.setStarred(true, repository: gitlabRepository)
            XCTFail("Expected a missing scope")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    func testGitLabDestinationsAreTheNamespaceThenTheGroupsMarkingTheSource() async throws {
        transport.on("/api/v4/user", body: #"{"username":"jordan","name":"Jordan"}"#)
        transport.on("/api/v4/groups", body: #"[{"id":1,"full_path":"northwind/mobile"},{"id":2,"full_path":"northwind/platform"}]"#)

        let destinations = try await gitlab.forkDestinations(for: gitlabRepository)

        XCTAssertEqual(destinations.map(\.id), ["jordan", "northwind/mobile", "northwind/platform"])
        XCTAssertEqual(destinations.map(\.kind), [.personal, .group, .group])
        XCTAssertEqual(destinations.map(\.isSource), [false, true, false])
        XCTAssertFalse(destinations.contains(where: \.isDisabled))
        XCTAssertEqual(transport.requests(to: "/api/v4/groups").first?.queryValue("min_access_level"), "30")
    }

    func testGitLabForkPostsTheNamespacePathNameAndOnlyTheDefaultBranch() async throws {
        transport.on("/api/v4/projects/42/fork", method: "POST", status: 201, body: """
        {"id":77,"name":"App Fork","path_with_namespace":"northwind/platform/app-fork","default_branch":"main","import_status":"scheduled"}
        """)

        let fork = try await gitlab.fork(gitlabRepository, into: "northwind/platform", name: "App Fork", defaultBranchOnly: true)

        XCTAssertEqual(fork.externalId, "77")
        XCTAssertEqual(fork.fullPath, "northwind/platform/app-fork")
        let sent = try body(of: transport.requests(to: "/api/v4/projects/42/fork").first)
        XCTAssertEqual(sent["namespace_path"] as? String, "northwind/platform")
        XCTAssertEqual(sent["name"] as? String, "App Fork")
        XCTAssertEqual(sent["path"] as? String, "app-fork")
        XCTAssertEqual(sent["branches"] as? String, "main")
    }

    func testGitLabForkIntoTheUserWithAllBranchesSendsNeither() async throws {
        transport.on("/api/v4/projects/42/fork", method: "POST", status: 201, body: #"{"id":78,"name":"app","path_with_namespace":"jordan/app"}"#)

        _ = try await gitlab.fork(gitlabRepository, into: nil, name: nil, defaultBranchOnly: false)

        let sent = try body(of: transport.requests(to: "/api/v4/projects/42/fork").first)
        XCTAssertNil(sent["namespace_path"])
        XCTAssertNil(sent["branches"])
        XCTAssertNil(sent["path"])
    }

    func testGitLabForkReadinessFollowsTheImportStatus() async throws {
        let fork = CodeHostFixtures.repository(.gitlab, path: "jordan/app", id: "78")
        for (status, expected) in [("started", CodeForkReadiness.creating), ("scheduled", .creating), ("failed", .failed)] {
            transport = StubCodeHostTransport()
            transport.on("/api/v4/projects/78", body: #"{"id":78,"name":"app","path_with_namespace":"jordan/app","import_status":"\#(status)"}"#)
            let readiness = try await gitlab.forkReadiness(of: fork)
            XCTAssertEqual(readiness, expected, status)
        }
        transport = StubCodeHostTransport()
        transport.on("/api/v4/projects/78", body: #"{"id":78,"name":"app","path_with_namespace":"jordan/app","import_status":"finished"}"#)
        guard case .ready(let ready) = try await gitlab.forkReadiness(of: fork) else { return XCTFail("Expected ready") }
        XCTAssertEqual(ready.fullPath, "jordan/app")
    }

    func testGitLabProjectPathFromAName() {
        XCTAssertEqual(GitLabCodeHostProvider.projectPath("Trailhead Android"), "trailhead-android")
        XCTAssertEqual(GitLabCodeHostProvider.projectPath("  app--fork!! "), "app--fork")
        XCTAssertEqual(GitLabCodeHostProvider.projectPath("app_v2.0"), "app_v2.0")
        XCTAssertEqual(GitLabCodeHostProvider.projectPath("Ünïcode"), "n-code")
        XCTAssertEqual(GitLabCodeHostProvider.projectPath("!!!"), "fork")
    }

    // MARK: - Azure DevOps

    private var azure: AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }
    private let azureRepository = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead",
                                                 name: "Trailhead", defaultBranch: "main", webURL: nil, visibility: .private,
                                                 lastActivityAt: nil, summary: nil)

    func testAzureHasNoStarOrWatch() async {
        for write in [{ try await self.azure.setStarred(true, repository: self.azureRepository) },
                      { try await self.azure.setWatching(true, repository: self.azureRepository) }] {
            do {
                try await write()
                XCTFail("Azure DevOps has no stars or watching")
            } catch {
                XCTAssertEqual(error as? CodeHostError, .actionRejected)
            }
        }
        XCTAssertTrue(transport.requests.isEmpty, "Nothing is sent")
        XCTAssertFalse(CodeHostKind.azureDevOps.supports(.star))
        XCTAssertFalse(CodeHostKind.azureDevOps.supports(.watch))
        XCTAssertTrue(CodeHostKind.azureDevOps.supports(.fork))
    }

    func testAzureDestinationsAreTheProjectsTheSourceFirst() async throws {
        transport.on("/northwind/_apis/projects", body: """
        {"count":3,"value":[{"id":"p-sandbox","name":"Sandbox"},{"id":"p-mobile","name":"Mobile"},{"id":"p-backend","name":"Backend"}]}
        """)

        let destinations = try await azure.forkDestinations(for: azureRepository)

        XCTAssertEqual(destinations.map(\.name), ["Mobile", "Backend", "Sandbox"])
        XCTAssertEqual(destinations.map(\.isSource), [true, false, false])
        XCTAssertEqual(destinations.map(\.kind), [.project, .project, .project])
        XCTAssertEqual(destinations.first?.namespace, "p-mobile")
        XCTAssertEqual(transport.requests.first?.queryValue("api-version"), "7.1")
    }

    func testAzureForkReadsTheParentProjectThenCreatesTheRepositoryWithItsParent() async throws {
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1", body: """
        {"id":"repo-1","name":"Trailhead","project":{"id":"p-mobile","name":"Mobile"}}
        """)
        transport.on("/northwind/p-backend/_apis/git/repositories", method: "POST", status: 201, body: """
        {"id":"repo-2","name":"Trailhead","project":{"id":"p-backend","name":"Backend"},"defaultBranch":"refs/heads/main",
         "webUrl":"https://dev.azure.com/northwind/Backend/_git/Trailhead"}
        """)

        let fork = try await azure.fork(azureRepository, into: "p-backend", name: nil, defaultBranchOnly: true)

        XCTAssertEqual(fork.fullPath, "northwind/Backend/Trailhead")
        XCTAssertEqual(fork.externalId, "repo-2")
        XCTAssertEqual(fork.defaultBranch, "main")
        let request = try XCTUnwrap(transport.requests(to: "/northwind/p-backend/_apis/git/repositories").first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.queryValue("api-version"), "7.1")
        let sent = try body(of: request)
        XCTAssertEqual(sent["name"] as? String, "Trailhead")
        XCTAssertEqual((sent["project"] as? [String: Any])?["id"] as? String, "p-backend")
        let parent = try XCTUnwrap(sent["parentRepository"] as? [String: Any])
        XCTAssertEqual(parent["id"] as? String, "repo-1")
        XCTAssertEqual((parent["project"] as? [String: Any])?["id"] as? String, "p-mobile")
    }

    func testAzureForkNeedsAProjectAndAReadOnlyTokenIsAMissingScope() async throws {
        do {
            _ = try await azure.fork(azureRepository, into: nil, name: nil, defaultBranchOnly: false)
            XCTFail("A project is required")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .actionRejected)
        }

        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1", body: #"{"id":"repo-1","name":"Trailhead","project":{"id":"p-mobile"}}"#)
        transport.on("/northwind/p-mobile/_apis/git/repositories", method: "POST", status: 401, body: "")
        do {
            _ = try await azure.fork(azureRepository, into: "p-mobile", name: "Trailhead-fork", defaultBranchOnly: false)
            XCTFail("Expected a missing scope")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    func testAzureForkReadinessIsTheRepositoryExisting() async throws {
        let fork = CodeRepository(host: .azureDevOps, externalId: "repo-2", fullPath: "northwind/Backend/Trailhead", name: "Trailhead",
                                  defaultBranch: nil, webURL: nil, visibility: .private, lastActivityAt: nil, summary: nil)
        transport.on("/northwind/_apis/git/repositories/repo-2", status: 404, body: "{}")
        let creating = try await azure.forkReadiness(of: fork)
        XCTAssertEqual(creating, .creating)

        transport = StubCodeHostTransport()
        transport.on("/northwind/_apis/git/repositories/repo-2", body: #"{"id":"repo-2","name":"Trailhead","project":{"id":"p","name":"Backend"}}"#)
        guard case .ready(let ready) = try await azure.forkReadiness(of: fork) else { return XCTFail("Expected ready") }
        XCTAssertEqual(ready.fullPath, "northwind/Backend/Trailhead")
    }
}
