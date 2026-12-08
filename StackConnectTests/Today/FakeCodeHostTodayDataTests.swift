#if DEBUG
import XCTest
@testable import StackConnect

/// The fake data mode's code host Today data (plan `today.md` §10 phase 2):
/// what the UI tests rely on — a running and a failed run, the failed run's
/// jobs and excerpt, a review request for the fake user and a new tag.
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
