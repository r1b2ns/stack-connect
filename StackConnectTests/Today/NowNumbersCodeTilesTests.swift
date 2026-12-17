import XCTest
@testable import StackConnect

/// Numbers' Open PRs and Pipelines tiles open the items they count: the
/// Pull requests list and the runs list, with the same counts as the tiles.
@MainActor
final class NowNumbersCodeTilesTests: XCTestCase {

    private typealias F = TodayFixtures

    private func run(_ id: String, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed,
                     minutesAgo: Double) -> CodePipelineRun {
        CodePipelineRun(id: id, name: "CI", branch: "main", commitSHA: "abc", state: state, conclusion: conclusion,
                        rawStatus: conclusion?.rawValue ?? state.rawValue, startedAt: F.now.addingTimeInterval(-minutesAgo * 60),
                        finishedAt: state == .completed ? F.now.addingTimeInterval(-(minutesAgo - 2) * 60) : nil, webURL: nil)
    }

    private func pull(_ number: Int, closed: Bool = false) -> CodePullRequest {
        var pull = CodeHostFixtures.pull(number)
        pull.createdAt = F.now.addingTimeInterval(-Double(number) * 3600)
        if closed { pull.closure = .merged }
        return pull
    }

    private func snapshot(_ path: String, accountId: String, runs: [CodePipelineRun] = [],
                          pulls: [CodePullRequest] = []) -> CodeHostRepositorySnapshot {
        CodeHostRepositorySnapshot(accountId: accountId, repository: CodeHostFixtures.repository(.github, path: path),
                                   runs: runs, pullRequests: pulls, tags: [], tagsFirstSeenAt: [:], fetchedAt: F.now)
    }

    /// Two accounts; `acme/shared` is watched by both (counted once).
    private var snapshots: [CodeHostRepositorySnapshot] {
        [
            snapshot("acme/orbit", accountId: "gh", runs: [
                run("1", .succeeded, minutesAgo: 30),
                run("2", .failed, minutesAgo: 90),
                run("3", nil, state: .running, minutesAgo: 5),
                run("old", .succeeded, minutesAgo: 60 * 30),
                run("x", .cancelled, minutesAgo: 10)
            ], pulls: [pull(1), pull(2), pull(9, closed: true)]),
            snapshot("acme/shared", accountId: "gh", runs: [run("4", .succeeded, minutesAgo: 60)], pulls: [pull(3)]),
            snapshot("acme/shared", accountId: "gl", runs: [run("4", .succeeded, minutesAgo: 60)], pulls: [pull(3)]),
            snapshot("acme/kite", accountId: "gl", runs: [run("5", .failed, minutesAgo: 1)], pulls: [pull(4)])
        ]
    }

    private func metric(_ kind: TodayMetricKind, in cards: [TodayCard]) throws -> (TodayMetric, TodayDestination) {
        let card = try XCTUnwrap(cards.first { if case .metric(let metric) = $0.content { return metric.kind == kind }; return false })
        guard case .metric(let metric) = card.content else { throw XCTSkip("not a metric") }
        return (metric, card.destination)
    }

    // MARK: Routing

    func testOpenPullRequestsOpensThePullRequestsListWithTheSameCount() throws {
        let cards = CodeHostTodayProvider.metricCards(snapshots: snapshots, users: [:], now: F.now)
        let (metric, destination) = try metric(.openPullRequests, in: cards)

        XCTAssertEqual(destination, .nowWidgetList(.pullRequests, newSince: nil))
        let rows = NowPullRequestsReader.rows(NowCodeHostData(snapshots: snapshots))
        XCTAssertEqual(Int(metric.value), 4, "Open ones only (the merged #9 left out), the shared repository once")
        XCTAssertEqual(rows.count, Int(metric.value), "The tile's number is the list's count")
    }

    func testPipelinesOpensTheRunsListWithTheSameCount() throws {
        let cards = CodeHostTodayProvider.metricCards(snapshots: snapshots, users: [:], now: F.now)
        let (metric, destination) = try metric(.pipelines, in: cards)

        XCTAssertEqual(destination, .nowPipelineRuns)
        let rows = NowPipelineRunsReader.rows(NowCodeHostData(snapshots: snapshots), now: F.now)
        XCTAssertEqual(Int(metric.value), 5, "Last 24 hours, cancelled left out, the shared repository once")
        XCTAssertEqual(rows.count, Int(metric.value), "The tile's number is the list's count")
    }

    // MARK: Runs reader

    func testRunsAreNewestFirstWithTheirAccountAndOpenTheirDetail() {
        let rows = NowPipelineRunsReader.rows(NowCodeHostData(snapshots: snapshots), now: F.now)

        let ids = rows.compactMap { row -> String? in
            guard case .pipelineRun(let item) = row.content else { return nil }
            return item.run.id
        }
        XCTAssertEqual(ids, ["5", "3", "1", "4", "2"])
        XCTAssertEqual(rows.map(\.accountId), ["gl", "gh", "gh", "gh", "gh"])
        let kite = CodeHostFixtures.repository(.github, path: "acme/kite")
        XCTAssertEqual(rows.first?.destination, .pipelineRun(run: run("5", .failed, minutesAgo: 1), repository: kite, accountId: "gl"))
    }

    // MARK: List

    func testTheRunsListShowsTheRunsGroupedByAccount() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(F.account("gh", name: "Acme GitHub", provider: .github), id: "gh")
        try await storage.save(F.account("gl", name: "Acme GitLab", provider: .gitlab), id: "gl")
        var data = NowWidgetData(connectedProviders: [.github, .gitlab])
        data.pipelineRuns = NowPipelineRunsReader.rows(NowCodeHostData(snapshots: snapshots), now: F.now)
        let analytics = MockAnalyticsTracker()
        let sut = NowWidgetListViewModel(kind: .pipelinesHealth, newSince: nil, content: .pipelineRuns, storage: storage,
                                         providers: [], widgetDataReader: StubNowWidgetDataReader(data), analytics: analytics,
                                         now: { F.now })

        sut.appeared()
        await sut.load()

        XCTAssertEqual(sut.uiState.rows.count, 5)
        XCTAssertEqual(sut.uiState.rowSections.map(\.label?.name), ["Acme GitLab", "Acme GitHub"])
        XCTAssertEqual(sut.uiState.content.analyticsValue, "pipeline_runs")
        let screen = analytics.trackedEvents.first { $0.name == AnalyticsEventName.screenView }
        XCTAssertEqual(screen?.parameters["kind"], .string("pipeline_runs"))
        guard case .pipelineRun = sut.open(try XCTUnwrap(sut.uiState.rows.first)) else { return XCTFail("Expected the run's detail") }
    }
}
