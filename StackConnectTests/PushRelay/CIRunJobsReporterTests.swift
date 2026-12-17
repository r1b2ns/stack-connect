import XCTest
@testable import StackConnect

@MainActor
private final class StubActivityKeys: CIRunActivityKeysProviding {
    var keys: Set<String> = []
    func activeRunKeys() -> Set<String> { keys }
}

@MainActor
private final class SpyJobsReporter: CIRunJobsReporting {
    private(set) var reports: [(jobs: [CodePipelineJob], runId: String, repositoryId: String, accountId: String)] = []
    func report(jobs: [CodePipelineJob], of run: CodePipelineRun, in repository: CodeRepository, accountId: String) -> Task<Void, Never>? {
        reports.append((jobs, run.id, repository.id, accountId))
        return nil
    }
}

/// Regression: a GitHub webhook created after a run started missed the
/// jobs' `queued` events, so a job waiting for a runner never showed in the
/// CI Live Activity while the in-app card (GitHub API) showed it. The app
/// now sends the jobs it reads to the relay (`POST /v1/run-jobs`) for a
/// live GitHub run with an active activity on this device, deduplicated and
/// throttled per run; a 404 from the relay is harmless.
@MainActor
final class CIRunJobsReporterTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var activities: StubActivityKeys!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private let repository = CodeHostFixtures.repository(.github, path: "octo/hello")
    private let accountId = "code.1"
    private var runKey: String { CIRunActivityAttributes.runKey(accountId: accountId, repositoryId: repository.id, runId: "run-1") }

    override func setUp() async throws {
        try await super.setUp()
        relay = MockPushRelayClient(identity: .fixture)
        activities = StubActivityKeys()
        activities.keys = [CIRunActivityAttributes.runKey(accountId: "code.1", repositoryId: "github:octo/hello", runId: "run-1")]
    }

    private func makeSUT() -> CIRunJobsReporter {
        CIRunJobsReporter(relay: relay, activities: activities, now: { [unowned self] in self.clock })
    }

    private func liveRun() -> CodePipelineRun { CodeHostFixtures.run(nil, state: .running) }

    /// A GitHub job as `GitHubCodeHostProvider.map` builds it.
    private func job(_ id: Int, _ name: String, status: String, conclusion: String? = nil, attempt: Int? = 1,
                     startedAt: String? = "2027-01-15T08:00:00Z") -> CodePipelineJob {
        GitHubCodeHostProvider.map(GitHubJob(id: id, name: name, status: status, conclusion: conclusion, startedAt: startedAt,
                                             completedAt: nil, htmlURL: nil, steps: nil, runAttempt: attempt), runId: "run-1")
    }

    @discardableResult
    private func report(_ sut: CIRunJobsReporter, _ jobs: [CodePipelineJob], run: CodePipelineRun? = nil,
                        repository: CodeRepository? = nil) async -> Bool {
        let task = sut.report(jobs: jobs, of: run ?? liveRun(), in: repository ?? self.repository, accountId: accountId)
        await task?.value
        return task != nil
    }

    // MARK: - Mapping

    func testStatesMapLikeTheRelay() {
        let cases: [(String, String?, PushRelayRunJobs.State)] = [
            ("queued", nil, .queued), ("requested", nil, .queued), ("pending", nil, .queued),
            ("waiting", nil, .manual), ("in_progress", nil, .running),
            ("completed", "success", .succeeded), ("completed", "failure", .failed), ("completed", "timed_out", .failed),
            ("completed", "cancelled", .cancelled), ("completed", "skipped", .skipped),
            ("completed", "neutral", .neutral), ("completed", "action_required", .neutral),
            ("completed", "startup_failure", .neutral), ("completed", "stale", .neutral), ("completed", nil, .neutral)
        ]
        for (status, conclusion, expected) in cases {
            XCTAssertEqual(CIRunJobsReporter.relayState(of: job(1, "ios", status: status, conclusion: conclusion)), expected,
                           "\(status)/\(conclusion ?? "nil")")
        }
    }

    func testTheRequestCarriesIdsNamesStartTimesAndTheAttempt() async throws {
        let startedAt = try Int(XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-15T08:00:00Z")).timeIntervalSince1970)
        await report(makeSUT(), [
            job(101, "ios", status: "queued", attempt: 2, startedAt: nil),
            job(102, " android ", status: "in_progress", attempt: 2)
        ])

        let sent = try XCTUnwrap(relay.runJobsReports.first)
        XCTAssertEqual(sent.runKey, runKey)
        XCTAssertEqual(sent.attempt, 2)
        XCTAssertEqual(sent.jobs, [
            PushRelayRunJobs.Job(id: "101", name: "ios", state: .queued, startedAt: nil),
            PushRelayRunJobs.Job(id: "102", name: "android", state: .running, startedAt: startedAt)
        ])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(sent)) as? [String: Any])
        let first = try XCTUnwrap((json["jobs"] as? [[String: Any]])?.first)
        XCTAssertTrue(first["startedAt"] is NSNull, "A job not started sends startedAt: null")
    }

    func testPlaceholdersAndBlankNamesAreLeftOutAndLongNamesClipped() async throws {
        var placeholder = job(0, "deploy", status: "queued")
        placeholder.isPlaceholder = true
        let long = String(repeating: "x", count: 300)

        await report(makeSUT(), [placeholder, job(5, "   ", status: "queued"), job(6, long, status: "queued")])

        let sent = try XCTUnwrap(relay.runJobsReports.first)
        XCTAssertEqual(sent.jobs.map(\.id), ["6"])
        XCTAssertEqual(sent.jobs.first?.name.count, PushRelayRunJobs.maxNameLength)
        XCTAssertEqual(sent.attempt, 1)
    }

    // MARK: - When

    func testOnlyRunsWithAnActiveActivityOnThisDevice() async {
        activities.keys = ["code.1|github:octo/hello|other-run"]

        let started = await report(makeSUT(), [job(1, "ios", status: "queued")])

        XCTAssertFalse(started)
        XCTAssertTrue(relay.runJobsReports.isEmpty)
    }

    func testOnlyGitHub() async {
        let gitlab = CodeHostFixtures.repository(.gitlab, path: "octo/hello")
        activities.keys = [CIRunActivityAttributes.runKey(accountId: accountId, repositoryId: gitlab.id, runId: "run-1")]

        await report(makeSUT(), [job(1, "ios", status: "queued")], repository: gitlab)

        XCTAssertTrue(relay.runJobsReports.isEmpty)
    }

    func testNotForAFinishedRun() async {
        await report(makeSUT(), [job(1, "ios", status: "completed", conclusion: "success")],
                     run: CodeHostFixtures.run(.succeeded, state: .completed))

        XCTAssertTrue(relay.runJobsReports.isEmpty)
    }

    func testNotWithoutARelayRegistration() async {
        relay.identity = nil

        await report(makeSUT(), [job(1, "ios", status: "queued")])

        XCTAssertTrue(relay.runJobsReports.isEmpty)
    }

    // MARK: - Dedupe and throttle

    func testTheSameListIsSentOnce() async {
        let sut = makeSUT()
        let jobs = [job(1, "ios", status: "queued"), job(2, "android", status: "in_progress")]

        await report(sut, jobs)
        clock.addTimeInterval(60)
        await report(sut, jobs)

        XCTAssertEqual(relay.runJobsReports.count, 1)
    }

    func testAChangeWithinTenSecondsWaitsForTheNextReadAfterThem() async {
        let sut = makeSUT()

        await report(sut, [job(1, "ios", status: "queued")])
        clock.addTimeInterval(5)
        await report(sut, [job(1, "ios", status: "in_progress")])
        XCTAssertEqual(relay.runJobsReports.count, 1, "Throttled")

        clock.addTimeInterval(6)
        await report(sut, [job(1, "ios", status: "in_progress")])
        XCTAssertEqual(relay.runJobsReports.count, 2)
        XCTAssertEqual(relay.runJobsReports.last?.jobs.first?.state, .running)
    }

    func testEachRunIsThrottledOnItsOwn() async {
        let sut = makeSUT()
        let other = CodePipelineRun(id: "run-2", name: "CI", branch: "main", commitSHA: "abc", state: .running, conclusion: nil,
                                    rawStatus: "in_progress", startedAt: nil, finishedAt: nil, webURL: nil)
        activities.keys.insert(CIRunActivityAttributes.runKey(accountId: accountId, repositoryId: repository.id, runId: "run-2"))

        await report(sut, [job(1, "ios", status: "queued")])
        await report(sut, [job(9, "ios", status: "queued")], run: other)

        XCTAssertEqual(relay.runJobsReports.map(\.runKey).count, 2)
    }

    // MARK: - Relay answers

    func testUnknownRunIsHarmlessAndNotResent() async {
        relay.runJobsError = .notFound
        let sut = makeSUT()
        let jobs = [job(1, "ios", status: "queued")]

        await report(sut, jobs)
        clock.addTimeInterval(60)
        await report(sut, jobs)

        XCTAssertEqual(relay.runJobsReports.count, 1, "404 unknown run: a no-op, the same list isn't sent again")
    }

    func testAFailureIsRetriedOnALaterReadAfterTheThrottle() async {
        relay.runJobsError = .server(statusCode: 503)
        let sut = makeSUT()
        let jobs = [job(1, "ios", status: "queued")]

        await report(sut, jobs)
        clock.addTimeInterval(3)
        await report(sut, jobs)
        XCTAssertEqual(relay.runJobsReports.count, 1, "Still throttled")

        relay.runJobsError = nil
        clock.addTimeInterval(10)
        await report(sut, jobs)
        XCTAssertEqual(relay.runJobsReports.count, 2)
    }

    // MARK: - Sync wiring

    func testTheCodeHostSyncHandsALiveGitHubRunsJobsToTheReporter() async throws {
        let storage = MockPersistentStorable()
        let account = CodeHostFixtures.account(.github, id: "code.1")
        let provider = MockCodeHostProvider(host: .github, user: .success(CodeHostUser(login: "octocat")))
        var repository = CodeHostFixtures.repository(.github, path: "octo/hello")
        repository.lastActivityAt = clock.addingTimeInterval(-600)
        try await storage.save(account, id: account.id)
        try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: [repository], fetchedAt: clock.addingTimeInterval(-60)),
                               id: CodeRepositoryListCache.storageId(accountId: account.id))
        let run = CodePipelineRun(id: "run-1", name: "CI", branch: "main", commitSHA: "abc", state: .running, conclusion: nil,
                                  rawStatus: "in_progress", startedAt: clock.addingTimeInterval(-60), finishedAt: nil, webURL: nil)
        provider.recentRuns[repository.id] = .success([run])
        provider.jobsByRun["run-1"] = .success([job(1, "ios", status: "queued")])
        let spy = SpyJobsReporter()
        let now = clock

        _ = await CodeHostAccountSync(account: account, provider: provider, storage: storage, now: { now }, jobsReporter: spy).run()

        XCTAssertEqual(spy.reports.count, 1)
        XCTAssertEqual(spy.reports.first?.runId, "run-1")
        XCTAssertEqual(spy.reports.first?.repositoryId, "github:octo/hello")
        XCTAssertEqual(spy.reports.first?.accountId, "code.1")
        XCTAssertEqual(spy.reports.first?.jobs.map(\.id), ["1"])
    }
}
