import XCTest
@testable import StackConnect

/// CI/CD health (plan `now-tab.md` §6.2, D7): one row per watched repository
/// with its run strip and latest status, failing repositories first; each
/// row opens the repository's runs.
@MainActor
final class NowPipelinesHealthTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
    }

    private func run(_ id: String, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed,
                     branch: String = "main", minutesAgo: Double) -> CodePipelineRun {
        CodePipelineRun(id: id, name: "CI", branch: branch, commitSHA: "abc", state: state, conclusion: conclusion,
                        rawStatus: conclusion?.rawValue ?? state.rawValue, startedAt: F.now.addingTimeInterval(-minutesAgo * 60),
                        finishedAt: state == .completed ? F.now.addingTimeInterval(-(minutesAgo - 2) * 60) : nil, webURL: nil)
    }

    private func snapshot(_ path: String, accountId: String = "gh", visibility: CodeRepositoryVisibility = .private,
                          runs: [CodePipelineRun]) -> CodeHostRepositorySnapshot {
        CodeHostRepositorySnapshot(accountId: accountId, repository: CodeHostFixtures.repository(.github, path: path, visibility: visibility),
                                   runs: runs, pullRequests: [], tags: [], tagsFirstSeenAt: [:], fetchedAt: F.now)
    }

    // MARK: Reader

    func testTheStripHoldsTheDefaultBranchsLatestCompletedRunsOldestFirst() throws {
        var runs = (1...12).map { run("m\($0)", $0 == 3 ? .failed : .succeeded, minutesAgo: Double($0 * 10)) }
        runs.append(run("dev", .failed, branch: "develop", minutesAgo: 3))
        runs.append(run("live", nil, state: .running, minutesAgo: 0.5))

        let item = try XCTUnwrap(NowPipelinesHealthReader.item(snapshot("acme/orbit", runs: runs)))

        XCTAssertEqual(item.branch, "main")
        XCTAssertEqual(item.strip.count, NowPipelinesHealthReader.stripLength)
        XCTAssertEqual(item.strip.last, .succeeded, "The newest completed run of main (m1) is last")
        XCTAssertEqual(item.strip.filter { $0 == .failed }.count, 1, "m3 failed; develop's failure is not main's")
        XCTAssertEqual(item.latest, .running, "The latest run, live or not")
        XCTAssertEqual(item.passRate ?? 0, 0.9, accuracy: 0.001)
    }

    func testWithoutARunOnTheDefaultBranchTheStripMixesEveryBranch() throws {
        let item = try XCTUnwrap(NowPipelinesHealthReader.item(snapshot("acme/orbit", runs: [run("1", .failed, branch: "feature", minutesAgo: 5)])))

        XCTAssertNil(item.branch)
        XCTAssertEqual(item.strip, [.failed])
    }

    func testFailingRepositoriesComeFirstThenRunningThenTheNewest() {
        let data = NowCodeHostData(snapshots: [
            snapshot("acme/green-old", runs: [run("1", .succeeded, minutesAgo: 300)]),
            snapshot("acme/green-new", runs: [run("2", .succeeded, minutesAgo: 10)]),
            snapshot("acme/running", runs: [run("3", nil, state: .running, minutesAgo: 400)]),
            snapshot("acme/red", runs: [run("4", .failed, minutesAgo: 500)]),
            snapshot("acme/idle", runs: []),
            snapshot("acme/red", accountId: "gh2", runs: [run("5", .failed, minutesAgo: 1)])
        ])

        let rows = NowPipelinesHealthReader.rows(data)

        XCTAssertEqual(rows.compactMap(name), ["red", "running", "green-new", "green-old"],
                       "No row without runs; the same repository through two accounts once")
        let red = CodeHostFixtures.repository(.github, path: "acme/red")
        XCTAssertEqual(rows.first?.destination, .codeRuns(red, accountId: "gh"))
        XCTAssertEqual(rows.first?.accountId, "gh", "The row's account (grouping by account)")
        for row in rows {
            XCTAssertNotEqual(row.destination, .none, row.id)
        }
    }

    private func name(_ row: NowWidgetRow) -> String? {
        guard case .pipelineHealth(let item) = row.content else { return nil }
        return item.repository.name
    }

    func testTheDataReaderReadsTheSyncedRepositories() async throws {
        let github = F.account("gh", provider: .github)
        try await storage.save(github, id: github.id)
        let stored = snapshot("acme/orbit", runs: [run("1", .succeeded, minutesAgo: 5)])
        try await storage.save(stored, id: stored.storageId)

        let data = await NowWidgetDataReader(storage: storage, featureFlags: .testing([:]), snapshot: { nil })
            .read(context: TodayContext(now: F.now, accounts: [github.id: github]))

        XCTAssertEqual(data.pipelinesHealth.compactMap(name), ["orbit"])
        XCTAssertEqual(data.body(for: NowWidgetConfiguration(kind: .pipelinesHealth))?.total, 1)
    }

    // MARK: Now and gallery

    func testOnNowARowOpensTheRunsAndTheTitleAndSeeAllTheFullList() async throws {
        var data = NowWidgetData(connectedProviders: [.github])
        data.pipelinesHealth = NowPipelinesHealthReader.rows(NowCodeHostData(snapshots: [snapshot("acme/orbit", runs: [run("1", .failed, minutesAgo: 5)])]))
        try await storage.save(NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .pipelinesHealth)]), id: NowWidgetLayoutStore.storageId)
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(data), now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        let widget = try XCTUnwrap(sut.uiState.widgets.first)

        let row = try XCTUnwrap(widget.body.rows.first)
        guard case .codeRuns = sut.open(row, in: widget.kind) else { return XCTFail("Expected the repository's runs") }
        XCTAssertEqual(sut.openHeader(widget), .nowWidgetList(.pipelinesHealth, newSince: nil))
        XCTAssertEqual(sut.seeAll(.pipelinesHealth), .nowWidgetList(.pipelinesHealth, newSince: nil))

        let tap = try XCTUnwrap(analytics.actions(of: .nowWidgetTap).first)
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.widget], .string("pipelines_health"))
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.destination], .string("code_runs"))
    }

    func testWithoutACodeHostTheGalleryOffersToConnectOne() throws {
        let sections = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: NowWidgetData(connectedProviders: [.apple]))
        let code = try XCTUnwrap(sections.first { $0.group == .code })
        let entry = try XCTUnwrap(code.entries.first { $0.kind == .pipelinesHealth })

        XCTAssertEqual(entry.action, .connect)
        XCTAssertEqual(entry.connect?.wizardEntry, .chooseKind)
        XCTAssertNil(NowWidgetConnect(kind: .pipelinesHealth, connected: [.gitlab]), "Any code host feeds it")
    }
}
