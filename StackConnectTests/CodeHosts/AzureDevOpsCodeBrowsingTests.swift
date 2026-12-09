import XCTest
@testable import StackConnect

/// Azure DevOps browsing (plan `code-navigation.md`, phase 1): branches from
/// refs and branch stats, commits paged by `$skip`, a commit with its changes,
/// diffs computed on device from blob contents (capped), builds with filters
/// and continuation tokens.
final class AzureDevOpsCodeBrowsingTests: XCTestCase {

    private var transport: StubCodeHostTransport!
    private var sut: AzureDevOpsCodeHostProvider!
    private let repository = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead", name: "Trailhead",
                                            defaultBranch: "main", webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead"),
                                            visibility: .private, lastActivityAt: nil, summary: nil)
    private let base = "/northwind/Mobile/_apis/git/repositories/repo-1"

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
        sut = AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }

    override func tearDown() {
        transport = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Branches

    func testBranchesJoinRefsAndStats() async throws {
        transport.on("\(base)/refs", body: """
        {"value":[{"name":"refs/heads/main","objectId":"o1","isLocked":true},{"name":"refs/heads/feature/x","objectId":"o2"}]}
        """)
        transport.on("\(base)/stats/branches", body: """
        {"value":[{"name":"feature/x","aheadCount":3,"behindCount":8,"isBaseVersion":false,
                   "commit":{"commitId":"c2","comment":"feat: x\\nmore","author":{"name":"Jordan Avery","email":"jordan@example.com","date":"2026-12-07T10:00:00Z"}}},
                  {"name":"main","aheadCount":0,"behindCount":0,"isBaseVersion":true,
                   "commit":{"commitId":"c1","comment":"chore","author":{"name":"Mateus","date":"2026-12-01T10:00:00Z"}}}]}
        """)

        let branches = try await sut.branches(in: repository)

        XCTAssertEqual(branches.map(\.name), ["main", "feature/x"])
        XCTAssertTrue(branches[0].isDefault)
        XCTAssertTrue(branches[0].isProtected, "A locked branch shows as protected")
        let feature = branches[1]
        XCTAssertEqual(feature.commitSHA, "c2")
        XCTAssertEqual(feature.aheadCount, 3)
        XCTAssertEqual(feature.behindCount, 8)
        XCTAssertEqual(feature.lastCommitTitle, "feat: x")
        XCTAssertEqual(feature.lastCommitAuthorLogin, "jordan@example.com")
        XCTAssertEqual(feature.webURL?.absoluteString, "https://dev.azure.com/northwind/Mobile/_git/Trailhead?version=GBfeature%2Fx")
        XCTAssertEqual(transport.requests(to: "\(base)/refs").first?.queryValue("filter"), "heads/")
    }

    func testBranchesWithoutStatsStillList() async throws {
        transport.on("\(base)/refs", body: #"{"value":[{"name":"refs/heads/main","objectId":"o1"}]}"#)
        transport.on("\(base)/stats/branches", status: 500, body: "{}")

        let branches = try await sut.branches(in: repository)

        XCTAssertEqual(branches.map(\.name), ["main"])
        XCTAssertEqual(branches.first?.commitSHA, "o1")
        XCTAssertNil(branches.first?.lastCommitDate)
    }

    // MARK: - Commits

    func testCommitsPageBySkip() async throws {
        let commits = (0..<CodeBrowsingPaging.pageSize).map { #"{"commitId":"c\#($0)","comment":"c\#($0)","author":{"name":"A","date":"2026-12-01T10:00:00Z"}}"# }
        transport.on("\(base)/commits", body: #"{"value":[\#(commits.joined(separator: ","))]}"#)

        let page = try await sut.commits(in: repository, branch: "feature/x", cursor: "30")

        XCTAssertEqual(page.items.count, CodeBrowsingPaging.pageSize)
        XCTAssertEqual(page.nextCursor, "60")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("searchCriteria.itemVersion.version"), "feature/x")
        XCTAssertEqual(request.queryValue("searchCriteria.itemVersion.versionType"), "branch")
        XCTAssertEqual(request.queryValue("searchCriteria.$skip"), "30")
        XCTAssertEqual(request.queryValue("searchCriteria.$top"), String(CodeBrowsingPaging.pageSize))
    }

    func testAShortCommitPageIsTheLast() async throws {
        transport.on("\(base)/commits", body: #"{"value":[{"commitId":"c1","comment":"one"}]}"#)

        let page = try await sut.commits(in: repository, branch: "main", cursor: nil)

        XCTAssertNil(page.nextCursor)
        XCTAssertEqual(transport.requests.first?.queryValue("searchCriteria.$skip"), "0")
    }

    // MARK: - Commit detail

    private func stubDetail() {
        transport.on("\(base)/commits/abc/changes", body: """
        {"changeCounts":{"Add":1,"Edit":1,"Delete":1,"Rename":1},"changes":[
          {"item":{"objectId":"new1","originalObjectId":"old1","gitObjectType":"blob","path":"/src/App.swift"},"changeType":"edit"},
          {"item":{"objectId":"new2","gitObjectType":"blob","path":"/src/New.swift"},"changeType":"add"},
          {"item":{"objectId":"old3","originalObjectId":"old3","gitObjectType":"blob","path":"/src/Gone.swift"},"changeType":"delete"},
          {"item":{"objectId":"new4","originalObjectId":"old4","gitObjectType":"blob","path":"/src/Moved.swift"},"changeType":"edit, rename","sourceServerItem":"/src/Old.swift"},
          {"item":{"gitObjectType":"tree","path":"/src","isFolder":true},"changeType":"edit"}
        ]}
        """)
        transport.on("\(base)/commits/abc", body: """
        {"commitId":"abc","comment":"fix: thing\\n\\nBecause.","parents":["p1"],
         "author":{"name":"Jordan Avery","email":"jordan@example.com","date":"2026-12-01T10:00:00Z"},"remoteUrl":"https://dev.azure.com/northwind/Mobile/_git/Trailhead/commit/abc"}
        """)
    }

    func testCommitDetailMapsChangesWithoutFolders() async throws {
        stubDetail()

        let detail = try await sut.commitDetail(sha: "abc", in: repository)

        XCTAssertEqual(detail.commit.title, "fix: thing")
        XCTAssertEqual(detail.body, "Because.")
        XCTAssertEqual(detail.parentSHAs, ["p1"])
        XCTAssertEqual(detail.files.map(\.path), ["src/App.swift", "src/New.swift", "src/Gone.swift", "src/Moved.swift"])
        XCTAssertEqual(detail.files.map(\.kind), [.modified, .added, .deleted, .renamed])
        XCTAssertEqual(detail.files[0].objectId, "new1")
        XCTAssertEqual(detail.files[0].previousObjectId, "old1")
        XCTAssertNil(detail.files[1].previousObjectId)
        XCTAssertNil(detail.files[2].objectId)
        XCTAssertEqual(detail.files[2].previousObjectId, "old3")
        XCTAssertEqual(detail.files[3].previousPath, "src/Old.swift")
        XCTAssertNil(detail.files[0].additions, "Azure DevOps gives no line counts")
        XCTAssertFalse(detail.hasLineCounts)
    }

    // MARK: - File diff

    func testFileDiffIsComputedFromTheTwoBlobs() async throws {
        stubDetail()
        transport.on("\(base)/blobs/new1", query: "$format=octetstream", body: "a\nB\nc\n")
        transport.on("\(base)/blobs/new1", body: #"{"objectId":"new1","size":6}"#)
        transport.on("\(base)/blobs/old1", query: "$format=octetstream", body: "a\nb\nc\n")
        transport.on("\(base)/blobs/old1", body: #"{"objectId":"old1","size":6}"#)
        let detail = try await sut.commitDetail(sha: "abc", in: repository)

        let diff = try await sut.fileDiff(of: detail.files[0], in: detail, repository: repository)

        XCTAssertEqual(diff.hunks.count, 1)
        XCTAssertEqual(diff.hunks.first?.lines.map(\.kind), [.context, .removed, .added, .context])
        XCTAssertEqual(diff.hunks.first?.header, "@@ -1,3 +1,3 @@")
        XCTAssertEqual(diff.additions, 1)
        XCTAssertEqual(diff.deletions, 1)
    }

    func testAnAddedFileIsDiffedAgainstNothing() async throws {
        stubDetail()
        transport.on("\(base)/blobs/new2", query: "$format=octetstream", body: "x\ny\n")
        transport.on("\(base)/blobs/new2", body: #"{"objectId":"new2","size":4}"#)
        let detail = try await sut.commitDetail(sha: "abc", in: repository)

        let diff = try await sut.fileDiff(of: detail.files[1], in: detail, repository: repository)

        XCTAssertEqual(diff.hunks.first?.header, "@@ -0,0 +1,2 @@")
        XCTAssertEqual(diff.additions, 2)
        XCTAssertTrue(transport.requests.allSatisfy { !($0.url?.path.contains("/items") ?? false) })
    }

    func testABlobOverTheCapIsNotDownloaded() async throws {
        stubDetail()
        transport.on("\(base)/blobs/new1", query: "$format=octetstream", body: "never read")
        transport.on("\(base)/blobs/new1", body: #"{"objectId":"new1","size":2000000}"#)
        let detail = try await sut.commitDetail(sha: "abc", in: repository)

        let diff = try await sut.fileDiff(of: detail.files[0], in: detail, repository: repository)

        XCTAssertTrue(diff.isTooLarge)
        let blobDownloads = transport.requests(to: "\(base)/blobs/new1").filter { $0.queryValue("$format") != nil }
        XCTAssertTrue(blobDownloads.isEmpty)
    }

    func testBinaryContentIsBinary() async throws {
        stubDetail()
        transport.on("\(base)/blobs/new2", query: "$format=octetstream", body: "PNG\u{0}\u{1}")
        transport.on("\(base)/blobs/new2", body: #"{"objectId":"new2","size":5}"#)
        let detail = try await sut.commitDetail(sha: "abc", in: repository)

        let diff = try await sut.fileDiff(of: detail.files[1], in: detail, repository: repository)

        XCTAssertTrue(diff.isBinary)
    }

    func testWithoutTheOldBlobTheParentsItemIsRead() async throws {
        transport.on("\(base)/items", body: "a\nb\n")
        transport.on("\(base)/blobs/n", query: "$format=octetstream", body: "a\nc\n")
        transport.on("\(base)/blobs/n", body: #"{"objectId":"n","size":4}"#)
        let file = CodeFileChange(path: "src/A.swift", kind: .modified, objectId: "n")
        let detail = CodeCommitDetail(commit: CodeCommit(sha: "abc", title: "t"), message: "t", parentSHAs: ["p1"], files: [file])

        let diff = try await sut.fileDiff(of: file, in: detail, repository: repository)

        XCTAssertEqual(diff.additions, 1)
        XCTAssertEqual(diff.deletions, 1)
        let items = try XCTUnwrap(transport.requests(to: "\(base)/items").first)
        XCTAssertEqual(items.queryValue("path"), "/src/A.swift")
        XCTAssertEqual(items.queryValue("versionDescriptor.version"), "p1")
        XCTAssertEqual(items.queryValue("versionDescriptor.versionType"), "commit")
    }

    // MARK: - Runs

    func testBuildsSendTheFiltersAndTheContinuationToken() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds", headers: ["x-ms-continuationtoken": "next-token"], body: """
        {"value":[{"id":81,"buildNumber":"20261201.3","status":"completed","result":"failed","reason":"manual","sourceBranch":"refs/heads/main",
                   "sourceVersion":"s1","requestedFor":{"displayName":"Jordan Avery"},"definition":{"id":5,"name":"Trailhead-CI"}}]}
        """)
        let filter = CodeRunFilter(branch: "main", status: .failed, requestedBy: CodeHostUser(login: "northwind", displayName: nil, id: "identity-1"))

        let page = try await sut.pipelineRuns(in: repository, filter: filter, cursor: "previous-token")

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("branchName"), "refs/heads/main")
        XCTAssertEqual(request.queryValue("requestedFor"), "identity-1")
        XCTAssertEqual(request.queryValue("resultFilter"), "failed")
        XCTAssertEqual(request.queryValue("continuationToken"), "previous-token")
        XCTAssertEqual(request.queryValue("repositoryId"), "repo-1")
        XCTAssertEqual(page.nextCursor, "next-token")
        let run = try XCTUnwrap(page.items.first)
        XCTAssertEqual(run.runNumber, "20261201.3")
        XCTAssertEqual(run.trigger, .manual)
        XCTAssertEqual(run.status, .failed)
    }

    func testMineWithoutAnIdentityIsNarrowedByDisplayName() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds", body: """
        {"value":[{"id":1,"status":"inProgress","requestedFor":{"displayName":"Jordan Avery"}},
                  {"id":2,"status":"inProgress","requestedFor":{"displayName":"Someone Else"}}]}
        """)
        let filter = CodeRunFilter(status: .inProgress, requestedBy: CodeHostUser(login: "northwind", displayName: "Jordan Avery"))

        let page = try await sut.pipelineRuns(in: repository, filter: filter, cursor: nil)

        XCTAssertEqual(page.items.map(\.id), ["1"])
        XCTAssertNil(page.nextCursor)
        XCTAssertNil(transport.requests.first?.queryValue("requestedFor"))
        XCTAssertEqual(transport.requests.first?.queryValue("statusFilter"), "inProgress,notStarted")
    }

    func testReasonsMapToTriggers() {
        XCTAssertEqual(AzureDevOpsCodeHostProvider.trigger("individualCI"), .push)
        XCTAssertEqual(AzureDevOpsCodeHostProvider.trigger("pullRequest"), .pullRequest)
        XCTAssertEqual(AzureDevOpsCodeHostProvider.trigger("schedule"), .schedule)
        XCTAssertEqual(AzureDevOpsCodeHostProvider.trigger("resourceTrigger"), .other)
    }

    func testCommitStatusesComeFromTheBranchBuilds() async throws {
        transport.on("/northwind/Mobile/_apis/build/builds", body: """
        {"value":[{"id":2,"status":"inProgress","sourceVersion":"s1","definition":{"id":5},"startTime":"2026-12-01T11:00:00Z"},
                  {"id":1,"status":"completed","result":"succeeded","sourceVersion":"s2","definition":{"id":5},"startTime":"2026-12-01T10:00:00Z"}]}
        """)

        let statuses = try await sut.commitStatuses(for: ["s1", "s2", "s3"], branch: "main", in: repository)

        XCTAssertEqual(statuses, ["s1": .running, "s2": .succeeded])
        XCTAssertEqual(transport.requests.first?.queryValue("branchName"), "refs/heads/main")
        XCTAssertEqual(transport.requests.count, 1)
    }
}
