import XCTest
import StackCoreRust
@testable import StackConnect

/// The sync's delivery step (`DeliveryTargetsSync`, plan `today.md` §7): the
/// TestFlight builds of the apps a watched repository delivers to, kept
/// light, and the App Store Connect builds mapping.
@MainActor
final class DeliveryTargetsSyncTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var builds: SpyDeliveryBuilds!
    private var appDistribution: SpyAppDistribution!
    private var clock: Date!
    private let flags = FeatureFlags.testing([.today: true, .azureDevOpsAccounts: true])

    private let asc = AccountModel(id: "asc", name: "Northwind", providerType: .apple)
    private let azure = AccountModel(id: "az", name: "Northwind", providerType: .azureDevOps, authMethod: .accessToken)
    /// Named like no app: delivers nowhere.
    private let docs = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/docs", id: "docs")
    /// Named like Amperia's bundle ID plus a platform word: delivers to a1
    /// and a2 (`com.northwind.amperia[.qa]`).
    private let whiteLabel = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/amperia-ios", id: "wl")
    private let trailheadRepository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/trailhead-ios", id: "th")

    override func setUp() async throws {
        storage = MockPersistentStorable()
        builds = SpyDeliveryBuilds()
        appDistribution = SpyAppDistribution()
        clock = Date(timeIntervalSince1970: 1_800_000_000)
        try await storage.save(asc, id: asc.id)
        try await storage.save(azure, id: azure.id)
        for app in [app("a1", "Amperia", "com.northwind.amperia"), app("a2", "Amperia QA", "com.northwind.amperia.qa"),
                    app("a3", "Trailhead", "com.northwind.trailhead"), app("a4", "Ledger", "com.northwind.ledger")] {
            try await storage.save(app, id: "\(app.accountId).\(app.id)")
        }
        try await watch(docs)
    }

    private func app(_ id: String, _ name: String, _ bundleId: String) -> AppModel {
        AppModel(id: id, name: name, bundleId: bundleId, platform: "IOS", accountId: asc.id, iconUrl: nil, appStoreState: nil,
                 versionString: nil, lastModifiedDate: nil, isArchived: false, isFavorite: false)
    }

    private func watch(_ repository: CodeRepository) async throws {
        let snapshot = CodeHostRepositorySnapshot(accountId: azure.id, repository: repository, runs: [], pullRequests: [], tags: [],
                                                  tagsFirstSeenAt: [:], fetchedAt: clock)
        try await storage.save(snapshot, id: snapshot.storageId)
    }

    private func makeSUT(flags: FeatureFlags? = nil, recorder: (any DeliveryRecording)? = nil) -> DeliveryTargetsSync {
        DeliveryTargetsSync(storage: storage, keychain: MockKeyStorable(), builds: builds, appDistribution: appDistribution,
                            featureFlags: flags ?? self.flags, recorder: recorder, now: { [unowned self] in self.clock })
    }

    /// Watches the white label, which strongly matches a1 and a2.
    private func watchWhiteLabel() async throws {
        try await watch(whiteLabel)
    }

    private func stored(_ appId: String) async throws -> DeliveryTestFlightBuilds? {
        try await storage.fetch(DeliveryTestFlightBuilds.self, id: DeliveryTestFlightBuilds.storageId(accountId: asc.id, appId: appId))
    }

    private func build(_ id: String, number: String, state: String, minutesAgo: Double) -> BuildModel {
        BuildModel(id: id, version: number, marketingVersion: "3.6.0", processingState: state,
                   uploadedDate: clock.addingTimeInterval(-minutesAgo * 60), platform: "IOS")
    }

    // MARK: Scope

    func testOnlyTheAppsTheWatchedRepositoriesMatchAreRead() async throws {
        try await watchWhiteLabel()
        builds.answers["a1"] = [build("b1", number: "2041", state: "PROCESSING", minutesAgo: 5)]

        await makeSUT().run(failedAccountIds: [], notifies: false)

        XCTAssertEqual(Set(builds.calls), ["a1", "a2"])
        let history = try await stored("a1")
        XCTAssertEqual(history?.builds.map(\.buildNumber), ["2041"])
        XCTAssertEqual(history?.builds.first?.processingState, "PROCESSING")
        let other = try await stored("a3")
        XCTAssertNil(other)
    }

    func testARepositoryReadsTheAppsItStronglyMatches() async throws {
        try await watch(trailheadRepository)

        await makeSUT().run(failedAccountIds: [], notifies: false)

        XCTAssertEqual(builds.calls, ["a3"], "trailhead-ios ↔ com.northwind.trailhead; docs matches nothing")
    }

    func testAnAppMatchedBeforeIsStillRead() async throws {
        var memory = DeliveryMemory()
        memory.matchedApps[DeliveryApp.key(store: .testFlight, accountId: asc.id, appId: "a4")] = clock
        try await storage.save(memory, id: DeliveryMemory.storageId)

        await makeSUT().run(failedAccountIds: [], notifies: false)

        XCTAssertEqual(builds.calls, ["a4"])
    }

    func testNoWatchedRepositoryNoCall() async throws {
        try await storage.delete(CodeHostRepositorySnapshot.self,
                                 id: CodeHostRepositorySnapshot.storageId(accountId: azure.id, repositoryId: docs.id))

        await makeSUT().run(failedAccountIds: [], notifies: false)

        XCTAssertTrue(builds.calls.isEmpty)
    }

    func testAnAccountWhoseLegFailedIsSkipped() async throws {
        try await watchWhiteLabel()

        await makeSUT().run(failedAccountIds: [asc.id], notifies: false)

        XCTAssertTrue(builds.calls.isEmpty)
    }

    func testDeliveriesAreRecordedAfterTheBuildsNotifyingOnlyWhenAsked() async throws {
        let recorder = SpyDeliveryRecorder()

        await makeSUT(recorder: recorder).run(failedAccountIds: [], notifies: true)
        await makeSUT(recorder: recorder).run(failedAccountIds: [], notifies: false)

        XCTAssertEqual(recorder.calls, [true, false])
    }

    func testFlagOffReadsNothing() async throws {
        try await watchWhiteLabel()

        await makeSUT(flags: .testing([.today: false, .azureDevOpsAccounts: true])).run(failedAccountIds: [], notifies: false)

        XCTAssertTrue(builds.calls.isEmpty)
    }

    func testAFailureKeepsTheStoredBuilds() async throws {
        try await watchWhiteLabel()
        builds.answers["a1"] = [build("b1", number: "2041", state: "VALID", minutesAgo: 5)]
        await makeSUT().run(failedAccountIds: [], notifies: false)

        builds.failing = true
        await makeSUT().run(failedAccountIds: [], notifies: false)

        let history = try await stored("a1")
        XCTAssertEqual(history?.builds.map(\.id), ["b1"])
    }

    // MARK: Builds

    func testABuildSeenProcessingThenProcessedGetsItsProcessedTime() async throws {
        try await watchWhiteLabel()
        builds.answers["a1"] = [build("b1", number: "2041", state: "PROCESSING", minutesAgo: 5)]
        await makeSUT().run(failedAccountIds: [], notifies: false)

        clock = clock.addingTimeInterval(600)
        builds.answers["a1"] = [build("b1", number: "2041", state: "VALID", minutesAgo: 15)]
        await makeSUT().run(failedAccountIds: [], notifies: false)

        let history = try await stored("a1")
        XCTAssertEqual(history?.builds.first?.processedAt, clock)
        XCTAssertEqual(history?.builds.first?.storeBuild(appKey: "k")?.state, .ready)
    }

    func testMergeKeepsTheNewestBuildsAndAFirstSeenProcessedBuildHasNoProcessedTime() {
        let fresh = (0..<14).map { build("b\($0)", number: "\(2000 + $0)", state: "VALID", minutesAgo: Double(100 - $0)) }

        let merged = DeliveryTestFlightBuilds.merged(fresh: fresh, previous: nil, accountId: "asc", appId: "a1", now: clock)

        XCTAssertEqual(merged.builds.count, DeliveryTestFlightBuilds.limit)
        XCTAssertEqual(merged.builds.first?.buildNumber, "2013")
        XCTAssertNil(merged.builds.first?.processedAt)
    }

    func testAppStoreConnectBuildsMapToStoreBuilds() throws {
        let info = BuildInfo(
            id: "b-2041", appId: "a1", version: "2041", uploadedDate: "2026-12-08T10:20:00-08:00", expired: false,
            processingState: "PROCESSING", minOsVersion: "17.0", expirationDate: nil, marketingVersion: "3.6.0", platform: "IOS",
            externalBuildState: nil, internalBuildState: nil, autoNotifyEnabled: nil, betaReviewState: nil, submittedDate: nil,
            computedMinMacOsVersion: nil, computedMinVisionOsVersion: nil, buildAudienceType: "APP_STORE_ELIGIBLE",
            usesNonExemptEncryption: nil, iconUrl: "https://example.com/icon.png"
        )

        let entry = DeliveryTestFlightBuild(build: AppleAccountConnection.mapBuildInfo(info))
        let build = try XCTUnwrap(entry.storeBuild(appKey: "asc.asc.a1"))

        XCTAssertEqual(build.id, "b-2041")
        XCTAssertEqual(build.version, "3.6.0")
        XCTAssertEqual(build.buildNumber, "2041")
        XCTAssertEqual(build.state, .processing)
        XCTAssertEqual(build.latest, ISO8601DateFormatter().date(from: "2026-12-08T18:20:00Z"))
        XCTAssertEqual(build.earliest, build.latest)
        for (state, expected) in [("VALID", DeliveryStoreBuild.State.ready), ("FAILED", .failed), ("INVALID", .failed)] {
            var copy = entry
            copy.processingState = state
            XCTAssertEqual(copy.storeBuild(appKey: "k")?.state, expected, state)
        }
        var expired = entry
        expired.isExpired = true
        XCTAssertNil(expired.storeBuild(appKey: "k"))
    }
}

// MARK: - Doubles

@MainActor
final class SpyDeliveryBuilds: DeliveryBuildsFetching {
    var answers: [String: [BuildModel]] = [:]
    var failing = false
    private(set) var calls: [String] = []

    func recentBuilds(appId: String, account: AccountModel) async throws -> [BuildModel] {
        calls.append(appId)
        if failing { throw URLError(.timedOut) }
        return answers[appId] ?? []
    }
}

@MainActor
final class SpyAppDistribution: AppDistributionReleasesFetching {
    var answers: [String: [AppDistributionRelease]] = [:]
    var error: Error?
    private(set) var calls: [String] = []

    func releases(firebaseAppId: String, account: AccountModel) async throws -> [AppDistributionRelease] {
        calls.append(firebaseAppId)
        if let error { throw error }
        return answers[firebaseAppId] ?? []
    }
}
