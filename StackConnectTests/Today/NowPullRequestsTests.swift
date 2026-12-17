import XCTest
@testable import StackConnect

/// Pull requests (plan `now-tab.md` §6.2, D8): the open pull / merge
/// requests of the watched repositories, newest first; each row opens the
/// pull request.
@MainActor
final class NowPullRequestsTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private let user = CodeHostUser(login: "ana")
    private let repository = CodeHostFixtures.repository(.github, path: "acme/orbit-ios")

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
    }

    private func pull(_ number: Int, author: String = "bob", reviewers: [String]? = nil, draft: Bool = false,
                      hoursAgo: Double) -> CodePullRequest {
        var pull = CodeHostFixtures.pull(number, draft: draft)
        pull.author = author
        pull.requestedReviewers = reviewers
        pull.createdAt = F.now.addingTimeInterval(-hoursAgo * 3600)
        return pull
    }

    private func snapshot(accountId: String = "gh", pulls: [CodePullRequest]) -> CodeHostRepositorySnapshot {
        CodeHostRepositorySnapshot(accountId: accountId, repository: repository, runs: [], pullRequests: pulls, tags: [],
                                   tagsFirstSeenAt: [:], fetchedAt: F.now)
    }

    private func numbers(_ rows: [NowWidgetRow]) -> [Int] {
        rows.compactMap { row in
            guard case .pullRequest(let item) = row.content else { return nil }
            return item.pull.number
        }
    }

    // MARK: Reader

    /// Regression: the widget listed review requests first, then the user's
    /// own; it is newest first now, whatever the role (the role stays on the
    /// row for its marker).
    func testPullRequestsAreNewestFirstWhateverTheirRole() {
        let data = NowCodeHostData(snapshots: [snapshot(pulls: [
            pull(1, hoursAgo: 1),
            pull(2, reviewers: ["ANA"], hoursAgo: 30),
            pull(3, author: "ana", hoursAgo: 20),
            pull(4, hoursAgo: 5),
            pull(5, reviewers: ["ana"], draft: true, hoursAgo: 1),
            pull(6, author: "ana", draft: true, hoursAgo: 1)
        ])], users: ["gh": user])

        let rows = NowPullRequestsReader.rows(data)

        // Same age (1, 5, 6): by row id.
        XCTAssertEqual(numbers(rows), [1, 5, 6, 4, 3, 2])
        let roles = rows.compactMap { row -> NowPullRequestItem.Role? in
            guard case .pullRequest(let item) = row.content else { return nil }
            return item.role
        }
        XCTAssertEqual(roles, [.other, .reviewRequested, .mine, .other, .mine, .reviewRequested])
        XCTAssertEqual(rows.last?.destination, .pullRequestComments(TodayPullRequestTarget(
            repository: repository, accountId: "gh", number: 2, title: "PR 2")))
        for row in rows {
            XCTAssertNotEqual(row.destination, .none, row.id)
            XCTAssertEqual(row.accountId, "gh", row.id)
        }
    }

    func testPullRequestsOfTwoAccountsAreMergedNewestFirst() {
        let other = CodeHostFixtures.repository(.github, path: "acme/orbit-android", id: "2")
        let data = NowCodeHostData(snapshots: [
            snapshot(accountId: "gh", pulls: [pull(1, reviewers: ["ana"], hoursAgo: 10), pull(2, hoursAgo: 1)]),
            CodeHostRepositorySnapshot(accountId: "gh2", repository: other, runs: [], pullRequests: [pull(3, hoursAgo: 5)], tags: [],
                                       tagsFirstSeenAt: [:], fetchedAt: F.now)
        ], users: ["gh": user])

        let rows = NowPullRequestsReader.rows(data)

        XCTAssertEqual(numbers(rows), [2, 3, 1])
        XCTAssertEqual(rows.map(\.accountId), ["gh", "gh2", "gh"])
    }

    func testWithoutTheTokenOwnerEveryPullRequestIsOthers() {
        let rows = NowPullRequestsReader.rows(NowCodeHostData(snapshots: [snapshot(pulls: [pull(1, reviewers: ["ana"], hoursAgo: 5),
                                                                                        pull(2, hoursAgo: 1)])]))
        XCTAssertEqual(numbers(rows), [2, 1])
    }

    func testThePullRequestOfTwoAccountsShowsOnceAsTheOneAskedToReview() {
        let data = NowCodeHostData(snapshots: [
            snapshot(accountId: "gh", pulls: [pull(7, reviewers: ["ana"], hoursAgo: 1)]),
            snapshot(accountId: "gh2", pulls: [pull(7, reviewers: ["ana"], hoursAgo: 1)])
        ], users: ["gh2": user])

        let rows = NowPullRequestsReader.rows(data)

        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.id, "pull.gh2.\(repository.id).7")
    }

    func testAClosedPullRequestIsLeftOut() {
        var merged = pull(1, hoursAgo: 1)
        merged.closure = .merged
        XCTAssertTrue(NowPullRequestsReader.rows(NowCodeHostData(snapshots: [snapshot(pulls: [merged])])).isEmpty)
    }

    // MARK: Now

    func testOnNowARowOpensThePullRequestAndIsTracked() async throws {
        var data = NowWidgetData(connectedProviders: [.github])
        data.pullRequests = NowPullRequestsReader.rows(NowCodeHostData(snapshots: [snapshot(pulls: [pull(1, hoursAgo: 1)])]))
        try await storage.save(NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .pullRequests)]), id: NowWidgetLayoutStore.storageId)
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(data), now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        let widget = try XCTUnwrap(sut.uiState.widgets.first)

        guard case .pullRequestComments(let target) = sut.open(try XCTUnwrap(widget.body.rows.first), in: widget.kind) else {
            return XCTFail("Expected the pull request")
        }
        XCTAssertEqual(target.number, 1)
        XCTAssertEqual(sut.openHeader(widget), .nowWidgetList(.pullRequests, newSince: nil))

        let tap = try XCTUnwrap(analytics.actions(of: .nowWidgetTap).first)
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.widget], .string("pull_requests"))
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.element], .string("row"))
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.destination], .string("pull_request"))
    }

    func testTheFullListShowsEveryPullRequest() async throws {
        var data = NowWidgetData(connectedProviders: [.github])
        data.pullRequests = NowPullRequestsReader.rows(NowCodeHostData(snapshots: [snapshot(pulls: (1...6).map { pull($0, hoursAgo: Double($0)) })]))
        let list = NowWidgetListViewModel(kind: .pullRequests, newSince: nil, storage: storage, providers: [],
                                          widgetDataReader: StubNowWidgetDataReader(data), analytics: analytics, now: { F.now })

        await list.load()

        XCTAssertEqual(list.uiState.rows.count, 6)
    }
}
