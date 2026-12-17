import XCTest
@testable import StackConnect

/// `CodeHostTodayProvider`: the stored code host snapshots → Today's cards
/// (plan `today.md` §5, §9): live runs, failures until a later success,
/// finished runs, new tags, open pull requests awaiting review and the
/// pipelines of the last 24 hours; only for accounts the sync covers.
@MainActor
final class CodeHostTodayProviderTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private let flagsOn = FeatureFlags.testing([.today: true])

    override func setUp() async throws {
        storage = MockPersistentStorable()
    }

    private let repository = CodeHostFixtures.repository(.github, path: "octo/hello")

    private func run(_ id: String, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed,
                     workflow: String = "ci", branch: String = "main", minutesAgo: Double) -> CodePipelineRun {
        var run = CodeHostFixtures.run(conclusion, state: state).with(id: id)
        run.workflowId = workflow
        run.branch = branch
        run.startedAt = F.now.addingTimeInterval(-minutesAgo * 60)
        run.finishedAt = state == .completed ? F.now.addingTimeInterval(-(minutesAgo - 5) * 60) : nil
        return run
    }

    private func snapshot(accountId: String = "gh", repository: CodeRepository? = nil, runs: [CodePipelineRun] = [],
                          pulls: [CodePullRequest] = [], tags: [CodeTag] = [], firstSeen: [String: Date] = [:]) -> CodeHostRepositorySnapshot {
        CodeHostRepositorySnapshot(accountId: accountId, repository: repository ?? self.repository, runs: runs, pullRequests: pulls,
                                   tags: tags, tagsFirstSeenAt: firstSeen, fetchedAt: F.now.addingTimeInterval(-60))
    }

    private func cards(_ snapshots: [CodeHostRepositorySnapshot], accounts: [AccountModel]? = nil,
                       flags: FeatureFlags? = nil, user: CodeHostUser? = nil) async throws -> [TodayCard] {
        for snapshot in snapshots {
            try await storage.save(snapshot, id: snapshot.storageId)
        }
        if let user {
            try await storage.save(CodeHostAccountSnapshot(accountId: "gh", user: user, watchedRepositoryIds: []),
                                   id: CodeHostAccountSnapshot.storageId(accountId: "gh"))
        }
        let accounts = accounts ?? [F.account("gh", provider: .github)]
        let sut = CodeHostTodayProvider(storage: storage, featureFlags: flags ?? flagsOn)
        return await sut.cards(context: TodayContext(now: F.now, accounts: Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })))
    }

    private func runCards(_ cards: [TodayCard]) -> [(String, TodaySection)] {
        cards.compactMap { card in
            if case .pipelineRun(let item) = card.content { return (item.run.id, card.section) }
            return nil
        }
    }

    // MARK: - Runs

    func testARunningRunIsLiveAndOpensTheRunDetail() async throws {
        let cards = try await cards([snapshot(runs: [run("live", nil, state: .running, minutesAgo: 3)])])

        let card = try XCTUnwrap(cards.first { $0.section == .live })
        XCTAssertEqual(card.content.analyticsKind, "pipeline_running")
        XCTAssertEqual(card.source, TodaySource(provider: .github, accountId: "gh"))
        XCTAssertEqual(card.priority, CodeHostTodayProvider.Priority.running)
        guard case .pipelineRun(let destinationRun, let destinationRepository, let accountId) = card.destination else {
            return XCTFail("Expected the run detail")
        }
        XCTAssertEqual(destinationRun.id, "live")
        XCTAssertEqual(destinationRepository, repository)
        XCTAssertEqual(accountId, "gh")
    }

    func testARunsFailureHasItsOwnIdAndAnotherRunsFailureIsANewOne() {
        let live = CodeHostTodayProvider.runCards(snapshot: snapshot(runs: [run("r1", nil, state: .running, minutesAgo: 3)]), now: F.now)
        XCTAssertEqual(live.map(\.id), ["today.run.gh.\(repository.id).r1"])

        let failed = CodeHostTodayProvider.runCards(snapshot: snapshot(runs: [run("r1", .failed, minutesAgo: 30)]), now: F.now)
        XCTAssertEqual(failed.map(\.id), ["today.run.gh.\(repository.id).r1.failed"], "The failure is its own occurrence")
        let failedAgain = CodeHostTodayProvider.runCards(snapshot: snapshot(runs: [run("r1", .failed, minutesAgo: 30)]), now: F.now)
        XCTAssertEqual(failedAgain.map(\.id), failed.map(\.id), "Same failure: same id")

        let nextFailure = CodeHostTodayProvider.runCards(snapshot: snapshot(runs: [
            run("r1", .failed, minutesAgo: 60), run("r2", .failed, minutesAgo: 20)
        ]), now: F.now)
        XCTAssertEqual(nextFailure.map(\.id), ["today.run.gh.\(repository.id).r2.failed"], "Another run fails: a new id")

        let finished = CodeHostTodayProvider.runCards(snapshot: snapshot(runs: [run("r3", .succeeded, minutesAgo: 30)]), now: F.now)
        XCTAssertEqual(finished.map(\.id), ["today.run.gh.\(repository.id).r3"], "Activity keeps the run's id")
    }

    func testTheLatestFailedRunOfAWorkflowNeedsAttention() async throws {
        let cards = try await cards([snapshot(runs: [
            run("ok", .succeeded, minutesAgo: 120),
            run("broke", .failed, minutesAgo: 30)
        ])])

        let runs = runCards(cards)
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs.first?.0, "broke")
        XCTAssertEqual(runs.first?.1, .attention)
        let card = try XCTUnwrap(cards.first { $0.section == .attention })
        XCTAssertEqual(card.dedupeKey, "run.github.octo/hello.ci.main")
        XCTAssertEqual(card.content.analyticsKind, "pipeline_failed")
    }

    func testAFailureSupersededByALaterSuccessLeaves() async throws {
        let cards = try await cards([snapshot(runs: [
            run("broke", .failed, minutesAgo: 60),
            run("fixed", .succeeded, minutesAgo: 20)
        ])])

        let runs = runCards(cards)
        XCTAssertEqual(runs.map(\.0), ["fixed"])
        XCTAssertEqual(runs.first?.1, .activity, "a finished run is activity")
        XCTAssertFalse(cards.contains { $0.section == .attention })
    }

    func testEachWorkflowAndBranchIsJudgedApart() async throws {
        let cards = try await cards([snapshot(runs: [
            run("main-fixed", .succeeded, minutesAgo: 10),
            run("main-broke", .failed, minutesAgo: 60),
            run("release-broke", .failed, branch: "release/2.5", minutesAgo: 50),
            run("lint-ok", .succeeded, workflow: "lint", minutesAgo: 40)
        ])])

        let runs = Dictionary(uniqueKeysWithValues: runCards(cards).map { ($0.0, $0.1) })
        XCTAssertEqual(runs, ["main-fixed": .activity, "release-broke": .attention, "lint-ok": .activity])
    }

    func testRunsOlderThanTheWindowLeaveActivity() async throws {
        let cards = try await cards([snapshot(runs: [run("old", .succeeded, minutesAgo: 25 * 60)])])

        XCTAssertTrue(runCards(cards).isEmpty)
    }

    func testTheSameRepositoryThroughTwoAccountsDedupesInTheFeed() async throws {
        let failed = run("broke", .failed, minutesAgo: 30)
        let cards = try await cards(
            [snapshot(accountId: "gh", runs: [failed]), snapshot(accountId: "gh2", runs: [failed])],
            accounts: [F.account("gh", provider: .github), F.account("gh2", provider: .github)]
        )

        XCTAssertEqual(runCards(cards).count, 2)
        let feed = TodayFeedBuilder.build(F.input(cards, accounts: [F.readyAccount("gh", provider: .github)]))
        XCTAssertEqual(feed.section(.attention)?.cards.count, 1)
    }

    // MARK: - Tags

    func testATagSeenRecentlyIsActivityAndOldOnesAreNot() async throws {
        let tags = [CodeTag(name: "v2"), CodeTag(name: "v1"), CodeTag(name: "gl", date: F.now.addingTimeInterval(-3600)),
                    CodeTag(name: "ancient", date: F.now.addingTimeInterval(-10 * 86_400))]
        let cards = try await cards([snapshot(tags: tags, firstSeen: [
            "v2": F.now.addingTimeInterval(-7200), "v1": .distantPast
        ])])

        let tagNames = cards.compactMap { card -> String? in
            if case .codeTag(let item) = card.content { return item.tag.name }
            return nil
        }
        XCTAssertEqual(Set(tagNames), ["v2", "gl"])
        let card = try XCTUnwrap(cards.first { $0.content.analyticsKind == "code_tag" })
        XCTAssertEqual(card.section, .activity)
        XCTAssertEqual(card.destination, .codeRepository(repository, accountId: "gh"))
    }

    // MARK: - Numbers

    func testOpenPullRequestsCountThoseAwaitingTheUsersReview() async throws {
        var mine = CodeHostFixtures.pull(1)
        mine.requestedReviewers = ["octocat"]
        var other = CodeHostFixtures.pull(2)
        other.requestedReviewers = ["bob"]
        let cards = try await cards([snapshot(pulls: [mine, other, CodeHostFixtures.pull(3)])], user: CodeHostUser(login: "octocat"))

        let metric = try XCTUnwrap(metric(.openPullRequests, in: cards))
        XCTAssertEqual(metric.value, 3)
        XCTAssertEqual(metric.breakdown, .awaitingReview(1))
        XCTAssertEqual(TodayMetricPresentation(metric: metric).caption, "1 awaiting your review")
    }

    func testPipelinesOfTheLast24HoursByOutcome() async throws {
        let cards = try await cards([snapshot(runs: [
            run("a", .succeeded, minutesAgo: 10), run("b", .failed, minutesAgo: 20),
            run("c", nil, state: .running, minutesAgo: 2), run("d", .succeeded, minutesAgo: 30),
            run("old", .succeeded, minutesAgo: 26 * 60)
        ])])

        let metric = try XCTUnwrap(metric(.pipelines, in: cards))
        XCTAssertEqual(metric.value, 4)
        XCTAssertEqual(metric.breakdown, .pipelines(succeeded: 2, failed: 1, running: 1))
    }

    func testNoPipelineMetricWithoutRuns() async throws {
        let cards = try await cards([snapshot()])

        XCTAssertNil(metric(.pipelines, in: cards))
        XCTAssertEqual(metric(.openPullRequests, in: cards)?.value, 0)
    }

    private func metric(_ kind: TodayMetricKind, in cards: [TodayCard]) -> TodayMetric? {
        cards.lazy.compactMap { card -> TodayMetric? in
            if case .metric(let metric) = card.content, metric.kind == kind { return metric }
            return nil
        }.first
    }

    // MARK: - Gates

    func testNothingWithoutACodeHostAccount() async throws {
        let stored = [snapshot(runs: [run("live", nil, state: .running, minutesAgo: 3)])]

        let noAccount = try await cards(stored, accounts: [F.account("apple")])

        XCTAssertTrue(noAccount.isEmpty)
    }

    /// The provider follows the sync (`SyncService.isSynced`: code hosts
    /// always). Flag `today` gates the Today screen that asks it, not the
    /// data: the Running Pipelines widget reads the same runs.
    func testTheRunsShowWhateverToday() async throws {
        let stored = [snapshot(runs: [run("live", nil, state: .running, minutesAgo: 3)])]

        let todayOff = try await cards(stored, flags: .testing([.today: false]))

        XCTAssertFalse(todayOff.isEmpty)
    }

    func testAnotherAccountsSnapshotsAreIgnored() async throws {
        let cards = try await cards([snapshot(accountId: "deleted", runs: [run("x", .failed, minutesAgo: 5)])])

        XCTAssertTrue(cards.isEmpty)
    }

    // MARK: - Presentation

    func testCardPresentationNamesTheHostWorkflowAndBranch() async throws {
        var failed = run("broke", .failed, minutesAgo: 30)
        failed.name = "Tests"
        failed.title = "Fix rounding"
        failed.author = "ana"
        let cards = try await cards([snapshot(runs: [failed])])
        let card = try XCTUnwrap(cards.first { $0.section == .attention })

        let presentation = TodayCardPresentation(card: card)

        XCTAssertEqual(presentation.leading, .codeHost(.github))
        XCTAssertEqual(presentation.title, "hello")
        XCTAssertEqual(presentation.subtitle, "Failed · Tests on main")
        XCTAssertEqual(presentation.detail, "Fix rounding · ana")
        XCTAssertEqual(presentation.providerName, "GitHub")
    }
}
