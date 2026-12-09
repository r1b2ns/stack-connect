import XCTest
@testable import StackConnect

/// `DeliveryCorrelator` and `DeliveryLinkResolver` (plan `today.md` §7):
/// which runs are deliveries, run ↔ store build, white label, overlapping
/// runs, states and stages.
final class DeliveryCorrelatorTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let repository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/ev-white-label", id: "wl")

    private lazy var amperia = DeliveryApp(store: .testFlight, accountId: "asc", appId: "a1", name: "Amperia", platform: "IOS")
    private lazy var amperiaQA = DeliveryApp(store: .testFlight, accountId: "asc", appId: "a2", name: "Amperia QA", platform: "IOS")
    private lazy var amperiaPlay = DeliveryApp(store: .googlePlay, accountId: "play", appId: "com.northwind.amperia", name: "Amperia")
    private lazy var amperiaFirebase = DeliveryApp(store: .appDistribution, accountId: "fb", appId: "1:123:ios:abc", name: "Amperia (ios)")

    // MARK: Builders

    private func minutes(_ value: Double) -> Date { now.addingTimeInterval(value * 60) }

    private func run(_ id: String, branch: String = "deploy/qa/amperia", startedMinutesAgo: Double, durationMinutes: Double? = nil,
                     conclusion: CodePipelineConclusion? = .succeeded, workflow: String = "deploy") -> CodePipelineRun {
        let finished = durationMinutes.map { minutes(-startedMinutesAgo + $0) }
        let state: CodePipelineState = finished == nil ? .running : .completed
        return CodePipelineRun(id: id, name: "Deploy", branch: branch, commitSHA: "sha-\(id)", state: state,
                               conclusion: finished == nil ? nil : conclusion, rawStatus: "x",
                               startedAt: minutes(-startedMinutesAgo), finishedAt: finished, webURL: nil,
                               workflowId: workflow, title: "Bump", author: "avery")
    }

    private func testFlight(_ id: String, app: DeliveryApp, number: String, uploadedMinutesAgo: Double,
                            state: DeliveryStoreBuild.State = .ready, processedMinutesAgo: Double? = nil) -> DeliveryStoreBuild {
        DeliveryStoreBuild(id: id, appKey: app.key, version: "3.6.0", buildNumber: number, earliest: minutes(-uploadedMinutesAgo),
                           latest: minutes(-uploadedMinutesAgo), state: state, processedAt: processedMinutesAgo.map { minutes(-$0) })
    }

    private func input(_ runs: [CodePipelineRun], apps: [DeliveryApp]? = nil, builds: [DeliveryStoreBuild] = [],
                       memory: DeliveryMemory = .empty, events: [CodeActivityEvent] = []) -> DeliveryCorrelator.Input {
        let apps = apps ?? [amperia]
        return DeliveryCorrelator.Input(
            repositories: [DeliveryRepositoryRuns(accountId: "az", repository: repository, runs: runs, events: events)],
            links: [repository.id: DeliveryLinkResolver.Link(kind: .project(name: "EV"), apps: apps)],
            builds: Dictionary(grouping: builds, by: \.appKey),
            memory: memory,
            now: now
        )
    }

    private func deliveries(_ input: DeliveryCorrelator.Input) -> [Delivery] {
        DeliveryCorrelator.deliveries(input)
    }

    private func statuses(_ delivery: Delivery?) -> [DeliveryStageStatus] {
        delivery?.stages.map(\.status) ?? []
    }

    // MARK: Run ↔ build

    func testOneRunOneTestFlightBuild() throws {
        let deploy = run("r1", startedMinutesAgo: 60, durationMinutes: 20)
        let build = testFlight("b1", app: amperia, number: "2041", uploadedMinutesAgo: 42, processedMinutesAgo: 30)

        let delivery = try XCTUnwrap(deliveries(input([deploy], builds: [build])).first)

        XCTAssertEqual(delivery.id, "az.\(repository.id).r1")
        XCTAssertEqual(delivery.state, .ready)
        XCTAssertEqual(delivery.targets.map(\.build.id), ["b1"])
        XCTAssertEqual(delivery.targets.first?.versionLabel, "3.6.0 (2041)")
        XCTAssertEqual(statuses(delivery), [.done, .done, .done, .done, .done])
        XCTAssertEqual(delivery.stage(.upload)?.startedAt, minutes(-42))
        XCTAssertEqual(delivery.stage(.processing)?.endedAt, minutes(-30))
        XCTAssertEqual(delivery.endedAt, minutes(-30))
        XCTAssertEqual(delivery.link, .project(name: "EV"))
    }

    func testABuildBeforeTheRunStartedIsNotItsBuild() {
        let deploy = run("r1", startedMinutesAgo: 30, durationMinutes: 10)
        let older = testFlight("b0", app: amperia, number: "2040", uploadedMinutesAgo: 45)

        let delivery = deliveries(input([deploy], builds: [older])).first

        XCTAssertEqual(delivery?.state, .waitingForStore, "finished 20 min ago: still in the grace window")
        XCTAssertTrue(delivery?.targets.isEmpty ?? false)
        XCTAssertEqual(statuses(delivery), [.done, .done, .current, .notStarted, .notStarted])
    }

    func testABuildWithinTheGraceWindowMatches() {
        let deploy = run("r1", startedMinutesAgo: 120, durationMinutes: 30)
        let late = testFlight("b1", app: amperia, number: "2041", uploadedMinutesAgo: 65)

        XCTAssertEqual(deliveries(input([deploy], builds: [late])).first?.targets.count, 1, "25 min after the run ended")
    }

    func testWhiteLabelOneRunSeveralApps() throws {
        let deploy = run("r1", startedMinutesAgo: 60, durationMinutes: 25)
        let builds = [testFlight("b1", app: amperia, number: "2041", uploadedMinutesAgo: 40),
                      testFlight("b2", app: amperiaQA, number: "2041", uploadedMinutesAgo: 39, state: .processing)]

        let delivery = try XCTUnwrap(deliveries(input([deploy], apps: [amperia, amperiaQA], builds: builds)).first)

        XCTAssertEqual(delivery.targets.map(\.app.name), ["Amperia", "Amperia QA"])
        XCTAssertEqual(delivery.state, .processing, "one target still processing")
        XCTAssertEqual(delivery.stage(.processing)?.status, .current)
        XCTAssertNil(delivery.endedAt)
    }

    func testOverlappingRunsTheBuildGoesToTheRunThatStartedLast() throws {
        let first = run("r1", startedMinutesAgo: 60, durationMinutes: 30)
        let second = run("r2", startedMinutesAgo: 45, durationMinutes: 25)
        let build = testFlight("b1", app: amperia, number: "2042", uploadedMinutesAgo: 25)

        let result = deliveries(input([first, second], builds: [build]))

        let byRun = Dictionary(uniqueKeysWithValues: result.map { ($0.run.id, $0) })
        XCTAssertEqual(byRun["r2"]?.targets.map(\.build.id), ["b1"])
        XCTAssertTrue(byRun["r1"]?.targets.isEmpty ?? true)
    }

    func testTheLatestBuildOfAnAppInTheWindowIsTheTarget() {
        let deploy = run("r1", startedMinutesAgo: 60, durationMinutes: 30)
        let builds = [testFlight("b1", app: amperia, number: "2041", uploadedMinutesAgo: 50),
                      testFlight("b2", app: amperia, number: "2042", uploadedMinutesAgo: 35)]

        XCTAssertEqual(deliveries(input([deploy], builds: builds)).first?.targets.map(\.build.id), ["b2"])
    }

    func testARunWithNoBuildAfterTheWindowIsNoDelivery() {
        let deploy = run("r1", startedMinutesAgo: 180, durationMinutes: 20)

        XCTAssertTrue(deliveries(input([deploy])).isEmpty, "a plain finished run")
    }

    // MARK: States

    func testRunningCI() throws {
        let deploy = run("r1", startedMinutesAgo: 4)
        let pushEvent = CodeActivityEvent(id: "p1", kind: .push, actor: "avery", ref: "deploy/qa/amperia", title: nil, number: nil,
                                          date: minutes(-5), webURL: nil, commitCount: nil)

        let delivery = try XCTUnwrap(deliveries(input([deploy], events: [pushEvent])).first)

        XCTAssertEqual(delivery.state, .running)
        XCTAssertEqual(statuses(delivery), [.done, .current, .notStarted, .notStarted, .notStarted])
        XCTAssertEqual(delivery.stage(.push)?.startedAt, minutes(-5), "the push before the run")
        XCTAssertEqual(delivery.currentStage?.kind, .ci)
    }

    func testAFailedRunFailsTheDeliveryAndLaterStagesNeverStart() throws {
        let deploy = run("r1", startedMinutesAgo: 30, durationMinutes: 8, conclusion: .failed)

        let delivery = try XCTUnwrap(deliveries(input([deploy])).first)

        XCTAssertEqual(delivery.state, .failed)
        XCTAssertEqual(statuses(delivery), [.done, .failed, .notStarted, .notStarted, .notStarted])
        XCTAssertEqual(delivery.endedAt, minutes(-22))
        XCTAssertEqual(delivery.currentStage?.kind, .ci)
    }

    func testProcessingFailedOnAppStoreConnect() throws {
        let deploy = run("r1", startedMinutesAgo: 60, durationMinutes: 20)
        let build = testFlight("b1", app: amperia, number: "2041", uploadedMinutesAgo: 42, state: .failed, processedMinutesAgo: 20)

        let delivery = try XCTUnwrap(deliveries(input([deploy], builds: [build])).first)

        XCTAssertEqual(delivery.state, .failed)
        XCTAssertEqual(statuses(delivery), [.done, .done, .done, .failed, .notStarted])
        XCTAssertEqual(delivery.endedAt, minutes(-20))
    }

    func testCancelledRunsAreNeverDeliveries() {
        let cancelled = run("r1", startedMinutesAgo: 10, durationMinutes: 2, conclusion: .cancelled)

        XCTAssertTrue(deliveries(input([cancelled])).isEmpty)
    }

    // MARK: Google Play and App Distribution

    func testPlayVersionCodeFirstSeenBetweenTwoChecks() throws {
        let deploy = run("r1", startedMinutesAgo: 60, durationMinutes: 20)
        // Absent at the check 55 min ago, present at the one 35 min ago.
        let code = DeliveryStoreBuild(id: "internal.2041", appKey: amperiaPlay.key, version: "3.6.0", buildNumber: "2041",
                                      earliest: minutes(-55), latest: minutes(-35), state: .ready, track: "internal")

        let delivery = try XCTUnwrap(deliveries(input([deploy], apps: [amperiaPlay], builds: [code])).first)

        XCTAssertEqual(delivery.state, .ready)
        XCTAssertEqual(delivery.targets.first?.build.track, "internal")
        XCTAssertEqual(delivery.stage(.processing)?.status, .skipped, "no processing on Google Play")
        XCTAssertEqual(delivery.endedAt, minutes(-35))
    }

    func testPlayVersionCodeSeenBeforeTheRunStartedIsNotItsBuild() {
        let deploy = run("r1", startedMinutesAgo: 60, durationMinutes: 20)
        let code = DeliveryStoreBuild(id: "internal.2040", appKey: amperiaPlay.key, buildNumber: "2040",
                                      earliest: minutes(-200), latest: minutes(-70), state: .ready, track: "internal")

        XCTAssertTrue(deliveries(input([deploy], apps: [amperiaPlay], builds: [code])).isEmpty)
    }

    func testAppDistributionReleaseByCreateTime() throws {
        let deploy = run("r1", startedMinutesAgo: 60, durationMinutes: 20)
        let release = DeliveryStoreBuild(id: "0a1b2c", appKey: amperiaFirebase.key, version: "3.6.0", buildNumber: "2041",
                                         earliest: minutes(-45), latest: minutes(-45), state: .ready)

        let delivery = try XCTUnwrap(deliveries(input([deploy], apps: [amperiaFirebase], builds: [release])).first)

        XCTAssertEqual(delivery.store, .appDistribution)
        XCTAssertEqual(delivery.state, .ready)
    }

    // MARK: Which runs

    func testANonDeliveryBranchIsIgnored() {
        let feature = run("r1", branch: "feature/maps", startedMinutesAgo: 60, durationMinutes: 20)
        let build = testFlight("b1", app: amperia, number: "2041", uploadedMinutesAgo: 45)

        XCTAssertTrue(deliveries(input([feature], builds: [build])).isEmpty)
    }

    func testReleaseBranchesAreDeliveries() {
        XCTAssertTrue(DeliveryCorrelator.isDeliveryBranch("release/3.6"))
        XCTAssertTrue(DeliveryCorrelator.isDeliveryBranch("deploy/qa/contoso"))
        XCTAssertFalse(DeliveryCorrelator.isDeliveryBranch("deploy/"))
        XCTAssertFalse(DeliveryCorrelator.isDeliveryBranch("main"))
        XCTAssertFalse(DeliveryCorrelator.isDeliveryBranch(nil))
    }

    func testAMainRunIsADeliveryOnlyAfterItsRepositoryDelivered() {
        let main = run("r1", branch: "main", startedMinutesAgo: 60, durationMinutes: 20)
        let build = testFlight("b1", app: amperia, number: "2041", uploadedMinutesAgo: 45)
        XCTAssertTrue(deliveries(input([main], builds: [build])).isEmpty, "never delivered: a plain run")

        var memory = DeliveryMemory()
        memory.matchedRepositories[repository.id] = minutes(-3000)
        XCTAssertEqual(deliveries(input([main], builds: [build], memory: memory)).first?.state, .ready)

        let running = run("r2", branch: "main", startedMinutesAgo: 3)
        XCTAssertTrue(deliveries(input([running], memory: memory)).isEmpty, "not shown before a build matched")
    }

    func testAPreviouslyMatchedMainWorkflowIsADeliveryFromItsFirstMinute() {
        let running = run("r2", branch: "main", startedMinutesAgo: 3)
        var memory = DeliveryMemory()
        memory.matchedWorkflowBranches[DeliveryMemory.workflowBranchKey(repositoryId: repository.id, run: running)] = minutes(-3000)

        XCTAssertEqual(deliveries(input([running], memory: memory)).first?.state, .running)
    }

    func testMemoryRemembersMatches() throws {
        let deploy = run("r1", startedMinutesAgo: 60, durationMinutes: 20)
        let delivery = try XCTUnwrap(deliveries(input([deploy], builds: [testFlight("b1", app: amperia, number: "1", uploadedMinutesAgo: 45)])).first)
        var memory = DeliveryMemory()

        memory.rememberMatches(of: delivery, at: now)

        XCTAssertNotNil(memory.matchedRuns[DeliveryMemory.runKey(repositoryId: repository.id, runId: "r1")])
        XCTAssertNotNil(memory.matchedWorkflowBranches[DeliveryMemory.workflowBranchKey(repositoryId: repository.id, run: deploy)])
        XCTAssertNotNil(memory.matchedRepositories[repository.id])
        XCTAssertNotNil(memory.matchedApps[amperia.key])
        memory.prune(now: now.addingTimeInterval(DeliveryMemory.retention + 1))
        XCTAssertTrue(memory.matchedRuns.isEmpty)
    }

    // MARK: Links

    private func catalogApp(_ store: DeliveryApp.Store, _ id: String, name: String, identifier: String) -> DeliveryCatalogApp {
        DeliveryCatalogApp(store: store, accountId: store == .googlePlay ? "play" : "asc", appId: id, name: name, identifier: identifier)
    }

    func testAProjectLinksTheRepositoryToItsAppsWithTheirNicknames() throws {
        let project = ProjectModel(name: "EV", links: [
            ProjectLink(item: .repository(accountId: "az", host: .azureDevOps, path: "northwind/mobile/EV-White-Label")),
            ProjectLink(item: .appStoreApp(accountId: "asc", appId: "a1"), nickname: "Voltly"),
            ProjectLink(item: .googlePlayApp(accountId: "play", packageName: "com.northwind.amperia")),
            ProjectLink(item: .firebaseApp(accountId: "fb", projectId: "amperia", appId: "1:123:android:x"))
        ])
        let catalog = [catalogApp(.testFlight, "a1", name: "Amperia", identifier: "com.northwind.amperia"),
                       catalogApp(.googlePlay, "com.northwind.amperia", name: "Amperia", identifier: "com.northwind.amperia")]

        let link = try XCTUnwrap(DeliveryLinkResolver.link(for: repository, projects: [project], catalog: catalog, firebaseAccountIds: ["fb"]))

        XCTAssertEqual(link.kind, .project(name: "EV"))
        XCTAssertEqual(link.apps.map(\.name), ["Voltly", "Amperia", "EV (android)"])
        XCTAssertEqual(link.apps.map(\.store), [.testFlight, .googlePlay, .appDistribution])
    }

    func testWithoutAProjectOnlyAStrongMatchLinks() throws {
        let trailheadIOS = CodeHostFixtures.repository(.github, path: "northwind-labs/trailhead-ios")
        let trailheadAndroid = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/trailhead-android")
        let maps = CodeHostFixtures.repository(.github, path: "northwind-labs/trailhead-maps")
        let catalog = [catalogApp(.testFlight, "a1", name: "Trailhead", identifier: "com.northwind.trailhead"),
                       catalogApp(.googlePlay, "com.northwind.trailhead", name: "Trailhead", identifier: "com.northwind.trailhead"),
                       catalogApp(.testFlight, "a2", name: "Ledger Pocket", identifier: "com.northwind.ledger")]

        let ios = try XCTUnwrap(DeliveryLinkResolver.link(for: trailheadIOS, projects: [], catalog: catalog))
        XCTAssertEqual(ios.kind, .strongMatch)
        XCTAssertEqual(ios.apps.map(\.store), [.testFlight], "the iOS repository, not the Play app")
        XCTAssertEqual(DeliveryLinkResolver.link(for: trailheadAndroid, projects: [], catalog: catalog)?.apps.map(\.store), [.googlePlay])
        XCTAssertNil(DeliveryLinkResolver.link(for: maps, projects: [], catalog: catalog), "a similar name is not strong")
        let named = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/Ledger Pocket")
        XCTAssertEqual(DeliveryLinkResolver.link(for: named, projects: [], catalog: catalog)?.apps.map(\.appId), ["a2"], "the app's name exactly")
    }

    func testARepositoryInAProjectWithoutStoreAppsDeliversNowhere() {
        let project = ProjectModel(name: "Docs", links: [
            ProjectLink(item: .repository(accountId: "az", host: .azureDevOps, path: repository.fullPath))
        ])
        let catalog = [catalogApp(.testFlight, "a1", name: "EV White Label", identifier: "com.northwind.ev")]

        XCTAssertNil(DeliveryLinkResolver.link(for: repository, projects: [project], catalog: catalog),
                     "a project decides: no strong-match fallback")
    }
}
