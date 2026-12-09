#if DEBUG
import XCTest
@testable import StackConnect

/// The fake data mode's deliveries (`FakeDeliveryCatalog`), what Today's
/// delivery UI tests rely on: the white label's running, ready and failed
/// deliveries (the running one's stages for the live run card), and
/// Trailhead for Android's internal-track delivery.
@MainActor
final class FakeDeliveryDataTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_800_000_000))
    private let flags = FeatureFlags.testing([.today: true, .azureDevOpsAccounts: true, .gitlabAccounts: true])

    /// What the sync would store in fake mode with the Azure DevOps account.
    private func storedWhiteLabel() async throws -> MockPersistentStorable {
        let storage = MockPersistentStorable()
        for account in FakeDataSeeder.accounts(clock: clock, includesGooglePlay: false, codeHosts: [.azureDevOps]) {
            try await storage.save(account, id: account.id)
        }
        let accountId = FakeDataSeeder.AccountID.northwindAppStore
        for seed in FakeDeliveryCatalog.appSeeds {
            let app = AppModel(id: seed.id, name: seed.name, bundleId: seed.bundleId, platform: "IOS", accountId: accountId)
            try await storage.save(app, id: "\(accountId).\(app.id)")
        }
        for (_, snapshots) in FakeDataSeeder.codeHostTodaySnapshots(clock: clock, codeHosts: [.azureDevOps]) {
            for snapshot in snapshots {
                try await storage.save(snapshot, id: snapshot.storageId)
            }
        }
        let project = FakeDeliveryCatalog.project(clock: clock)
        try await storage.save(project, id: ProjectModel.storageId(for: project.id))

        let team = try XCTUnwrap(FakeAppStoreConnectCatalog.makeTeams(clock: clock, includesWhiteLabel: true)
            .first { $0.issuerId == FakeAppStoreConnectCatalog.northwindIssuerId })
        for seed in FakeDeliveryCatalog.appSeeds {
            let builds = team.state.read { $0.builds[seed.id] ?? [] }.map(AppleAccountConnection.mapBuildInfo)
            let history = DeliveryTestFlightBuilds.merged(fresh: builds, previous: nil, accountId: accountId, appId: seed.id, now: clock.now)
            try await storage.save(history, id: history.storageId)
        }
        return storage
    }

    func testTheWhiteLabelHasARunningAReadyAndAFailedDelivery() async throws {
        let storage = try await storedWhiteLabel()

        let deliveries = await DeliveryDataLoader(storage: storage, featureFlags: flags).deliveries(now: clock.now)
        let byRun = Dictionary(uniqueKeysWithValues: deliveries.map { ($0.run.id, $0) })

        XCTAssertEqual(byRun[FakeDeliveryCatalog.runningRunId]?.state, .running)
        let ready = try XCTUnwrap(byRun[FakeDeliveryCatalog.readyRunId])
        XCTAssertEqual(ready.state, .ready)
        XCTAssertEqual(ready.targets.map(\.app.name), ["Amperia QA"])
        XCTAssertEqual(ready.targets.first?.build.buildNumber, FakeDeliveryCatalog.readyBuildNumber)
        XCTAssertEqual(ready.link, .project(name: FakeDeliveryCatalog.projectName))
        let failed = try XCTUnwrap(byRun[FakeDeliveryCatalog.failedRunId])
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.stages.map(\.status), [.done, .failed, .notStarted, .notStarted, .notStarted])
    }

    func testTheLiveRunsCarryTheirStagesForTheLiveRunCard() throws {
        let azure = FakeDataSeeder.codeHostTodaySnapshots(clock: clock, codeHosts: [.azureDevOps]).flatMap(\.1)
        let whiteLabel = try XCTUnwrap(azure.first { $0.repository.fullPath == FakeDeliveryCatalog.repositoryPath })
        let live = try XCTUnwrap(whiteLabel.runs.first { $0.id == FakeDeliveryCatalog.runningRunId })

        let stages = try XCTUnwrap(whiteLabel.progress(of: live))
        XCTAssertTrue(stages.isStages)
        XCTAssertEqual(stages.segments.map(\.name), ["Build", "Test", "Deploy"])
        XCTAssertEqual(stages.segments.map(\.state), [.succeeded, .running, .waiting])
        XCTAssertEqual(stages.current?.job, "Run UI tests")
        XCTAssertEqual(whiteLabel.runProgress?.count, 1, "only the live run")

        let github = FakeDataSeeder.codeHostTodaySnapshots(clock: clock, codeHosts: [.github]).flatMap(\.1)
        let trailhead = try XCTUnwrap(github.first { $0.repository.fullPath == "northwind-labs/trailhead-ios" })
        let release = try XCTUnwrap(trailhead.runs.first(where: \.isLive))
        let jobs = try XCTUnwrap(trailhead.progress(of: release))
        XCTAssertFalse(jobs.isStages, "GitHub: flat jobs")
        XCTAssertEqual(jobs.segments.map(\.name), ["Build", "Archive and upload"])
    }

    func testTheFailedRunHasItsFailingJob() async throws {
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .azureDevOps, clock: clock)
            .first { $0.repository.fullPath == FakeDeliveryCatalog.repositoryPath })

        let jobs = repository.jobs[FakeDeliveryCatalog.failedRunId] ?? []

        XCTAssertEqual(jobs.first { $0.status == .failed }?.id, FakeDeliveryCatalog.failedJobId)
        XCTAssertNotNil(repository.excerpts[FakeDeliveryCatalog.failedJobId])
        XCTAssertEqual(repository.latestRun?.id, FakeDeliveryCatalog.runningRunId)
    }

    func testTheWhiteLabelAppsOnlyComeWithTheFlags() {
        let plain = FakeAppStoreConnectCatalog.makeTeams(clock: clock)
            .first { $0.issuerId == FakeAppStoreConnectCatalog.northwindIssuerId }

        let names = plain?.state.read { $0.apps.map(\.name) } ?? []

        XCTAssertFalse(names.contains("Amperia"), "the App Store screenshots stay unchanged")
        XCTAssertTrue(names.contains("Trailhead"))
    }

    func testTrailheadForAndroidReachedTheInternalTrackAfterItsDeployRun() throws {
        let seen = FakeDeliveryCatalog.trailheadVersionCodesSeen(clock: clock)
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .gitlab, clock: clock)
            .first { $0.repository.fullPath == "northwind/mobile/trailhead-android" })
        let run = try XCTUnwrap(repository.recentRuns.first { $0.id == FakeDeliveryCatalog.playRunId })

        let builds = DeliveryDataLoader.storeBuilds(of: seen, appKey: "play")

        XCTAssertEqual(builds.map(\.id), ["internal.\(FakeDeliveryCatalog.playVersionCode)"])
        let build = try XCTUnwrap(builds.first)
        let started = try XCTUnwrap(run.startedAt)
        let finished = try XCTUnwrap(run.finishedAt)
        XCTAssertGreaterThan(build.earliest, started)
        XCTAssertLessThan(build.latest, finished.addingTimeInterval(DeliveryCorrelator.grace))
        // Every other code is a baseline: the sync adds no new sighting.
        let summaries = FakeGooglePlayCatalog.trailhead.tracks.flatMap { track in track.releases.flatMap(\.versionCodes) }
        let sighted = seen.tracks.values.flatMap { $0.map(\.versionCode) }
        XCTAssertEqual(Set(summaries), Set(sighted))
    }
}
#endif
