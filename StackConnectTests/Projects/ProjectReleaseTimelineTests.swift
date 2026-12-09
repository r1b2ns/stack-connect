import XCTest
import StackCore
@testable import StackConnect

/// The release timeline (plan `projects.md` §7, §10): version matching,
/// merge order, events without a version attached by time, the sources and
/// the Releases view model.
@MainActor
final class ProjectReleaseTimelineTests: XCTestCase {

    private let day: TimeInterval = 86_400
    private lazy var now = Date(timeIntervalSince1970: 1_800_000_000)

    private func date(_ daysAgo: Double) -> Date {
        now.addingTimeInterval(-daysAgo * day)
    }

    private func event(
        _ id: String,
        version: String?,
        daysAgo: Double?,
        badge: ProjectReleaseEventBadge = .appStore
    ) -> ProjectReleaseEvent {
        ProjectReleaseEvent(id: id, badge: badge, version: version, title: id, date: daysAgo.map(date), dateKind: .created)
    }

    // MARK: - Version strings

    func testVersionStringsNormalize() {
        XCTAssertEqual(ProjectVersionString.normalized("2.6.0"), "2.6")
        XCTAssertEqual(ProjectVersionString.normalized("2.6"), "2.6")
        XCTAssertEqual(ProjectVersionString.normalized(" v2.6.0 "), "2.6")
        XCTAssertEqual(ProjectVersionString.normalized("4.2.0 (4210)"), "4.2")
        XCTAssertEqual(ProjectVersionString.normalized("3.0.0"), "3")
        XCTAssertEqual(ProjectVersionString.normalized("2.10.1"), "2.10.1")
        XCTAssertNil(ProjectVersionString.normalized(""))
        XCTAssertNil(ProjectVersionString.normalized(nil))
    }

    func testVersionStringsCompareNumerically() {
        XCTAssertTrue(ProjectVersionString.isNewer("2.10", than: "2.9"))
        XCTAssertTrue(ProjectVersionString.isNewer("2.6.1", than: "2.6"))
        XCTAssertFalse(ProjectVersionString.isNewer("2.6", than: "2.6.0"))
        XCTAssertEqual(ProjectVersionString.newest(["1.9", "2.0.0", "1.10"]), "2.0.0")
        XCTAssertNil(ProjectVersionString.newest([]))
    }

    // MARK: - Builder

    func testVersionsMatchAcrossSpellingsNewestFirst() {
        let events = [
            event("ios-2.6", version: "2.6", daysAgo: 10),
            event("play-2.6.0", version: "2.6.0", daysAgo: 9, badge: .googlePlay),
            event("ios-2.7", version: "2.7", daysAgo: 2),
            event("ios-2.10", version: "2.10", daysAgo: 1)
        ]

        let versions = ProjectReleaseTimelineBuilder.versions(in: events)

        XCTAssertEqual(versions.map(\.key), ["2.10", "2.7", "2.6"])
        XCTAssertEqual(versions.last?.display, "2.6.0", "The longest spelling is shown")
        XCTAssertEqual(ProjectReleaseTimelineBuilder.timeline(for: "2.6", in: events).map(\.id), ["play-2.6.0", "ios-2.6"],
                       "\"2.6\" and \"2.6.0\" are one version, newest event first")
    }

    func testEventsWithoutAVersionAttachByTime() {
        let events = [
            event("v1", version: "1.0", daysAgo: 30),
            event("v2", version: "2.0", daysAgo: 10),
            event("build-a", version: nil, daysAgo: 20, badge: .testFlight),
            event("rc-b", version: nil, daysAgo: 5, badge: .firebase),
            event("too-old", version: nil, daysAgo: 40, badge: .firebase),
            event("undated", version: nil, daysAgo: nil, badge: .firebase)
        ]

        XCTAssertEqual(ProjectReleaseTimelineBuilder.timeline(for: "1", in: events).map(\.id), ["build-a", "v1"],
                       "A build between 1.0 and 2.0 belongs to 1.0")
        XCTAssertEqual(ProjectReleaseTimelineBuilder.timeline(for: "2", in: events).map(\.id), ["rc-b", "v2"])
        let all = ["1", "2"].flatMap { ProjectReleaseTimelineBuilder.timeline(for: $0, in: events) }.map(\.id)
        XCTAssertFalse(all.contains("too-old"), "Before every version: left out")
        XCTAssertFalse(all.contains("undated"), "No date, no version: left out")
    }

    func testMergeOrderIsNewestFirstWithUndatedLast() {
        let events = [
            event("created", version: "3.0", daysAgo: 6),
            event("state-now", version: "3.0.0", daysAgo: nil),
            event("uploaded", version: "3.0", daysAgo: 4, badge: .testFlight),
            event("play", version: "3.0", daysAgo: 1, badge: .googlePlay)
        ]

        XCTAssertEqual(ProjectReleaseTimelineBuilder.timeline(for: "3", in: events).map(\.id),
                       ["play", "uploaded", "created", "state-now"])
    }

    func testTwoAppsOfTheSameStoreShareTheVersion() {
        let events = [
            event("clinic-a", version: "5.1.0", daysAgo: 3),
            event("clinic-b", version: "5.1", daysAgo: 2),
            event("clinic-c-old", version: "5.0", daysAgo: 20)
        ]

        XCTAssertEqual(ProjectReleaseTimelineBuilder.versions(in: events).map(\.display), ["5.1.0", "5.0"])
        XCTAssertEqual(ProjectReleaseTimelineBuilder.timeline(for: "5.1", in: events).map(\.id), ["clinic-b", "clinic-a"])
    }

    func testNoEventsNoVersions() {
        XCTAssertTrue(ProjectReleaseTimelineBuilder.versions(in: []).isEmpty)
        XCTAssertTrue(ProjectReleaseTimelineBuilder.timeline(for: "1", in: []).isEmpty)
        XCTAssertTrue(ProjectReleaseTimelineBuilder.versions(in: [event("rc", version: nil, daysAgo: 1)]).isEmpty,
                      "Events without a version create no version")
    }

    // MARK: - Sources

    private let asc = AccountModel(id: "asc", name: "ASC", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Play", providerType: .googlePlay)
    private let firebase = AccountModel(id: "fb", name: "Firebase", providerType: .firebase)

    private func seededStorage() async throws -> MockPersistentStorable {
        let storage = MockPersistentStorable()
        for account in [asc, play, firebase] {
            try await ProjectTestFixtures.seed(account, in: storage)
        }
        var app = AppModel(id: "1", name: "Stack", bundleId: "com.stack", platform: "IOS", accountId: asc.id,
                           appStoreState: .readyForSale, versionString: "2.6.0")
        app.platformVersions = [AppPlatformVersion(platform: "IOS", appStoreState: .readyForSale, versionString: "2.6.0", id: "v26")]
        try await storage.save(app, id: "asc.1")
        let other = AppModel(id: "2", name: "Not linked", bundleId: "com.other", platform: "IOS", accountId: asc.id,
                             appStoreState: .inReview, versionString: "9.0")
        try await storage.save(other, id: "asc.2")
        try await ProjectTestFixtures.seedPlayApps([ProjectTestFixtures.playApp("com.stack", title: "Stack Android")], account: play, in: storage)
        let summaries = GooglePlayReleaseSummariesCache(accountId: play.id, packageName: "com.stack", summaries: [
            GooglePlayReleaseSummaryModel(track: "production", name: "2.6 (260)", lifecycleState: .published, versionCodes: ["260"]),
            GooglePlayReleaseSummaryModel(track: "internal", name: nil, lifecycleState: .draft, versionCodes: ["270"])
        ], fetchedAt: date(1))
        try await storage.save(summaries, id: summaries.cacheKey)
        return storage
    }

    private lazy var scope: ProjectScope = {
        ProjectScope(projectId: UUID(), items: [
            .appStoreApp(accountId: "asc", appId: "1"),
            .googlePlayApp(accountId: "play", packageName: "com.stack"),
            .firebaseProject(accountId: "fb", projectId: "stack-prod")
        ])
    }()

    func testAppStoreStoredEventsUseCachedVersionsAndTheLatestState() async throws {
        let storage = try await seededStorage()
        try await storage.save(AppStoreVersionModel(id: "v25", platform: .ios, appStoreState: .replacedWithNewVersion, versionString: "2.5",
                                                    createdDate: date(40), appId: "1"), id: "version.v25")
        try await storage.save(AppStoreVersionModel(id: "v-other", platform: .ios, appStoreState: .inReview, versionString: "9.0",
                                                    createdDate: date(2), appId: "2"), id: "version.v-other")
        let source = AppStoreReleaseEventSource(storage: storage, fetcher: MockAppStoreReleaseFetcher())

        let events = await source.storedEvents(in: scope)

        XCTAssertEqual(Set(events.map(\.id)), ["asc.version.v25", "asc.latest.asc.1.IOS.2.6.0"], "Only the project's app")
        let latest = events.first { $0.id.hasPrefix("asc.latest") }
        XCTAssertNil(latest?.date, "The synced state has no date")
        XCTAssertEqual(latest?.title, AppStoreState.readyForSale.displayName)
    }

    func testAppStoreFetchedEventsAddBuildsAndSaveTheVersions() async throws {
        let storage = try await seededStorage()
        let fetcher = MockAppStoreReleaseFetcher()
        fetcher.versionsByApp["1"] = [AppStoreVersionModel(id: "v26", platform: .ios, appStoreState: .readyForSale, versionString: "2.6.0",
                                                           createdDate: date(10), appId: "1")]
        fetcher.buildsByApp["1"] = [
            BuildModel(id: "b1", version: "261", marketingVersion: "2.6.0", processingState: "VALID", uploadedDate: date(9), platform: "IOS"),
            BuildModel(id: "b2", version: "270", marketingVersion: nil, processingState: "PROCESSING", uploadedDate: date(1), platform: "IOS")
        ]
        try await storage.save(PhasedReleaseModel(id: "p", state: .active, startDate: date(5), currentDayNumber: 5), id: "phased.v26")
        let source = AppStoreReleaseEventSource(storage: storage, fetcher: fetcher)

        let fetched = await source.fetchedEvents(in: scope)
        let events = try XCTUnwrap(fetched)

        XCTAssertEqual(Set(events.map(\.id)), ["asc.version.v26", "asc.phased.v26", "asc.build.b1", "asc.build.b2"])
        XCTAssertEqual(events.first { $0.id == "asc.build.b2" }?.version, nil, "A build without a version attaches by time")
        XCTAssertEqual(events.first { $0.id == "asc.build.b1" }?.badge, .testFlight)
        let saved = try await storage.fetch(AppStoreVersionModel.self, id: "version.v26")
        XCTAssertNotNil(saved, "Fetched versions are cached")
        guard case .build(let build, let appId, let accountId)? = events.first(where: { $0.id == "asc.build.b1" })?.target else {
            return XCTFail("A build opens its detail")
        }
        XCTAssertEqual([build.id, appId, accountId], ["b1", "1", "asc"])
    }

    func testAppStoreFetchFailureKeepsTheStoredEvents() async throws {
        let storage = try await seededStorage()
        let fetcher = MockAppStoreReleaseFetcher()
        fetcher.failsVersions = true
        let source = AppStoreReleaseEventSource(storage: storage, fetcher: fetcher)

        let fetched = await source.fetchedEvents(in: scope)
        let events = try XCTUnwrap(fetched, "Builds still answered")

        XCTAssertTrue(events.contains { $0.id == "asc.latest.asc.1.IOS.2.6.0" })
    }

    func testGooglePlayEventsComeFromTheReleaseCaches() async throws {
        let storage = try await seededStorage()
        let tracks = GooglePlayTracksCache(accountId: play.id, packageName: "com.stack", tracks: [
            GooglePlayTrackModel(track: "production", releases: [
                GooglePlayReleaseModel(name: "2.6 (260)", status: .inProgress, versionCodes: ["260"], userFraction: 0.2, releaseNotes: [])
            ])
        ], fetchedAt: date(2))
        try await storage.save(tracks, id: tracks.cacheKey)
        let source = GooglePlayReleaseEventSource(storage: storage)

        let events = await source.storedEvents(in: scope)

        XCTAssertEqual(events.count, 2)
        let production = try XCTUnwrap(events.first { $0.version == "2.6" })
        XCTAssertTrue(production.title.contains("20%"), production.title)
        XCTAssertEqual(production.dateKind, .asOf)
        guard case .googlePlayRelease(_, _, let track, let release)? = production.target else { return XCTFail("Opens the release") }
        XCTAssertEqual(track, "production")
        XCTAssertNotNil(release, "The tracks cache holds the release: its detail opens")
        XCTAssertNil(events.first { $0.id.hasSuffix(".internal.270") }?.version, "A release without a name attaches by time")
    }

    func testRemoteConfigPublishesHaveNoVersion() async throws {
        let storage = try await seededStorage()
        let fetcher = MockRemoteConfigVersionsFetcher()
        fetcher.publishes["stack-prod"] = [RemoteConfigPublish(versionNumber: "12", updateTime: date(3), updatedBy: "dev@stack.app", description: nil)]
        let source = RemoteConfigReleaseEventSource(storage: storage, fetcher: fetcher, projectNames: { [:] })

        let fetched = await source.fetchedEvents(in: scope)
        let events = try XCTUnwrap(fetched)

        XCTAssertEqual(events.map(\.id), ["rc.fb.stack-prod.12"])
        XCTAssertNil(events.first?.version)
        XCTAssertEqual(events.first?.badge, .firebase)
        let stored = await source.storedEvents(in: scope)
        XCTAssertTrue(stored.isEmpty, "Nothing stored")
    }

    // MARK: - View model

    func testTheViewModelShowsStoredEventsThenFreshOnesAndPicksTheNewestVersion() async {
        let appStore = MockReleaseEventSource(
            name: "a",
            stored: [event("old", version: "1.0", daysAgo: 10)],
            fetched: [event("old", version: "1.0", daysAgo: 10), event("new", version: "1.1", daysAgo: 1)]
        )
        let remoteConfig = MockReleaseEventSource(name: "rc", fetched: [event("rc", version: nil, daysAgo: 0.5, badge: .firebase)])
        let analytics = MockAnalyticsTracker()
        let sut = ProjectReleasesViewModel(sources: [appStore, remoteConfig], analytics: analytics)

        await sut.load(scope: scope)

        XCTAssertEqual(sut.uiState.phase, .loaded)
        XCTAssertFalse(sut.uiState.isFetching)
        XCTAssertEqual(sut.uiState.versions.map(\.display), ["1.1", "1.0"])
        XCTAssertEqual(sut.uiState.selectedVersion, "1.1", "The newest version is picked")
        XCTAssertEqual(sut.uiState.timeline.map(\.id), ["rc", "new"], "Remote Config attached to 1.1 by time")

        sut.selectVersion("1")
        XCTAssertEqual(sut.uiState.timeline.map(\.id), ["old"])
        XCTAssertEqual(analytics.trackedEvents.count, 1, "The chip tap is tracked")

        await sut.load(scope: scope)
        XCTAssertEqual(appStore.storedCalls, 1, "The same scope isn't loaded twice")
        XCTAssertEqual(sut.uiState.selectedVersion, "1", "The pick survives")

        await sut.refresh()
        XCTAssertEqual(appStore.fetchCalls, 2, "Pull to refresh fetches again")
    }

    func testTheViewModelIsEmptyWithoutVersions() async {
        let sut = ProjectReleasesViewModel(sources: [MockReleaseEventSource(name: "a")], analytics: MockAnalyticsTracker())

        await sut.load(scope: scope)

        XCTAssertTrue(sut.uiState.showsEmpty)
        XCTAssertFalse(sut.uiState.showsLoading)
        XCTAssertNil(sut.uiState.selectedVersion)
        XCTAssertTrue(sut.uiState.timeline.isEmpty)
    }

    func testAFailedFetchKeepsTheStoredEvents() async {
        let source = MockReleaseEventSource(name: "a", stored: [event("stored", version: "2.0", daysAgo: 1)], fetched: nil)
        let sut = ProjectReleasesViewModel(sources: [source], analytics: MockAnalyticsTracker())

        await sut.load(scope: scope)

        XCTAssertEqual(sut.uiState.timeline.map(\.id), ["stored"])
    }

    // MARK: - Google Play copy (App Review guideline 2.3.10)

    private func makeReleasesSUT(featureFlags: FeatureFlags, storage: MockPersistentStorable) -> ProjectReleasesViewModel {
        ProjectReleasesViewModel(
            sources: [MockReleaseEventSource(name: "a")],
            analytics: MockAnalyticsTracker(),
            storage: storage,
            featureFlags: featureFlags
        )
    }

    func testWithGooglePlayHiddenTheReleasesCopyNeverNamesGooglePlay() async throws {
        // Regression: the "no store app" and "no release" texts named Google
        // Play while `googlePlayAccounts` was OFF and no Google Play account
        // was stored.
        let storage = MockPersistentStorable()
        try await ProjectTestFixtures.seed(AccountModel(id: "asc", name: "Acme", providerType: .apple), in: storage)
        let sut = makeReleasesSUT(featureFlags: .googlePlayOff, storage: storage)
        XCTAssertFalse(sut.uiState.showsGooglePlay, "Before loading, the flag alone decides")

        await sut.loadGooglePlayVisibility()

        XCTAssertFalse(sut.uiState.showsGooglePlay)
        XCTAssertEqual(sut.uiState.noSourcesMessage, "Link App Store apps to follow their versions here.")
        XCTAssertEqual(sut.uiState.emptyMessage, "Versions show up here once the project's apps have an App Store version or a build.")
        XCTAssertFalse(sut.uiState.noSourcesMessage.contains("Google Play"))
        XCTAssertFalse(sut.uiState.emptyMessage.contains("Google Play"))
    }

    func testWithTheGooglePlayFlagOnTheReleasesCopyNamesGooglePlay() async {
        let sut = makeReleasesSUT(featureFlags: .googlePlayOn, storage: MockPersistentStorable())
        XCTAssertTrue(sut.uiState.showsGooglePlay)

        await sut.loadGooglePlayVisibility()

        XCTAssertEqual(sut.uiState.noSourcesMessage, "Link App Store or Google Play apps to follow their versions here.")
        XCTAssertEqual(sut.uiState.emptyMessage,
                       "Versions show up here once the project's apps have an App Store version, a build or a Google Play release.")
    }

    func testAStoredGooglePlayAccountShowsGooglePlayInTheReleasesCopyWithTheFlagOff() async throws {
        let storage = MockPersistentStorable()
        try await ProjectTestFixtures.seed(AccountModel(id: "play", name: "Acme Play", providerType: .googlePlay), in: storage)
        let sut = makeReleasesSUT(featureFlags: .googlePlayOff, storage: storage)

        await sut.loadGooglePlayVisibility()

        XCTAssertTrue(sut.uiState.showsGooglePlay)
        XCTAssertTrue(sut.uiState.noSourcesMessage.contains("Google Play"))
        XCTAssertTrue(sut.uiState.emptyMessage.contains("Google Play"))
    }
}
