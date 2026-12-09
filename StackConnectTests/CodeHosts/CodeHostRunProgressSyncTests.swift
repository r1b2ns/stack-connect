import XCTest
@testable import StackConnect

/// The live run stages the code host sync stores for Today's live run card
/// (`CodeHostAccountSync.runProgressCap`, `CodeHostRepositorySnapshot.
/// runProgress`): read only for queued / running runs, at most the cap per
/// account, dropped once the run ended, silent on failure; and the
/// snapshot's backward-compatible decoding.
@MainActor
final class CodeHostRunProgressSyncTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var provider: MockCodeHostProvider!
    private var projects: ProjectStore!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let account = CodeHostFixtures.account(.azureDevOps, id: "code.az")

    override func setUp() async throws {
        storage = MockPersistentStorable()
        provider = MockCodeHostProvider(host: .azureDevOps, user: .success(CodeHostUser(login: "northwind")))
        projects = ProjectStore(storage: storage, notificationCenter: NotificationCenter())
    }

    // MARK: - Helpers

    private func repo(_ name: String, hoursAgo: Double = 1) -> CodeRepository {
        var repository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/\(name)", id: name)
        repository.lastActivityAt = now.addingTimeInterval(-hoursAgo * 3600)
        return repository
    }

    private func run(_ id: String, state: CodePipelineState, conclusion: CodePipelineConclusion? = nil,
                     minutesAgo: Double) -> CodePipelineRun {
        CodePipelineRun(id: id, name: "ios-release", branch: "deploy/qa/contoso", commitSHA: "abc", state: state,
                        conclusion: state == .completed ? (conclusion ?? .succeeded) : nil, rawStatus: state.rawValue,
                        startedAt: now.addingTimeInterval(-minutesAgo * 60), finishedAt: state == .completed ? now : nil,
                        webURL: nil)
    }

    private func job(_ id: String, run: String, stage: String, state: CodePipelineState,
                     conclusion: CodePipelineConclusion? = nil) -> CodePipelineJob {
        CodePipelineJob(id: id, runId: run, name: "\(stage) job", stage: stage, state: state, conclusion: conclusion,
                        rawStatus: state.rawValue, startedAt: nil, finishedAt: nil, webURL: nil,
                        hold: state == .queued ? .previousStage : nil)
    }

    private func stagedJobs(run: String) -> [CodePipelineJob] {
        [job("\(run)-b", run: run, stage: "Build", state: .completed, conclusion: .succeeded),
         job("\(run)-t", run: run, stage: "Test", state: .running),
         job("\(run)-d", run: run, stage: "Deploy", state: .queued)]
    }

    private func makeSUT() -> CodeHostAccountSync {
        let clock = now
        return CodeHostAccountSync(account: account, provider: provider, storage: storage, projects: projects, now: { clock })
    }

    private func seed(_ repositories: [CodeRepository]) async throws {
        try await storage.save(account, id: account.id)
        let cache = CodeRepositoryListCache(accountId: account.id, repositories: repositories, fetchedAt: now.addingTimeInterval(-600))
        try await storage.save(cache, id: CodeRepositoryListCache.storageId(accountId: account.id))
    }

    private func snapshot(_ repository: CodeRepository) async throws -> CodeHostRepositorySnapshot {
        let stored = try await storage.fetch(CodeHostRepositorySnapshot.self,
                                             id: CodeHostRepositorySnapshot.storageId(accountId: account.id, repositoryId: repository.id))
        return try XCTUnwrap(stored)
    }

    // MARK: - Sync

    func testStoresTheStagesOfTheLiveRunsOnly() async throws {
        let ios = repo("ios")
        try await seed([ios])
        provider.recentRuns[ios.id] = .success([run("live", state: .running, minutesAgo: 11), run("done", state: .completed, minutesAgo: 60)])
        provider.jobsByRun["live"] = .success(stagedJobs(run: "live"))
        provider.jobsByRun["done"] = .success(stagedJobs(run: "done"))

        let change = await makeSUT().run()

        XCTAssertTrue(change.failedAccountIds.isEmpty)
        XCTAssertEqual(provider.jobsCalls, ["live"], "a finished run's jobs are never read by the sync")
        let stored = try await snapshot(ios)
        let progress = try XCTUnwrap(stored.runProgress?["live"])
        XCTAssertEqual(progress.segments.map(\.name), ["Build", "Test", "Deploy"])
        XCTAssertEqual(progress.segments.map(\.state), [.succeeded, .running, .waiting])
        XCTAssertTrue(progress.isStages)
        XCTAssertEqual(progress.fetchedAt, now)
        XCTAssertNil(stored.runProgress?["done"])
    }

    func testReadsAtMostTheCapPerAccountRunningFirst() async throws {
        let ios = repo("ios")
        let android = repo("android", hoursAgo: 2)
        try await seed([ios, android])
        provider.recentRuns[ios.id] = .success((0..<4).map { run("ios\($0)", state: .running, minutesAgo: Double($0 + 1)) })
        provider.recentRuns[android.id] = .success(
            [run("q0", state: .queued, minutesAgo: 0.5)] + (0..<3).map { run("and\($0)", state: .running, minutesAgo: Double($0) + 1.5) }
        )

        _ = await makeSUT().run()

        XCTAssertEqual(provider.jobsCalls.count, CodeHostAccountSync.runProgressCap)
        XCTAssertEqual(provider.jobsCalls, ["ios0", "and0", "ios1", "and1", "ios2"], "running before queued, the newest first")
        XCTAssertFalse(provider.jobsCalls.contains("q0"))
    }

    func testARunThatEndedDropsItsStages() async throws {
        let ios = repo("ios")
        try await seed([ios])
        provider.recentRuns[ios.id] = .success([run("r1", state: .running, minutesAgo: 5)])
        provider.jobsByRun["r1"] = .success(stagedJobs(run: "r1"))
        _ = await makeSUT().run()
        let firstValue = try await snapshot(ios)
        XCTAssertNotNil(firstValue.runProgress?["r1"])

        provider.recentRuns[ios.id] = .success([run("r1", state: .completed, minutesAgo: 5)])
        _ = await makeSUT().run()

        let second = try await snapshot(ios)
        XCTAssertNil(second.runProgress, "the run ended: its stages are gone")
        XCTAssertEqual(provider.jobsCalls, ["r1"], "an ended run is not read again")
    }

    func testAFailedReadIsSilentAndKeepsThePreviousStages() async throws {
        let ios = repo("ios")
        try await seed([ios])
        provider.recentRuns[ios.id] = .success([run("r1", state: .running, minutesAgo: 5), run("r2", state: .running, minutesAgo: 6)])
        provider.jobsByRun["r1"] = .success(stagedJobs(run: "r1"))
        _ = await makeSUT().run()

        provider.jobsByRun["r1"] = .failure(.server(statusCode: 500))
        provider.jobsByRun["r2"] = .failure(.notFound)
        let change = await makeSUT().run()

        XCTAssertTrue(change.failedAccountIds.isEmpty, "the account still synced")
        let storedMetadata = try await storage.fetch(SyncMetadata.self, id: "sync.account.\(account.id)")
        XCTAssertNil(try XCTUnwrap(storedMetadata).lastError)
        let stored = try await snapshot(ios)
        XCTAssertEqual(stored.runProgress?["r1"]?.segments.map(\.name), ["Build", "Test", "Deploy"], "the previous read stays")
        XCTAssertEqual(stored.runProgress?["r2"]?.segments.isEmpty, true, "r2's first read gave no jobs")
    }

    func testAnAccountWideFailureStopsTheReads() async throws {
        let ios = repo("ios")
        try await seed([ios])
        provider.recentRuns[ios.id] = .success([run("r1", state: .running, minutesAgo: 1), run("r2", state: .running, minutesAgo: 2)])
        provider.jobsByRun["r1"] = .failure(.rateLimited(retryAfter: 60))

        let change = await makeSUT().run()

        XCTAssertTrue(change.failedAccountIds.isEmpty, "the stages are extra: the sync itself succeeded")
        XCTAssertEqual(provider.jobsCalls, ["r1"], "no more calls after the host asked to slow down")
    }

    func testRunsForProgressIsEmptyWithoutLiveRuns() {
        let snapshot = CodeHostRepositorySnapshot(accountId: "a", repository: repo("ios"), runs: [run("done", state: .completed, minutesAgo: 3)],
                                                  pullRequests: [], tags: [], tagsFirstSeenAt: [:], fetchedAt: now)

        XCTAssertTrue(CodeHostAccountSync.runsForProgress(in: [snapshot]).isEmpty)
    }

    // MARK: - Codable

    func testASnapshotStoredBeforeTheStagesStillDecodes() throws {
        let stored = CodeHostRepositorySnapshot(accountId: "a", repository: repo("ios"), runs: [run("r1", state: .running, minutesAgo: 3)],
                                                pullRequests: [], tags: [], tagsFirstSeenAt: [:], fetchedAt: now)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(stored)) as? [String: Any])
        json.removeValue(forKey: "runProgress")
        let old = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(CodeHostRepositorySnapshot.self, from: old)

        XCTAssertNil(decoded.runProgress)
        XCTAssertEqual(decoded.runs.map(\.id), ["r1"])
    }

    func testTheStagesRoundTripAndAnUnknownStateReadsAsQueued() throws {
        let live = run("r1", state: .running, minutesAgo: 3)
        var stored = CodeHostRepositorySnapshot(accountId: "a", repository: repo("ios"), runs: [live],
                                                pullRequests: [], tags: [], tagsFirstSeenAt: [:], fetchedAt: now)
        stored.runProgress = ["r1": CodePipelineRunProgress(run: live, jobs: stagedJobs(run: "r1"), fetchedAt: now)]

        let data = try JSONEncoder().encode(stored)
        XCTAssertEqual(try JSONDecoder().decode(CodeHostRepositorySnapshot.self, from: data), stored)

        let newer = try XCTUnwrap(String(data: data, encoding: .utf8)).replacingOccurrences(of: "\"waiting\"", with: "\"paused\"")
        let decoded = try JSONDecoder().decode(CodeHostRepositorySnapshot.self, from: Data(newer.utf8))
        XCTAssertEqual(decoded.runProgress?["r1"]?.segments.last?.state, .queued)
    }
}
