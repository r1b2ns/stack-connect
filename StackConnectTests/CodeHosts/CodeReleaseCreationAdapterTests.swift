import XCTest
@testable import StackConnect

/// Tag and release creation of the three live adapters: method, path and
/// body of each write (GitHub refs / tag objects / releases / generated
/// notes, GitLab tags / releases with milestones, date and links, Azure
/// DevOps refs and annotated tags), the answers parsed, and the refusals
/// mapped (ruleset / protected tag / Create tag permission → `.blocked`,
/// a taken name → `.alreadyExists`, a missing scope → `.missingScope`),
/// over a stubbed transport.
final class CodeReleaseCreationAdapterTests: XCTestCase {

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

    private func array(of request: URLRequest?) throws -> [[String: Any]] {
        let data = try XCTUnwrap(request?.httpBody, "no body")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    private func assertThrows<T>(_ expected: Error, _ body: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await body()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(String(describing: error), String(describing: expected), file: file, line: line)
        }
    }

    func testTheLiveFactoryServesTagCreationEverywhereAndReleasesOnGitHubAndGitLab() {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let credentials = CodeHostCredentials(host: host, token: "t", instanceURL: URL(string: "https://gitlab.example.com"), organization: "org")
            XCTAssertNotNil(LiveCodeHostProviderFactory().makeCapability((any CodeTagCreating).self, credentials: credentials), "\(host)")
            let releases = LiveCodeHostProviderFactory().makeCapability((any CodeReleaseCreating).self, credentials: credentials)
            XCTAssertEqual(releases != nil, host != .azureDevOps, "\(host)")
        }
    }

    // MARK: - GitHub

    private var github: GitHubCodeHostProvider { GitHubCodeHostProvider(token: "ghp_secret", transport: transport) }
    private let githubRepository = CodeHostFixtures.repository(.github, path: "octocat/hello", id: "1")
    private let sha = "e81c2d4a1b2c3d4e5f60718293a4b5c6d7e8f901"

    func testGitHubLightweightTagIsOneRef() async throws {
        transport.on("/repos/octocat/hello/git/refs", method: "POST", status: 201,
                     body: #"{"ref":"refs/tags/v2.6.1","object":{"sha":"e81c2d4"}}"#)

        let tag = try await github.createTag(CodeTagDraft(name: "v2.6.1", commitSHA: sha), in: githubRepository)

        XCTAssertEqual(tag.name, "v2.6.1")
        XCTAssertEqual(tag.commitSHA, sha)
        XCTAssertNil(tag.message)
        XCTAssertTrue(transport.requests(to: "/repos/octocat/hello/git/tags").isEmpty, "No tag object")
        let sent = try object(of: transport.requests(to: "/repos/octocat/hello/git/refs").first)
        XCTAssertEqual(sent as NSDictionary, ["ref": "refs/tags/v2.6.1", "sha": sha] as NSDictionary)
    }

    func testGitHubAnnotatedTagIsATagObjectThenARefToIt() async throws {
        transport.on("/repos/octocat/hello/git/tags", method: "POST", status: 201, body: #"{"sha":"tagobject123","tag":"v2.6.1"}"#)
        transport.on("/repos/octocat/hello/git/refs", method: "POST", status: 201, body: #"{"ref":"refs/tags/v2.6.1"}"#)

        let tag = try await github.createTag(CodeTagDraft(name: "v2.6.1", commitSHA: sha, message: "  Release 2.6.1 \n"), in: githubRepository)

        XCTAssertEqual(tag.message, "Release 2.6.1")
        let object = try self.object(of: transport.requests(to: "/repos/octocat/hello/git/tags").first)
        XCTAssertEqual(object as NSDictionary, ["tag": "v2.6.1", "message": "Release 2.6.1", "object": sha, "type": "commit"] as NSDictionary)
        let ref = try self.object(of: transport.requests(to: "/repos/octocat/hello/git/refs").first)
        XCTAssertEqual(ref["sha"] as? String, "tagobject123", "The ref points at the tag object")
        XCTAssertEqual(transport.requests.map { $0.url?.path ?? "" },
                       ["/repos/octocat/hello/git/tags", "/repos/octocat/hello/git/refs"])
    }

    func testGitHubRulesetIsBlockedAndATakenNameAlreadyExists() async {
        transport.on("/repos/octocat/hello/git/refs", method: "POST", status: 422, body: #"{"message":"Repository rule violations found"}"#,
                     bodyContains: "release")
        transport.on("/repos/octocat/hello/git/refs", method: "POST", status: 422, body: #"{"message":"Reference already exists"}"#)

        await assertThrows(CodeRefWriteError.blocked(hostMessage: "Repository rule violations found")) {
            try await github.createTag(CodeTagDraft(name: "release/1", commitSHA: sha), in: githubRepository)
        }
        await assertThrows(CodeRefWriteError.alreadyExists) {
            try await github.createTag(CodeTagDraft(name: "v2.6.0", commitSHA: sha), in: githubRepository)
        }
    }

    func testGitHubForbiddenIsAMissingScopeUnlessARuleSaysSo() async {
        transport.on("/repos/octocat/hello/git/refs", method: "POST", status: 403,
                     body: #"{"message":"Resource not accessible by personal access token"}"#)

        await assertThrows(CodeHostError.missingScope) {
            try await github.createTag(CodeTagDraft(name: "v2.6.1", commitSHA: sha), in: githubRepository)
        }
    }

    func testGitHubRateLimitStaysARateLimit() async {
        transport.on("/repos/octocat/hello/git/refs", method: "POST", status: 403, headers: ["X-RateLimit-Remaining": "0"],
                     body: #"{"message":"API rate limit exceeded"}"#)

        do {
            _ = try await github.createTag(CodeTagDraft(name: "v2.6.1", commitSHA: sha), in: githubRepository)
            XCTFail("Expected a rate limit")
        } catch let error as CodeHostError {
            if case .rateLimited = error {} else { XCTFail("\(error)") }
        } catch {
            XCTFail("\(error)")
        }
    }

    private let githubRelease = """
    {"id":77,"tag_name":"v2.6.1","name":"Trails","body":"## Notes","draft":false,"prerelease":false,
     "published_at":"2026-12-16T10:00:00Z","author":{"login":"octocat"},"html_url":"https://github.com/octocat/hello/releases/tag/v2.6.1"}
    """

    func testGitHubReleaseWithANewTagSendsTheTargetAndMakeLatest() async throws {
        transport.on("/repos/octocat/hello/releases", method: "POST", status: 201, body: githubRelease)

        var draft = CodeReleaseDraft(tagName: "v2.6.1", newTagTarget: "main", name: "Trails", notes: "## Notes")
        draft.makeLatest = true
        let release = try await github.createRelease(draft, in: githubRepository)

        XCTAssertEqual(release.id, "77")
        XCTAssertEqual(release.title, "Trails")
        XCTAssertTrue(release.isLatest)
        let sent = try object(of: transport.requests(to: "/repos/octocat/hello/releases").first)
        XCTAssertEqual(sent as NSDictionary, ["tag_name": "v2.6.1", "target_commitish": "main", "name": "Trails", "body": "## Notes",
                                             "draft": false, "prerelease": false, "make_latest": "true"] as NSDictionary)
    }

    func testGitHubDraftOrPrereleaseIsNeverTheLatestAndAnExistingTagHasNoTarget() async throws {
        transport.on("/repos/octocat/hello/releases", method: "POST", status: 201, body: githubRelease)

        var draft = CodeReleaseDraft(tagName: "v2.6.1", newTagTarget: nil, name: "v2.6.1", notes: "")
        draft.isDraft = true
        draft.makeLatest = true
        _ = try await github.createRelease(draft, in: githubRepository)
        draft.isDraft = false
        draft.isPrerelease = true
        _ = try await github.createRelease(draft, in: githubRepository)

        let bodies = try transport.requests(to: "/repos/octocat/hello/releases").map { try object(of: $0) }
        XCTAssertEqual(bodies.map { $0["make_latest"] as? String }, ["false", "false"])
        XCTAssertEqual(bodies.map { $0["draft"] as? Bool }, [true, false])
        XCTAssertEqual(bodies.map { $0["prerelease"] as? Bool }, [false, true])
        XCTAssertNil(bodies[0]["target_commitish"], "An existing tag sends no target")
    }

    func testGitHubGenerateNotesSendsTheTagsAndReturnsTheBody() async throws {
        transport.on("/repos/octocat/hello/releases/generate-notes", method: "POST",
                     body: ###"{"name":"v2.6.1","body":"## What's Changed\n* Fix by @ana in #9"}"###)

        let notes = try await github.generateReleaseNotes(CodeReleaseNotesRequest(tagName: "v2.6.1", target: "main", previousTag: "v2.6.0"),
                                                          in: githubRepository)

        XCTAssertEqual(notes, "## What's Changed\n* Fix by @ana in #9")
        let sent = try object(of: transport.requests(to: "/repos/octocat/hello/releases/generate-notes").first)
        XCTAssertEqual(sent as NSDictionary, ["tag_name": "v2.6.1", "target_commitish": "main", "previous_tag_name": "v2.6.0"] as NSDictionary)
        let milestones = try await github.releaseMilestones(in: githubRepository)
        XCTAssertEqual(milestones, [], "GitHub has none")
    }

    // MARK: - GitLab

    private var gitlab: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.example.com")!, transport: transport)
    }
    private let gitlabRepository = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/app", id: "42")

    func testGitLabTagSendsNameRefAndMessage() async throws {
        transport.on("/api/v4/projects/42/repository/tags", method: "POST", status: 201, body: """
        {"name":"v2.6.1","message":"Release 2.6.1","commit":{"id":"\(sha)","title":"Fix","committed_date":"2026-12-16T10:00:00Z"},"release":null}
        """)

        let tag = try await gitlab.createTag(CodeTagDraft(name: "v2.6.1", commitSHA: sha, message: "Release 2.6.1"), in: gitlabRepository)

        XCTAssertEqual(tag.message, "Release 2.6.1")
        XCTAssertEqual(tag.commitTitle, "Fix")
        XCTAssertEqual(tag.hasRelease, false)
        let sent = try object(of: transport.requests(to: "/api/v4/projects/42/repository/tags").first)
        XCTAssertEqual(sent as NSDictionary, ["tag_name": "v2.6.1", "ref": sha, "message": "Release 2.6.1"] as NSDictionary)

        _ = try await gitlab.createTag(CodeTagDraft(name: "v2.6.2", commitSHA: sha), in: gitlabRepository)
        let light = try object(of: transport.requests(to: "/api/v4/projects/42/repository/tags").last)
        XCTAssertNil(light["message"], "No message: lightweight")
    }

    func testGitLabProtectedTagIsBlockedAndAReadApiTokenIsAMissingScope() async {
        transport.on("/api/v4/projects/42/repository/tags", method: "POST", status: 403,
                     body: #"{"message":"You are not allowed to create this tag as it is protected."}"#, bodyContains: "v9")
        transport.on("/api/v4/projects/42/repository/tags", method: "POST", status: 403,
                     body: #"{"error":"insufficient_scope","error_description":"The request requires higher privileges."}"#,
                     bodyContains: "v8")
        transport.on("/api/v4/projects/42/repository/tags", method: "POST", status: 400, body: #"{"message":"Tag v2.6.0 already exists"}"#)

        await assertThrows(CodeRefWriteError.blocked(hostMessage: "You are not allowed to create this tag as it is protected.")) {
            try await gitlab.createTag(CodeTagDraft(name: "v9", commitSHA: sha), in: gitlabRepository)
        }
        await assertThrows(CodeHostError.missingScope) {
            try await gitlab.createTag(CodeTagDraft(name: "v8", commitSHA: sha), in: gitlabRepository)
        }
        await assertThrows(CodeRefWriteError.alreadyExists) {
            try await gitlab.createTag(CodeTagDraft(name: "v2.6.0", commitSHA: sha), in: gitlabRepository)
        }
    }

    func testGitLabReleaseSendsRefMessageMilestonesDateAndLinks() async throws {
        transport.on("/api/v4/projects/42/releases", method: "POST", status: 201, body: """
        {"tag_name":"v2.6.1","name":"Trails","description":"- A","released_at":"2026-12-22T10:00:00Z","upcoming_release":true}
        """)
        var draft = CodeReleaseDraft(tagName: "v2.6.1", newTagTarget: "main", tagMessage: "Release 2.6.1", name: "Trails", notes: "- A")
        draft.milestones = ["2.7"]
        draft.releasedAt = Date(timeIntervalSince1970: 1_797_933_600)
        draft.links = [CodeReleaseLink(name: "App.ipa", url: URL(string: "https://example.com/App.ipa")!, type: .package)]

        let release = try await gitlab.createRelease(draft, in: gitlabRepository)

        XCTAssertEqual(release.tagName, "v2.6.1")
        let sent = try object(of: transport.requests(to: "/api/v4/projects/42/releases").first)
        XCTAssertEqual(sent["tag_name"] as? String, "v2.6.1")
        XCTAssertEqual(sent["ref"] as? String, "main")
        XCTAssertEqual(sent["tag_message"] as? String, "Release 2.6.1")
        XCTAssertEqual(sent["description"] as? String, "- A")
        XCTAssertEqual(sent["milestones"] as? [String], ["2.7"])
        XCTAssertEqual(sent["released_at"] as? String, GitHubCodeHostProvider.isoDate(Date(timeIntervalSince1970: 1_797_933_600)))
        let links = (sent["assets"] as? [String: Any])?["links"] as? [[String: String]]
        XCTAssertEqual(links ?? [], [["name": "App.ipa", "url": "https://example.com/App.ipa", "link_type": "package"]])
    }

    func testGitLabReleaseOnAnExistingTagSendsNoRefMessageOrOptions() async throws {
        transport.on("/api/v4/projects/42/releases", method: "POST", status: 201, body: #"{"tag_name":"v2.4.0","description":""}"#)

        _ = try await gitlab.createRelease(CodeReleaseDraft(tagName: "v2.4.0", newTagTarget: nil, tagMessage: "ignored", name: "v2.4.0", notes: ""),
                                           in: gitlabRepository)

        let sent = try object(of: transport.requests(to: "/api/v4/projects/42/releases").first)
        XCTAssertEqual(Set(sent.keys), ["tag_name", "name", "description"])
    }

    func testGitLabNotesAreBuiltFromTheComparedCommits() async throws {
        transport.on("/api/v4/projects/42/repository/compare", body: """
        {"commits":[{"id":"a41c9e0aaaaaaa","title":"Fix Kyoto panic"},{"id":"7d2e1f3bbbbbbb","title":"Add watchOS slice"}]}
        """)

        let notes = try await gitlab.generateReleaseNotes(CodeReleaseNotesRequest(tagName: "v2.6.1", target: "main", previousTag: "v2.6.0"),
                                                          in: gitlabRepository)

        XCTAssertEqual(notes, "## Changes since v2.6.0\n\n- Add watchOS slice (7d2e1f3)\n- Fix Kyoto panic (a41c9e0)")
        let request = transport.requests(to: "/api/v4/projects/42/repository/compare").first
        XCTAssertEqual(request?.queryValue("from"), "v2.6.0")
        XCTAssertEqual(request?.queryValue("to"), "main")
    }

    func testGitLabMilestonesAreTheActiveOnes() async throws {
        transport.on("/api/v4/projects/42/milestones", body: #"[{"title":"2.7"},{"title":"2.8"}]"#)

        let milestones = try await gitlab.releaseMilestones(in: gitlabRepository)

        XCTAssertEqual(milestones, ["2.7", "2.8"])
        XCTAssertEqual(transport.requests(to: "/api/v4/projects/42/milestones").first?.queryValue("state"), "active")
    }

    // MARK: - Azure DevOps

    private var azure: AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }
    private let azureRepository = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead",
                                                 name: "Trailhead", defaultBranch: "main",
                                                 webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead"),
                                                 visibility: .private, lastActivityAt: nil, summary: nil)
    private let refsPath = "/northwind/Mobile/_apis/git/repositories/repo-1/refs"

    func testAzureLightweightTagIsARefUpdateFromZero() async throws {
        transport.on(refsPath, method: "POST", body: #"{"value":[{"name":"refs/tags/v2.6.1","success":true,"updateStatus":"succeeded"}]}"#)

        let tag = try await azure.createTag(CodeTagDraft(name: "v2.6.1", commitSHA: sha), in: azureRepository)

        XCTAssertEqual(tag.name, "v2.6.1")
        let request = transport.requests(to: refsPath).first
        XCTAssertEqual(request?.queryValue("api-version"), "7.1")
        let sent = try array(of: request)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0] as NSDictionary, ["name": "refs/tags/v2.6.1", "oldObjectId": String(repeating: "0", count: 40),
                                                "newObjectId": sha] as NSDictionary)
    }

    func testAzureRefUpdateFailuresAreReadFromTheAnswer() async {
        transport.on(refsPath, method: "POST", body: #"{"value":[{"success":false,"updateStatus":"createTagPermissionRequired","customMessage":"No"}]}"#,
                     bodyContains: "v9")
        transport.on(refsPath, method: "POST", body: #"{"value":[{"success":false,"updateStatus":"staleOldObjectId"}]}"#, bodyContains: "v2.6.0")
        transport.on(refsPath, method: "POST", body: #"{"value":[{"success":false,"updateStatus":"invalidRefName"}]}"#)

        await assertThrows(CodeRefWriteError.blocked(hostMessage: "No")) {
            try await azure.createTag(CodeTagDraft(name: "v9", commitSHA: sha), in: azureRepository)
        }
        await assertThrows(CodeRefWriteError.alreadyExists) {
            try await azure.createTag(CodeTagDraft(name: "v2.6.0", commitSHA: sha), in: azureRepository)
        }
        await assertThrows(CodeRefWriteError.rejected(hostMessage: nil)) {
            try await azure.createTag(CodeTagDraft(name: "x", commitSHA: sha), in: azureRepository)
        }
    }

    func testAzureAnnotatedTagUsesTheAnnotatedTagsPreview() async throws {
        let path = "/northwind/Mobile/_apis/git/repositories/repo-1/annotatedtags"
        transport.on(path, method: "POST", status: 201, body: #"{"name":"v2.6.1","objectId":"abc","message":"Release 2.6.1"}"#)

        let tag = try await azure.createTag(CodeTagDraft(name: "v2.6.1", commitSHA: sha, message: "Release 2.6.1"), in: azureRepository)

        XCTAssertEqual(tag.message, "Release 2.6.1")
        let request = transport.requests(to: path).first
        XCTAssertEqual(request?.queryValue("api-version"), "7.1-preview.1")
        let sent = try object(of: request)
        XCTAssertEqual(sent["name"] as? String, "v2.6.1")
        XCTAssertEqual(sent["message"] as? String, "Release 2.6.1")
        XCTAssertEqual((sent["taggedObject"] as? [String: String])?["objectId"], sha)
        XCTAssertTrue(transport.requests(to: refsPath).isEmpty)
    }

    func testAzureUnauthorizedIsAMissingScopeAndForbiddenIsBlocked() async {
        let path = "/northwind/Mobile/_apis/git/repositories/repo-1/annotatedtags"
        transport.on(path, method: "POST", status: 401, body: "", bodyContains: "v1")
        transport.on(path, method: "POST", status: 403, body: #"{"message":"TF401027: You need the Git 'CreateTag' permission"}"#)

        await assertThrows(CodeHostError.missingScope) {
            try await azure.createTag(CodeTagDraft(name: "v1", commitSHA: sha, message: "m"), in: azureRepository)
        }
        await assertThrows(CodeRefWriteError.blocked(hostMessage: "TF401027: You need the Git 'CreateTag' permission")) {
            try await azure.createTag(CodeTagDraft(name: "v2", commitSHA: sha, message: "m"), in: azureRepository)
        }
    }
}
