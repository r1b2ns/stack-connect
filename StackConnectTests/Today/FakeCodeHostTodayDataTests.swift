#if DEBUG
import XCTest
@testable import StackConnect

/// The fake data mode's code host Today data (plan `today.md` §10 phases 2
/// and 3): what the UI tests rely on — a running and a failed run, the
/// failed run's jobs and excerpt, a review request for the fake user, a new
/// tag, pull request comments and activity events on the three hosts.
@MainActor
final class FakeCodeHostTodayDataTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_800_000_000))

    func testTheGitHubSnapshotsHoldARunningAndAFailedRun() throws {
        let seeded = FakeDataSeeder.codeHostTodaySnapshots(clock: clock, codeHosts: [.github])
        let (account, snapshots) = try XCTUnwrap(seeded.first)
        let runs = snapshots.flatMap(\.runs)

        XCTAssertEqual(account.user?.login, "northwind-labs")
        XCTAssertEqual(account.watchedRepositoryIds.count, snapshots.count)
        XCTAssertTrue(runs.contains { $0.id == FakeCodeHostCatalog.runningRunId && $0.status == .running })
        XCTAssertTrue(runs.contains { $0.id == FakeCodeHostCatalog.failedRunId && $0.status == .failed })
        let trailhead = try XCTUnwrap(snapshots.first { $0.repository.fullPath == "northwind-labs/trailhead-ios" })
        XCTAssertEqual(trailhead.tagsFirstSeenAt[FakeCodeHostCatalog.newTag], clock.date(hoursAgo: 1))
        XCTAssertTrue(snapshots.flatMap(\.pullRequests).contains { $0.awaitsReview(from: account.user!) })
    }

    func testTheSnapshotsHoldCommentsAndEventsForTodaysActivity() throws {
        let seeded = FakeDataSeeder.codeHostTodaySnapshots(clock: clock, codeHosts: [.github, .gitlab, .azureDevOps])
        let snapshots = seeded.flatMap(\.1)
        let trailhead = try XCTUnwrap(snapshots.first { $0.repository.fullPath == "northwind-labs/trailhead-ios" })
        let comments = try XCTUnwrap(trailhead.comments)

        XCTAssertTrue(comments.contains { $0.pullRequestNumber == FakeCodeHostCatalog.commentedPullRequest && $0.isReviewComment })
        XCTAssertEqual(trailhead.pullRequestTitle(FakeCodeHostCatalog.commentedPullRequest), "Bump version to 3.2.0")
        XCTAssertEqual(trailhead.commentsFetchedAt, clock.now)
        let gitlab = try XCTUnwrap(snapshots.first { $0.repository.host == .gitlab && $0.events?.isEmpty == false })
        XCTAssertTrue(gitlab.events?.contains { $0.kind == .merge && $0.number == FakeCodeHostCatalog.mergedMergeRequest } ?? false)
        let azure = snapshots.filter { $0.repository.host == .azureDevOps }.compactMap(\.events).joined()
        XCTAssertTrue(azure.contains { $0.kind == .merge })
        XCTAssertTrue(snapshots.flatMap { $0.events ?? [] }.contains { $0.kind == .push })

        let cards = snapshots.flatMap { CodeHostTodayProvider.commentCards(snapshot: $0, now: clock.now)
            + CodeHostTodayProvider.activityCards(snapshot: $0, now: clock.now) }
        XCTAssertGreaterThan(cards.count, TodaySection.activity.limit, "enough for See All")
    }

    /// Every code host card (live, failed and finished runs, tags, comments,
    /// activity, both numbers) opens a screen (now-tab.md §4.2).
    func testNoCodeHostCardOpensNothing() {
        let seeded = FakeDataSeeder.codeHostTodaySnapshots(clock: clock, codeHosts: [.github, .gitlab, .azureDevOps])
        let snapshots = seeded.flatMap(\.1)
        let users = Dictionary(seeded.compactMap { account, _ in account.user.map { (account.accountId, $0) } },
                               uniquingKeysWith: { first, _ in first })
        let cards = snapshots.flatMap { snapshot in
            CodeHostTodayProvider.runCards(snapshot: snapshot, now: clock.now)
                + CodeHostTodayProvider.tagCards(snapshot: snapshot, now: clock.now)
                + CodeHostTodayProvider.commentCards(snapshot: snapshot, now: clock.now)
                + CodeHostTodayProvider.activityCards(snapshot: snapshot, now: clock.now)
        } + CodeHostTodayProvider.metricCards(snapshots: snapshots, users: users, now: clock.now)

        let kinds = Set(cards.map(\.content.analyticsKind))
        for kind in ["pipeline_running", "pipeline_failed", "code_tag", "pull_request_comments", "code_merge",
                     "metric_open_pull_requests", "metric_pipelines_24h"] {
            XCTAssertTrue(kinds.contains(kind), "The walk covers \(kind)")
        }
        for card in cards {
            XCTAssertNotEqual(card.destination, .none, "\(card.content.analyticsKind) (\(card.section)) opens nothing")
        }
        XCTAssertEqual(cards.first { $0.content.analyticsKind == "metric_open_pull_requests" }?.destination,
                       .nowWidgetList(.pullRequests, newSince: nil))
        XCTAssertEqual(cards.first { $0.content.analyticsKind == "metric_pipelines_24h" }?.destination, .nowPipelineRuns)
    }

    /// The fake Home's Running Pipelines widget (seeded by
    /// `FakeDataBootstrap`): a live run with stages on each host, read from
    /// what the code host sync stores.
    func testTheRunningPipelinesWidgetListsALiveRunWithStagesOnEveryHost() throws {
        let seeded = FakeDataSeeder.codeHostTodaySnapshots(clock: clock, codeHosts: [.github, .gitlab, .azureDevOps])
        let content = RunningPipelinesContent.build(snapshots: seeded.flatMap(\.1),
                                                    syncedAccountIds: Set(seeded.map(\.0.accountId)))
        let runs = content.runs

        XCTAssertGreaterThanOrEqual(runs.count, 3)
        XCTAssertEqual(Set(runs.map(\.repository.host)), [.github, .gitlab, .azureDevOps])
        XCTAssertTrue(runs.allSatisfy { $0.progress?.segments.isEmpty == false }, "Every live run draws its stages or jobs")
        let gitlab = try XCTUnwrap(runs.first { $0.repository.host == .gitlab }?.progress)
        XCTAssertTrue(gitlab.isStages)
        XCTAssertEqual(gitlab.segments.map(\.name), ["setup", "build", "test", "update_jira"])
        let azure = try XCTUnwrap(runs.first { $0.repository.host == .azureDevOps }?.progress)
        XCTAssertTrue(azure.isStages)
        XCTAssertEqual(azure.segments.map(\.name), ["Build", "Test", "Deploy"])
    }

    func testTheProviderServesCommentsAndEventsSinceTheDate() async throws {
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let trailhead = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock)
            .first { $0.repository.fullPath == "northwind-labs/trailhead-ios" })

        let comments = try await provider.pullRequestComments(in: trailhead.repository, since: clock.date(hoursAgo: 2), pullRequests: [])
        let events = try await provider.activity(in: trailhead.repository, since: clock.date(hoursAgo: 2))

        XCTAssertEqual(comments.map(\.id), ["review.9001", "issue.9002"])
        XCTAssertEqual(events.map(\.id), ["gh-push-1", "gh-tag-1"])
    }

    func testTheProviderServesTheFailedRunsJobsAndExcerpt() async throws {
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let ledger = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock)
            .first { $0.repository.fullPath == "northwind-labs/ledger-pocket" })
        let found = try await provider.pipelineRun(id: FakeCodeHostCatalog.failedRunId, in: ledger.repository)
        let run = try XCTUnwrap(found)

        let jobs = try await provider.pipelineJobs(of: run, in: ledger.repository)
        let failed = try XCTUnwrap(jobs.first { $0.id == FakeCodeHostCatalog.failedJobId })
        let excerpt = try await provider.failingLogExcerpt(of: failed, in: ledger.repository)

        XCTAssertEqual(failed.failingStep?.name, "Run tests")
        XCTAssertTrue(excerpt?.contains("exit code 65") ?? false)
        let recent = try await provider.recentPipelineRuns(in: ledger.repository, since: clock.date(hoursAgo: 24))
        XCTAssertEqual(recent.map(\.id), [FakeCodeHostCatalog.failedRunId])
    }
}
#endif
