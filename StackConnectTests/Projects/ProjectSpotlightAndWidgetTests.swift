import Combine
import CoreSpotlight
import StackCore
import SwiftUI
import WidgetKit
import XCTest
@testable import StackConnect

/// Records what the indexer would write to Spotlight.
private actor RecordingSpotlightWriter: AppSpotlightIndexWriting {
    private(set) var writes: [[AppSpotlightEntry]] = []

    func replaceAll(with entries: [AppSpotlightEntry]) async throws {
        writes.append(entries)
    }
}

@MainActor
private final class WriteCounter {
    var count = 0
}

/// Phase 6 (plan `projects.md` §9): projects in Spotlight, the project
/// home-screen widget's snapshot and its configuration query.
@MainActor
final class ProjectSpotlightAndWidgetTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var directory: URL!
    private let asc = AccountModel(id: "asc", name: "Acme", providerType: .apple)
    private let github = CodeHostFixtures.account(.github, id: "gh")
    private let projectsOn = FeatureFlags.testing([.projects: true])
    private let projectsOff = FeatureFlags.testing([.projects: false])

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ProjectWidgetTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try await storage.save(asc, id: asc.id)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        storage = nil
        try await super.tearDown()
    }

    private var fileURL: URL { directory.appendingPathComponent(ProjectWidgetSnapshotStore.fileName) }

    private func saveProject(_ name: String, items: [LinkedItemRef], sortIndex: Int = 0) async throws -> ProjectModel {
        let project = ProjectModel(name: name, colorKey: .green, links: items.map { ProjectLink(item: $0) }, sortIndex: sortIndex)
        try await storage.save(project, id: project.storageId)
        return project
    }

    // MARK: - Spotlight

    func testProjectEntriesOpenTheProjectAndMatchItsItemNames() {
        let first = ProjectModel(name: "Trailhead", links: [ProjectLink(item: .appStoreApp(accountId: "asc", appId: "1"))], sortIndex: 0)
        let second = ProjectModel(name: "Ledger", sortIndex: 1)

        let entries = AppSpotlightIndexer.projectEntries(
            projects: [second, first],
            itemNames: [first.id: ["Trailhead iOS", "", "Trailhead iOS", "trailhead-ios"]]
        )

        XCTAssertEqual(entries.map(\.name), ["Trailhead", "Ledger"], "The projects list's order")
        XCTAssertEqual(entries[0].url, DeepLink.project(id: first.id).url)
        XCTAssertEqual(entries[0].accountId, AppSpotlightEntry.projectsDomain)
        XCTAssertEqual(entries[0].keywords, ["Trailhead iOS", "trailhead-ios"], "Each name once, no empty name")
        XCTAssertEqual(entries[0].bundleId, ProjectCopy.itemsLinked(1))
        XCTAssertEqual(entries[1].keywords, [])
        XCTAssertEqual(AppSpotlightIndexer.deepLinkURL(from: [CSSearchableItemActivityIdentifier: entries[0].url.absoluteString]),
                       entries[0].url, "A tapped project result opens its deep link")
    }

    func testRebuildIndexesProjectsWithTheirLinkedAppNamesWhileTheFlagIsOn() async throws {
        try await ProjectTestFixtures.seedApp(id: "1", name: "Trailhead", account: asc, in: storage)
        _ = try await saveProject("Northwind", items: [.appStoreApp(accountId: asc.id, appId: "1"), .appStoreApp(accountId: asc.id, appId: "gone")])
        let writer = RecordingSpotlightWriter()

        await AppSpotlightIndexer(storage: storage, writer: writer, featureFlags: projectsOn).rebuild()

        let writes = await writer.writes
        let entries = try XCTUnwrap(writes.last)
        let project = try XCTUnwrap(entries.first { $0.accountId == AppSpotlightEntry.projectsDomain })
        XCTAssertEqual(project.name, "Northwind")
        XCTAssertEqual(project.keywords, ["Trailhead"], "A removed item adds no keyword")
        XCTAssertTrue(entries.contains { $0.name == "Trailhead" && $0.accountId == asc.id }, "The app itself stays indexed")
    }

    func testFlagOffRemovesTheProjectsFromTheIndex() async throws {
        _ = try await saveProject("Northwind", items: [])
        let writer = RecordingSpotlightWriter()

        await AppSpotlightIndexer(storage: storage, writer: writer, featureFlags: projectsOff).rebuild()

        let writes = await writer.writes
        let entries = try XCTUnwrap(writes.last)
        XCTAssertFalse(entries.contains { $0.accountId == AppSpotlightEntry.projectsDomain }, "The index is replaced without projects")
    }

    func testADeletedProjectLeavesTheIndexOnTheNextProjectChange() async throws {
        let center = NotificationCenter()
        let project = try await saveProject("Northwind", items: [])
        let writer = RecordingSpotlightWriter()
        let sut = AppSpotlightIndexer(storage: storage, writer: writer, notificationCenter: center, featureFlags: projectsOn)
        sut.start(syncState: Empty().eraseToAnyPublisher())
        await sut.pendingRebuild?.value

        try await storage.delete(ProjectModel.self, id: project.storageId)
        center.post(name: .projectsDidChange, object: nil)
        try await waitFor { await writer.writes.count >= 2 }

        let writes = await writer.writes
        XCTAssertEqual(writes.map { $0.filter { $0.accountId == AppSpotlightEntry.projectsDomain }.count }, [1, 0])
    }

    // MARK: - Widget snapshot

    func testSnapshotSummarizesEachProjectsStoresAndCI() async throws {
        try await storage.save(AppModel(id: "1", name: "Trailhead", bundleId: "com.trail", platform: "IOS", accountId: asc.id,
                                        appStoreState: .waitingForReview, versionString: "4.2.0"), id: "asc.1")
        try await storage.save(AppModel(id: "2", name: "Other", bundleId: "com.other", platform: "IOS", accountId: asc.id,
                                        appStoreState: .waitingForReview, versionString: "1.0"), id: "asc.2")
        let repository = CodeHostFixtures.repository(.github, path: "northwind/trailhead-ios", id: "7")
        try await storage.save(github, id: github.id)
        try await storage.save(
            CodeRepositoryListCache(accountId: github.id, repositories: [repository],
                                    summaries: [repository.id: CodeRepositorySummary(latestRun: CodeHostFixtures.run(.failed), openPullRequestCount: 1, loadedAt: Date())],
                                    fetchedAt: Date()),
            id: CodeRepositoryListCache.storageId(accountId: github.id)
        )
        let trailhead = try await saveProject("Trailhead", items: [
            .appStoreApp(accountId: asc.id, appId: "1"),
            .repository(accountId: github.id, host: .github, path: "northwind/trailhead-ios")
        ])
        let empty = try await saveProject("Empty", items: [], sortIndex: 1)

        await ProjectWidgetSnapshotWriter.write(storage: storage, featureFlags: projectsOn, to: fileURL, reloadsTimelines: false)

        let snapshot = try XCTUnwrap(ProjectWidgetSnapshotStore.load(from: fileURL))
        XCTAssertEqual(snapshot.projects.map(\.name), ["Trailhead", "Empty"])
        let project = try XCTUnwrap(snapshot.project(id: trailhead.id.uuidString))
        XCTAssertEqual(project.initials, "TR")
        XCTAssertEqual(project.colorKey, "green")
        XCTAssertEqual(project.deepLink, DeepLink.project(id: trailhead.id).url.absoluteString)
        XCTAssertEqual(project.inReviewCount, 1, "Only the project's app, not every app in review")
        XCTAssertEqual(project.awaitingReleaseCount, 0)
        XCTAssertEqual(project.apps.map(\.name), ["Trailhead"])
        XCTAssertEqual(project.apps.first?.versionText, "4.2.0")
        XCTAssertEqual(project.ci?.statusText, CodePipelineStatus.failed.title)
        XCTAssertEqual(project.ci?.statusColor, .red)
        XCTAssertEqual(project.ci?.repositoryCount, 1)

        let other = try XCTUnwrap(snapshot.project(id: empty.id.uuidString))
        XCTAssertEqual(other.inReviewCount, 0)
        XCTAssertEqual(other.apps, [])
        XCTAssertNil(other.ci, "No repository: no CI line")
    }

    func testFlagOffWritesNoSnapshotAndDeletesAnEarlierOne() async throws {
        _ = try await saveProject("Trailhead", items: [])
        try ProjectWidgetSnapshotStore.save(ProjectWidgetSnapshot(generatedAt: Date(), projects: []), to: fileURL)

        await ProjectWidgetSnapshotWriter.write(storage: storage, featureFlags: projectsOff, to: fileURL, reloadsTimelines: false)

        XCTAssertNil(ProjectWidgetSnapshotStore.load(from: fileURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testCIPicksTheMostUrgentRun() {
        func entry(_ status: CodePipelineConclusion?, id: String) -> ProjectRepositoryEntry {
            let repository = CodeHostFixtures.repository(.github, path: "o/\(id)", id: id)
            return ProjectRepositoryEntry(
                accountId: "gh", host: .github, path: repository.fullPath, account: github, repository: repository,
                summary: status.map { CodeRepositorySummary(latestRun: CodeHostFixtures.run($0), openPullRequestCount: nil, loadedAt: Date()) }
            )
        }

        XCTAssertEqual(ProjectWidgetSnapshotWriter.ci(of: [entry(.succeeded, id: "a"), entry(.failed, id: "b")])?.statusColor, .red)
        XCTAssertEqual(ProjectWidgetSnapshotWriter.ci(of: [entry(.succeeded, id: "a")])?.statusColor, .green)
        let unknown = ProjectWidgetSnapshotWriter.ci(of: [entry(nil, id: "a")])
        XCTAssertNil(unknown?.statusText, "No run known yet")
        XCTAssertEqual(unknown?.repositoryCount, 1)
        XCTAssertNil(ProjectWidgetSnapshotWriter.ci(of: []))
    }

    func testSnapshotRoundTripsAndAForeignFileReadsAsNone() throws {
        let original = ProjectWidgetSnapshot(generatedAt: Date(timeIntervalSince1970: 1_800_000_000), projects: [
            ProjectWidgetProject(id: "p", name: "Trailhead", initials: "TR", colorKey: "teal", deepLink: "stackconnect://project/p",
                                 inReviewCount: 2, awaitingReleaseCount: 1,
                                 apps: [ProjectWidgetApp(id: "a", name: "Trailhead", iconUrl: nil, platform: .android, versionText: "4.2.0",
                                                         statusText: "Production · Completed", statusColor: .green)],
                                 appCount: 3,
                                 ci: ProjectWidgetCI(statusText: "Passed", statusColor: .green, systemImage: "checkmark.circle.fill", repositoryCount: 2))
        ])

        try ProjectWidgetSnapshotStore.save(original, to: fileURL)
        XCTAssertEqual(ProjectWidgetSnapshotStore.load(from: fileURL), original)

        try Data("{\"version\": 99}".utf8).write(to: fileURL)
        XCTAssertNil(ProjectWidgetSnapshotStore.load(from: fileURL))
    }

    func testRefresherRewritesOnProjectAndAccountChanges() async throws {
        let center = NotificationCenter()
        let counter = WriteCounter()
        let sut = ProjectWidgetSnapshotRefresher(storage: storage, notificationCenter: center) { _ in counter.count += 1 }

        sut.start()
        await sut.pendingWrite?.value
        XCTAssertEqual(counter.count, 1, "Written at launch")

        center.post(name: .projectsDidChange, object: nil)
        center.post(name: .accountsDidChange, object: nil)
        // Both notifications schedule a write, well within the debounce.
        try await Task.sleep(nanoseconds: 100_000_000)
        await sut.pendingWrite?.value
        XCTAssertEqual(counter.count, 2, "A burst coalesces into one write")
    }

    // MARK: - Widget configuration

    func testTheConfigurationListsTheSnapshotsProjects() {
        let snapshot = ProjectWidgetSnapshot(generatedAt: Date(), projects: [
            ProjectWidgetProject(id: "a", name: "Alpha", initials: "AL", colorKey: "blue", deepLink: nil,
                                 inReviewCount: 0, awaitingReleaseCount: 0, apps: [], ci: nil),
            ProjectWidgetProject(id: "b", name: "Beta", initials: "BE", colorKey: "red", deepLink: nil,
                                 inReviewCount: 0, awaitingReleaseCount: 0, apps: [], ci: nil)
        ])

        XCTAssertEqual(ProjectHomeScreenEntityQuery.entities(in: snapshot).map(\.name), ["Alpha", "Beta"])
        XCTAssertEqual(ProjectHomeScreenEntityQuery.entities(in: snapshot, matching: ["b", "gone"]).map(\.id), ["b"])
        XCTAssertEqual(ProjectHomeScreenEntityQuery.entities(in: nil), [], "No snapshot (flag OFF): nothing to pick")
    }

    func testWidgetStateAndTapTarget() throws {
        let project = ProjectWidgetProject(id: "a", name: "Alpha", initials: "AL", colorKey: "blue",
                                           deepLink: "stackconnect://project/5C0FFEE0-0000-4000-8000-00000000C0DE",
                                           inReviewCount: 0, awaitingReleaseCount: 0, apps: [], ci: nil)
        let snapshot = ProjectWidgetSnapshot(generatedAt: Date(), projects: [project])

        let ready = ProjectHomeScreenWidgetState.resolve(snapshot: snapshot, entity: ProjectHomeScreenEntity(project))
        XCTAssertEqual(ready, .ready(project))
        let url = try XCTUnwrap(ready.url)
        XCTAssertEqual(DeepLink(url: url), .project(id: try XCTUnwrap(UUID(uuidString: "5C0FFEE0-0000-4000-8000-00000000C0DE"))))
        XCTAssertEqual(DeepLinkSource(openedURL: url), .widget)

        XCTAssertEqual(ProjectHomeScreenWidgetState.resolve(snapshot: nil, entity: ProjectHomeScreenEntity(project)), .noSnapshot)
        XCTAssertEqual(ProjectHomeScreenWidgetState.resolve(snapshot: snapshot, entity: nil), .notChosen)
        let gone = ProjectHomeScreenWidgetState.resolve(snapshot: snapshot, entity: ProjectHomeScreenEntity(id: "gone", name: "Old"))
        XCTAssertEqual(gone, .unavailable(name: "Old"))
        XCTAssertEqual(gone.url.flatMap(DeepLink.init(url:)), .home)
    }

    func testWidgetViewsRenderEveryState() {
        let states: [ProjectHomeScreenWidgetState] = [.noSnapshot, .notChosen, .unavailable(name: "Old"), .sample]
        for state in states {
            for family in [WidgetFamily.systemSmall, .systemMedium] {
                let renderer = ImageRenderer(content: ProjectHomeScreenWidgetView(family: family, state: state).frame(width: 330, height: 155))
                XCTAssertNotNil(renderer.uiImage, "\(state) in \(family)")
            }
        }
    }

    // MARK: - Helpers

    private func waitFor(_ condition: @escaping () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out")
    }
}
