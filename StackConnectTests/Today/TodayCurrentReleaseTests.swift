import XCTest
import StackCore
@testable import StackConnect

/// The current release across stores (plan `today.md` phase 5): a
/// project's release in motion is one Live card that stands in for the
/// version-in-review and rollout cards of its apps (`supersedes`), with the
/// latest repository tag; nothing while every version is live already.
@MainActor
final class TodayCurrentReleaseTests: XCTestCase {

    private typealias F = TodayFixtures
    private let apple = AccountModel(id: "asc", name: "Northwind", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Northwind Play", providerType: .googlePlay)
    private let packageName = "com.northwind.trailhead"

    // MARK: Fixtures

    private func app(_ id: String = "1", state: AppStoreState?, version: String = "2.6.0", platform: String = "IOS") -> AppModel {
        AppModel(id: id, name: "Trailhead", bundleId: "com.northwind.trailhead.\(id)", platform: platform, accountId: apple.id,
                 appStoreState: state, versionString: version, lastModifiedDate: F.now.addingTimeInterval(-3600))
    }

    private func playSource(lifecycle: GooglePlayReleaseLifecycleState, status: GooglePlayReleaseStatus, fraction: Double?) -> GooglePlayDashboardSource {
        let summary = GooglePlayReleaseSummaryModel(track: "production", name: "2.6.0 (260)", lifecycleState: lifecycle, versionCodes: ["260"])
        let release = GooglePlayReleaseModel(name: "2.6.0 (260)", status: status, versionCodes: ["260"], userFraction: fraction,
                                             releaseNotes: [], inAppUpdatePriority: nil)
        return GooglePlayDashboardSource(
            account: play,
            app: GooglePlayAppItem(id: packageName, packageName: packageName, title: "Trailhead", isManuallyAdded: false),
            summaries: GooglePlayReleaseSummariesCache(accountId: play.id, packageName: packageName, summaries: [summary], fetchedAt: F.now),
            tracks: GooglePlayTracksCache(accountId: play.id, packageName: packageName,
                                          tracks: [GooglePlayTrackModel(track: "production", releases: [release])], fetchedAt: F.now)
        )
    }

    private func data(apps: [AppModel], play sources: [GooglePlayDashboardSource] = []) -> ProjectStoreData {
        ProjectStoreData(accounts: [apple.id: apple, play.id: play], appStoreApps: apps, googlePlay: sources)
    }

    private let project = ProjectModel(name: "Trailhead", links: [
        ProjectLink(item: .appStoreApp(accountId: "asc", appId: "1")),
        ProjectLink(item: .googlePlayApp(accountId: "play", packageName: "com.northwind.trailhead")),
        ProjectLink(item: .repository(accountId: "gh", host: .github, path: "northwind/trailhead"))
    ])

    private var rollingOut: GooglePlayDashboardSource {
        playSource(lifecycle: .published, status: .inProgress, fraction: 0.2)
    }

    // MARK: Rules

    func testAReleaseInMotionAcrossStoresIsOneLiveCardStandingInForTheVersionCards() throws {
        let data = data(apps: [app(state: .inReview)], play: [rollingOut])
        let storeCards = TodayReleaseCards.inReviewCards(DashboardEntryBuilder.appStoreInReview(data.appStoreApps, accounts: data.accounts))
            + TodayReleaseCards.awaitingReleaseCards(DashboardEntryBuilder.googlePlayAwaitingRelease(data.googlePlay))
        XCTAssertEqual(storeCards.map(\.content.analyticsKind).sorted(), ["rollout", "version_in_review"])

        let card = try XCTUnwrap(CurrentReleaseTodayProvider.card(project: project, data: data, phasedByVersionId: [:], latestTag: "v2.6.0"))

        XCTAssertEqual(card.section, .live)
        XCTAssertEqual(card.priority, CurrentReleaseTodayProvider.Priority.currentRelease)
        XCTAssertEqual(card.content.analyticsKind, "current_release")
        XCTAssertEqual(card.destination, .project(project.id))
        XCTAssertEqual(card.supersedes, Set(storeCards.compactMap(\.dedupeKey)))
        guard case .currentRelease(let item) = card.content else { return XCTFail("A current release") }
        XCTAssertEqual(item.latestVersion, "2.6.0")
        XCTAssertEqual(item.rows.count, 2)
        XCTAssertEqual(item.tag, "v2.6.0")
        XCTAssertEqual(item.progress, .rollout(fraction: 0.2, halted: false, asOf: F.now))

        let feed = TodayFeedBuilder.build(F.input(storeCards + [card]))
        XCTAssertEqual(feed.section(.live)?.ids, [card.id], "The same release isn't shown twice")
    }

    func testNothingWhenEveryVersionIsLiveAlready() {
        let data = data(apps: [app(state: .readyForSale)], play: [playSource(lifecycle: .published, status: .completed, fraction: nil)])
        XCTAssertNil(CurrentReleaseTodayProvider.card(project: project, data: data, phasedByVersionId: [:], latestTag: "v2.6.0"))
    }

    func testARejectionIsNoMotionAndStaysInNeedsAttention() {
        let data = data(apps: [app(state: .rejected)], play: [playSource(lifecycle: .published, status: .completed, fraction: nil)])
        XCTAssertNil(CurrentReleaseTodayProvider.card(project: project, data: data, phasedByVersionId: [:], latestTag: nil))
    }

    func testASinglePlatformIsLeftToItsVersionCard() {
        XCTAssertNil(CurrentReleaseTodayProvider.card(project: project, data: data(apps: [app(state: .inReview)]), phasedByVersionId: [:], latestTag: nil))
    }

    func testTwoAppStorePlatformsAreAcrossStoresToo() throws {
        let data = data(apps: [app("1", state: .waitingForReview), app("2", state: .readyForSale, version: "2.5.0", platform: "MAC_OS")])
        let card = try XCTUnwrap(CurrentReleaseTodayProvider.card(project: project, data: data, phasedByVersionId: [:], latestTag: nil))
        let presentation = TodayCardPresentation(card: card)
        XCTAssertEqual(presentation.subtitle, "Releasing 2.6.0 · iOS: Waiting for Review · macOS: Ready for Sale")
        XCTAssertNil(presentation.detail)
    }

    func testTheLatestTagIsTheNewestOfTheProjectsRepositories() {
        let linked = CodeHostRepositorySnapshot(
            accountId: "gh", repository: CodeHostFixtures.repository(.github, path: "Northwind/Trailhead", id: "r1"), runs: [], pullRequests: [],
            tags: [CodeTag(name: "v2.5.9"), CodeTag(name: "v2.6.0"), CodeTag(name: "v2.10.0-beta")], tagsFirstSeenAt: [:], fetchedAt: F.now
        )
        let other = CodeHostRepositorySnapshot(
            accountId: "gh", repository: CodeHostFixtures.repository(.github, path: "northwind/ledger", id: "r2"), runs: [], pullRequests: [],
            tags: [CodeTag(name: "v9.0.0")], tagsFirstSeenAt: [:], fetchedAt: F.now
        )

        XCTAssertEqual(CurrentReleaseTodayProvider.latestTag(of: project, in: [linked, other]), "v2.10.0-beta")
        XCTAssertNil(CurrentReleaseTodayProvider.latestTag(of: ProjectModel(name: "No repo"), in: [linked]))
    }

    // MARK: Provider

    private func savedStorage(projects store: inout ProjectStore?) async throws -> MockPersistentStorable {
        let storage = MockPersistentStorable()
        try await storage.save(apple, id: apple.id)
        for app in [app("1", state: .inReview), app("2", state: .readyForSale, version: "2.5.0", platform: "MAC_OS")] {
            try await storage.save(app, id: "\(app.accountId).\(app.id)")
        }
        let projects = ProjectStore(storage: storage, notificationCenter: NotificationCenter())
        try await projects.create(name: "Trailhead", color: .green, items: [
            .appStoreApp(accountId: apple.id, appId: "1"), .appStoreApp(accountId: apple.id, appId: "2")
        ], dashboard: [])
        store = projects
        return storage
    }

    func testTheProviderReadsTheProjectsWhileProjectsIsOn() async throws {
        var store: ProjectStore?
        let storage = try await savedStorage(projects: &store)
        let context = TodayContext(now: F.now, accounts: [apple.id: apple])

        let on = await CurrentReleaseTodayProvider(storage: storage, projects: store, featureFlags: .testing([.projects: true])).cards(context: context)
        let off = await CurrentReleaseTodayProvider(storage: storage, projects: store, featureFlags: .testing([.projects: false])).cards(context: context)

        XCTAssertEqual(on.map(\.content.analyticsKind), ["current_release"])
        XCTAssertTrue(off.isEmpty, "Projects are hidden: no project card")
    }
}
