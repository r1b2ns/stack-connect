import XCTest
@testable import StackConnect

/// Azure DevOps README, work items, Pending and push reads (plan
/// `code-repositories-and-feed.md`, phase 1): request paths and decoding
/// over a stubbed transport.
final class AzureDevOpsCodeDiscoveryTests: XCTestCase {

    private var transport: StubCodeHostTransport!
    private var sut: AzureDevOpsCodeHostProvider!
    private let repository = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead", name: "Trailhead",
                                            defaultBranch: "main", webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead"),
                                            visibility: .private, lastActivityAt: nil, summary: nil)
    private let project = "/northwind/Mobile"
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

    // MARK: - README

    func testReadmeReadsTheItemContentAtTheBranch() async throws {
        transport.on("\(base)/items", body: ##"{"path":"/README.md","content":"# Trailhead"}"##)

        let readme = try await sut.readme(of: repository, ref: nil)

        XCTAssertEqual(readme?.text, "# Trailhead")
        XCTAssertEqual(readme?.path, "README.md")
        XCTAssertEqual(readme?.webURL?.absoluteString, "https://dev.azure.com/northwind/Mobile/_git/Trailhead?path=/README.md")
        let request = try XCTUnwrap(transport.requests(to: "\(base)/items").first)
        XCTAssertEqual(request.queryValue("path"), "/README.md")
        XCTAssertEqual(request.queryValue("versionDescriptor.version"), "main")
        XCTAssertEqual(request.queryValue("includeContent"), "true")
    }

    func testNoReadmeIsNil() async throws {
        transport.on("\(base)/items", status: 404, body: "{}")

        let readme = try await sut.readme(of: repository, ref: "dev")

        XCTAssertNil(readme)
    }

    // MARK: - Work items

    private func stubWorkItems(ids: [Int]) {
        let references = ids.map { #"{"id":\#($0)}"# }.joined(separator: ",")
        transport.on("\(project)/_apis/wit/wiql", method: "POST", body: #"{"workItems":[\#(references)]}"#)
        transport.on("\(project)/_apis/wit/workitems", body: """
        {"value":[
          {"id":4790,"fields":{"System.Title":"Closures","System.State":"Active","System.WorkItemType":"User Story",
            "System.AssignedTo":{"displayName":"Jordan Avery","uniqueName":"jordan@example.com"},"System.CreatedBy":{"displayName":"Mateus"},
            "System.Tags":"map; ios","System.AreaPath":"Mobile\\\\Trailhead","System.IterationPath":"Mobile\\\\Sprint 24",
            "System.CreatedDate":"2026-12-01T10:00:00Z","System.ChangedDate":"2026-12-02T10:00:00.1234567Z","System.CommentCount":2}},
          {"id":4821,"fields":{"System.Title":"Crash","System.State":"Closed","System.WorkItemType":"Bug",
            "Microsoft.VSTS.Common.ClosedDate":"2026-12-03T10:00:00Z"}}
        ]}
        """)
    }

    func testIssuesRunWiqlThenReadTheFieldsInTheQueryOrder() async throws {
        stubWorkItems(ids: [4821, 4790])

        let page = try await sut.issues(in: repository, filter: .assignedToMe, viewer: nil, cursor: nil)

        XCTAssertEqual(page.items.map(\.number), [4821, 4790], "In the WIQL order (newest change first)")
        XCTAssertNil(page.nextCursor)
        let story = page.items[1]
        XCTAssertEqual(story.workItem, CodeWorkItemFields(type: "User Story", processState: "Active",
                                                          areaPath: "Mobile\\Trailhead", iterationPath: "Mobile\\Sprint 24"))
        XCTAssertEqual(story.labels.map(\.name), ["map", "ios"])
        XCTAssertEqual(story.assignees, ["Jordan Avery"])
        XCTAssertEqual(story.author, "Mateus")
        XCTAssertEqual(story.commentCount, 2)
        XCTAssertEqual(story.webURL?.absoluteString, "https://dev.azure.com/northwind/Mobile/_workitems/edit/4790")
        XCTAssertEqual(page.items[0].state, .closed)
        XCTAssertNotNil(page.items[0].closedAt)

        let wiql = try XCTUnwrap(transport.requests(to: "\(project)/_apis/wit/wiql").first)
        let body = String(decoding: wiql.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("[System.AssignedTo] = @Me"), body)
        XCTAssertTrue(body.contains("NOT IN ('Closed', 'Done', 'Removed', 'Resolved')"), "Resolved leaves Assigned to Me: \(body)")
        let fields = try XCTUnwrap(transport.requests(to: "\(project)/_apis/wit/workitems").first)
        XCTAssertEqual(fields.queryValue("ids"), "4821,4790")
    }

    // MARK: - Work items without the scope (regression)

    /// A token that validated (it reads the projects) but lacks "Work Items:
    /// Read": Azure DevOps answers 401 like for a bad token. The work items
    /// read asks the projects again and reports the missing scope, not an
    /// expired or revoked token.
    func testWorkItemsWithoutTheScopeAreAMissingScope() async {
        transport.on("\(project)/_apis/wit/wiql", method: "POST", status: 401, body: "{}")
        transport.on("/northwind/_apis/projects", body: #"{"count":1,"value":[{"id":"p1","name":"Mobile"}]}"#)

        do {
            _ = try await sut.issues(in: repository, filter: .open, viewer: nil, cursor: nil)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
        XCTAssertEqual(transport.requests(to: "/northwind/_apis/projects").count, 1)
    }

    func testAWorkItemSignInPageWithoutTheScopeIsAMissingScope() async {
        transport.on("\(project)/_apis/wit/workitems/4821", status: 203, headers: ["Content-Type": "text/html"], body: "<html></html>")
        transport.on("\(project)/_apis/wit/workItems/4821/comments", status: 401, body: "{}")
        transport.on("/northwind/_apis/projects", body: #"{"count":1,"value":[{"id":"p1","name":"Mobile"}]}"#)

        do {
            _ = try await sut.issueDetail(number: 4821, in: repository)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
        do {
            _ = try await sut.issueComments(number: 4821, in: repository)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    /// A token Azure DevOps no longer accepts anywhere stays `.invalidToken`.
    func testWorkItemsWithARevokedTokenStayAnInvalidToken() async {
        transport.on("\(project)/_apis/wit/wiql", method: "POST", status: 401, body: "{}")
        transport.on("/northwind/_apis/projects", status: 401, body: "{}")

        do {
            _ = try await sut.issues(in: repository, filter: .open, viewer: nil, cursor: nil)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .invalidToken)
        }
    }

    func testIssuesPageTheQueryIds() async throws {
        stubWorkItems(ids: Array(1...45))

        let first = try await sut.issues(in: repository, filter: .open, viewer: nil, cursor: nil)
        let second = try await sut.issues(in: repository, filter: .open, viewer: nil, cursor: first.nextCursor)

        XCTAssertEqual(first.nextCursor, "30")
        XCTAssertNil(second.nextCursor)
        let asked = transport.requests(to: "\(project)/_apis/wit/workitems").map { $0.queryValue("ids")?.split(separator: ",").count }
        XCTAssertEqual(asked, [30, 15])
    }

    func testTheQueryOfEachFilter() {
        XCTAssertTrue(AzureDevOpsCodeHostProvider.workItemQuery(.closed).contains("[System.State] IN ('Closed', 'Done', 'Removed')"))
        XCTAssertTrue(AzureDevOpsCodeHostProvider.workItemQuery(.mine).contains("[System.CreatedBy] = @Me"))
        XCTAssertFalse(AzureDevOpsCodeHostProvider.workItemQuery(.open).contains("@Me"))
        XCTAssertTrue(AzureDevOpsCodeHostProvider.workItemQuery(.open).contains("[System.TeamProject] = @project"))
        // The Work items chips.
        let assigned = AzureDevOpsCodeHostProvider.workItemQuery(.assignedToMe)
        XCTAssertTrue(assigned.contains("[System.AssignedTo] = @Me"))
        XCTAssertTrue(assigned.contains("[System.State] NOT IN ('Closed', 'Done', 'Removed', 'Resolved')"), assigned)
        XCTAssertTrue(AzureDevOpsCodeHostProvider.workItemQuery(.active)
            .contains("[System.State] IN ('Active', 'Approved', 'Committed', 'Doing', 'In Progress')"))
        XCTAssertTrue(AzureDevOpsCodeHostProvider.workItemQuery(.new).contains("[System.State] IN ('New', 'To Do', 'Proposed')"))
        XCTAssertTrue(AzureDevOpsCodeHostProvider.workItemQuery(.resolved).contains("[System.State] IN ('Resolved', 'Closed', 'Done')"))
        XCTAssertFalse(AzureDevOpsCodeHostProvider.workItemQuery(.active).contains("@Me"))
    }

    func testIssueDetailReadsChildrenAndTheHTMLDescription() async throws {
        transport.on("\(project)/_apis/wit/workitems/4790", body: """
        {"id":4790,"fields":{"System.Title":"Closures","System.State":"Active","System.WorkItemType":"User Story",
          "System.Description":"<div>Show <b>closures</b></div><ul><li>[ ] map</li></ul>"},
         "relations":[{"rel":"System.LinkTypes.Hierarchy-Forward","url":"https://dev.azure.com/northwind/_apis/wit/workItems/4821"},
                      {"rel":"System.LinkTypes.Hierarchy-Reverse","url":"https://dev.azure.com/northwind/_apis/wit/workItems/4000"}]}
        """)
        transport.on("\(project)/_apis/wit/workitems", body: """
        {"value":[{"id":4821,"fields":{"System.Title":"Crash","System.State":"Done"}}]}
        """)

        let issue = try await sut.issueDetail(number: 4790, in: repository)

        XCTAssertEqual(issue.body, "Show closures\n- [ ] map")
        XCTAssertEqual(issue.taskProgress, CodeTaskProgress(completed: 0, total: 1))
        XCTAssertEqual(issue.subIssues, [CodeIssueReference(number: 4821, title: "Crash", state: .closed,
                                                            webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_workitems/edit/4821"))])
        XCTAssertEqual(transport.requests(to: "\(project)/_apis/wit/workitems").first?.queryValue("ids"), "4821")
    }

    func testIssueCommentsAreHTMLStripped() async throws {
        transport.on("\(project)/_apis/wit/workItems/4790/comments", body: """
        {"comments":[{"id":1,"text":"<p>Looks &amp; works</p>","createdBy":{"displayName":"Mateus"},"createdDate":"2026-12-01T10:00:00Z"}]}
        """)

        let comments = try await sut.issueComments(number: 4790, in: repository)

        XCTAssertEqual(comments.map(\.body), ["Looks & works"])
        XCTAssertEqual(comments.first?.author, "Mateus")
        XCTAssertEqual(transport.requests(to: "\(project)/_apis/wit/workItems/4790/comments").first?.queryValue("api-version"), "7.1-preview.4")
    }

    // MARK: - Pending

    func testPendingJoinsReviewsOwnPullRequestsWorkItemsAndFailedBuilds() async throws {
        transport.on("\(project)/_apis/git/pullrequests", query: "reviewerId", body: """
        {"value":[{"pullRequestId":41,"title":"Release notes","creationDate":"2026-12-10T10:00:00Z","repository":{"name":"Trailhead"},
                   "reviewers":[{"id":"me-id","vote":0}]},
                  {"pullRequestId":42,"title":"Voted","reviewers":[{"id":"ME-ID","vote":10}]},
                  {"pullRequestId":43,"title":"Draft","isDraft":true,"reviewers":[{"id":"me-id","vote":0}]}]}
        """)
        transport.on("\(project)/_apis/git/pullrequests", query: "creatorId", body: """
        {"value":[{"pullRequestId":44,"title":"Mine","creationDate":"2026-12-09T10:00:00Z","repository":{"name":"Mosaic Notes"}}]}
        """)
        transport.on("\(project)/_apis/wit/wiql", method: "POST", body: #"{"workItems":[{"id":4821}]}"#)
        transport.on("\(project)/_apis/wit/workitems", body: """
        {"value":[{"id":4821,"fields":{"System.Title":"Crash","System.State":"Active","System.ChangedDate":"2026-12-08T10:00:00Z"}}]}
        """)
        transport.on("\(project)/_apis/build/builds", body: """
        {"value":[{"id":90,"buildNumber":"20261207.1","finishTime":"2026-12-07T10:00:00Z","definition":{"name":"Mosaic-CI"},
                   "repository":{"name":"Mosaic Notes"},"_links":{"web":{"href":"https://dev.azure.com/northwind/Mobile/_build/results?buildId=90"}}}]}
        """)
        let viewer = CodeHostUser(login: "northwind", displayName: nil, id: "me-id")

        let items = try await sut.inbox(filter: .all, viewer: viewer, repositories: [repository])

        XCTAssertEqual(items.map(\.id), ["pr.41.reviewRequested", "pr.44.author", "workitem.4821", "build.90"])
        XCTAssertEqual(items[0].target, .pullRequest(number: 41, opensReview: true))
        XCTAssertEqual(items[0].repositoryPath, "northwind/Mobile/Trailhead")
        XCTAssertEqual(items[0].webURL?.absoluteString, "https://dev.azure.com/northwind/Mobile/_git/Trailhead/pullrequest/41")
        XCTAssertEqual(items[1].repositoryPath, "northwind/Mobile/Mosaic Notes")
        XCTAssertEqual(items[2].reason, .assigned)
        XCTAssertEqual(items[2].repositoryPath, "northwind/Mobile")
        XCTAssertEqual(items[3].target, .run(runId: "90"))
        XCTAssertEqual(items[3].title, "Mosaic-CI #20261207.1")
        XCTAssertTrue(items.allSatisfy { $0.isUnread && !$0.canMarkRead })
        let builds = try XCTUnwrap(transport.requests(to: "\(project)/_apis/build/builds").first)
        XCTAssertEqual(builds.queryValue("requestedFor"), "me-id")
        XCTAssertEqual(builds.queryValue("resultFilter"), "failed")
    }

    func testParticipatingLeavesOutFailedBuilds() async throws {
        transport.on("\(project)/_apis/git/pullrequests", body: #"{"value":[]}"#)
        transport.on("\(project)/_apis/wit/wiql", method: "POST", body: #"{"workItems":[]}"#)
        transport.on("\(project)/_apis/build/builds", body: #"{"value":[{"id":90}]}"#)

        let items = try await sut.inbox(filter: .participating, viewer: CodeHostUser(login: "n", displayName: nil, id: "me"),
                                        repositories: [repository])

        XCTAssertTrue(items.isEmpty)
    }

    func testPendingThrowsWhenEveryCallFails() async {
        transport.on("\(project)/_apis/git/pullrequests", status: 401, body: "{}")
        transport.on("\(project)/_apis/wit/wiql", method: "POST", status: 401, body: "{}")
        transport.on("\(project)/_apis/build/builds", status: 401, body: "{}")

        do {
            _ = try await sut.inbox(filter: .all, viewer: CodeHostUser(login: "n", displayName: nil, id: "me"), repositories: [repository])
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .invalidToken)
        }
    }

    func testPendingWithoutRepositoriesAsksNothing() async throws {
        let items = try await sut.inbox(filter: .all, viewer: nil, repositories: [])

        XCTAssertTrue(items.isEmpty)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - Push

    func testPushDetailReadsThePushById() async throws {
        transport.on("\(base)/pushes/77", body: """
        {"pushId":77,"date":"2026-12-10T10:00:00Z","pushedBy":{"displayName":"Jordan Avery"},
         "refUpdates":[{"name":"refs/heads/main","oldObjectId":"aaa","newObjectId":"bbb"}],
         "commits":[{"commitId":"bbb","comment":"feat: x\\nbody","author":{"name":"Jordan","date":"2026-12-10T09:00:00Z"}}]}
        """)

        let detail = try await sut.pushDetail(CodePushReference(branch: "?", pushId: "77"), in: repository)

        XCTAssertEqual(detail.reference.branch, "main")
        XCTAssertEqual(detail.reference.beforeSHA, "aaa")
        XCTAssertEqual(detail.reference.headSHA, "bbb")
        XCTAssertEqual(detail.reference.actor, "Jordan Avery")
        XCTAssertEqual(detail.commits.map(\.title), ["feat: x"])
        XCTAssertEqual(transport.requests(to: "\(base)/pushes/77").first?.queryValue("includeCommits"), "100")
    }

    func testPushDetailWithoutIdIsNotFound() async {
        do {
            _ = try await sut.pushDetail(CodePushReference(branch: "main"), in: repository)
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .notFound)
        }
    }
}
