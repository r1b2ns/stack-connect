import XCTest
import StackProtocols
import SwiftUI
@testable import StackConnect

/// The shared ViewModel of the Stores sections: cache first, one refresh per
/// screen (a Google Play per-app read opens a Play edit), never two at once.
@MainActor
final class StoreSectionViewModelTests: XCTestCase {

    private typealias F = StoresFixtures

    private var storage: MockPersistentStorable!
    private var sync: MockStoresSync!
    private var factory: MockStoresSyncFactory!
    private var analytics: MockAnalyticsTracker!
    private var coalescer: StoresSyncCoalescer!
    private var now: Date!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        sync = MockStoresSync()
        factory = MockStoresSyncFactory(sync: sync)
        analytics = MockAnalyticsTracker()
        now = Date(timeIntervalSince1970: 1_000_000)
        coalescer = StoresSyncCoalescer(freshness: 300, now: { [unowned self] in self.now })
    }

    override func tearDown() async throws {
        storage = nil
        sync = nil
        factory = nil
        analytics = nil
        coalescer = nil
        now = nil
        try await super.tearDown()
    }

    private func releasesViewModel(app: StoreApp = F.app("1"), account: AccountModel = F.account()) -> StoreSectionViewModel<StoreRelease> {
        StoreSectionViewModels.releases(app: app, account: account, storage: storage, syncFactory: factory, coalescer: coalescer, analytics: analytics)
    }

    private func testersViewModel(app: StoreApp = F.app("1"), account: AccountModel = F.account()) -> StoreSectionViewModel<TesterGroup> {
        StoreSectionViewModels.testerGroups(app: app, account: account, storage: storage, syncFactory: factory, coalescer: coalescer, analytics: analytics)
    }

    // MARK: - Cache and refresh

    func testShowsTheCacheThenTheRefreshedRecords() async throws {
        let store = NormalizedStore(storage: storage)
        try await store.replace([F.release("v1", app: "1")], for: F.accountId)
        let storage = self.storage!
        sync.onCall = { _ in
            try? await NormalizedStore(storage: storage).replace([F.release("v1", app: "1"), F.release("v2", app: "1")], for: F.accountId)
        }
        let sut = releasesViewModel()

        await sut.loadIfNeeded()

        XCTAssertEqual(sync.calls, ["releasesAndTesters:1"])
        XCTAssertEqual(sut.uiState.records.count, 2)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertFalse(sut.uiState.showSyncToast)
        XCTAssertNil(sut.uiState.error)
    }

    func testOnlyTheAppsRecordsAreShown() async throws {
        try await NormalizedStore(storage: storage).replace([F.release("v1", app: "1"), F.release("v2", app: "2")], for: F.accountId)
        let sut = releasesViewModel()

        await sut.loadIfNeeded()

        XCTAssertEqual(sut.uiState.records.map(\.appExternalId), ["1"])
    }

    func testRefreshesOncePerScreen() async {
        let sut = releasesViewModel()

        await sut.loadIfNeeded()
        await sut.loadIfNeeded()

        XCTAssertEqual(sync.calls.count, 1, "Coming back to the screen never refreshes again")

        await sut.refresh()

        XCTAssertEqual(sync.calls.count, 2, "Pull to refresh reads again")
    }

    func testNeverRunsTwoRefreshesAtOnce() async {
        let gate = AsyncStreamGate()
        sync.onCall = { _ in await gate.wait() }
        let sut = releasesViewModel()

        let first = Task { await sut.loadIfNeeded() }
        while sync.calls.isEmpty { await Task.yield() }
        let second = Task { await sut.refresh() }
        for _ in 0..<20 { await Task.yield() }
        await gate.open()
        await first.value
        await second.value

        XCTAssertEqual(sync.calls.count, 1)
    }

    func testAFailureKeepsTheCacheAndShowsTheError() async throws {
        try await NormalizedStore(storage: storage).replace([F.release("v1", app: "1")], for: F.accountId)
        sync.error = URLError(.notConnectedToInternet)
        let sut = releasesViewModel()

        await sut.loadIfNeeded()

        XCTAssertEqual(sut.uiState.records.count, 1)
        XCTAssertNotNil(sut.uiState.error)
        let event = try XCTUnwrap(analytics.trackedEvents.last)
        XCTAssertEqual(event, .action(.load, on: .storeReleases, result: .failure, parameters: AnalyticsErrorCategory(connectionError: URLError(.notConnectedToInternet)).parameters))
    }

    func testMissingCredentialsShowAnError() async {
        factory.sync = nil
        let sut = releasesViewModel()

        await sut.loadIfNeeded()

        XCTAssertEqual(sut.uiState.error, String(localized: "No credentials found for this account."))
        XCTAssertFalse(sut.uiState.isLoading)
    }

    func testTracksLoadThenRefresh() async {
        let sut = releasesViewModel()

        await sut.loadIfNeeded()
        await sut.refresh()

        XCTAssertEqual(analytics.trackedEvents, [
            .action(.load, on: .storeReleases, result: .success),
            .action(.refresh, on: .storeReleases, result: .success)
        ])
    }

    // MARK: - Each section's sync

    func testEachSectionRunsItsOwnSync() async {
        let app = F.app("1")
        let account = F.account()
        await StoreSectionViewModels.builds(app: app, account: account, storage: storage, syncFactory: factory, analytics: analytics).loadIfNeeded()
        await StoreSectionViewModels.testerGroups(app: app, account: account, storage: storage, syncFactory: factory, coalescer: coalescer, analytics: analytics).loadIfNeeded()
        await StoreSectionViewModels.listings(app: app, account: account, storage: storage, syncFactory: factory, analytics: analytics).loadIfNeeded()
        await StoreSectionViewModels.team(account: account, app: nil, storage: storage, syncFactory: factory, analytics: analytics).loadIfNeeded()

        XCTAssertEqual(sync.calls, ["builds:1", "releasesAndTesters:1", "listings:1", "team:nil"])
    }

    // MARK: - Releases + Testers: one combined sync (one Play edit)

    private func playApp() -> StoreApp { F.app("com.acme.app", provider: .googlePlay) }
    private func playAccount() -> AccountModel { F.account(provider: .googlePlay) }

    private static func group(_ externalId: String, app: String) -> TesterGroup {
        TesterGroup(id: "\(F.accountId).\(externalId)", origin: RecordOrigin(accountId: F.accountId, provider: .googlePlay, externalId: externalId),
                    appExternalId: app, name: "beta", level: .open, testerCount: nil, publicLink: nil, createdAt: nil, details: nil)
    }

    /// The combined sync writes both record types, like the core.
    private func syncWritesReleasesAndGroups() {
        let storage = self.storage!
        sync.onCall = { _ in
            let store = NormalizedStore(storage: storage)
            try? await store.replace([F.release("com.acme.app/production/42", app: "com.acme.app", provider: .googlePlay)], for: F.accountId)
            try? await store.replace([Self.group("com.acme.app/beta", app: "com.acme.app")], for: F.accountId)
        }
    }

    func testReleasesThenTestersOpenOnePlayEdit() async {
        syncWritesReleasesAndGroups()
        let releases = releasesViewModel(app: playApp(), account: playAccount())
        let testers = testersViewModel(app: playApp(), account: playAccount())

        await releases.loadIfNeeded()
        await testers.loadIfNeeded()

        XCTAssertEqual(sync.calls, ["releasesAndTesters:com.acme.app"], "Both screens are served by one combined sync")
        XCTAssertEqual(releases.uiState.records.count, 1)
        XCTAssertEqual(testers.uiState.records.map(\.name), ["beta"], "Testers shows the cache the combined sync wrote")
        XCTAssertFalse(testers.uiState.isLoading)
        XCTAssertNil(testers.uiState.error)
    }

    func testTestersThenReleasesOpenOnePlayEdit() async {
        syncWritesReleasesAndGroups()

        await testersViewModel(app: playApp(), account: playAccount()).loadIfNeeded()
        let releases = releasesViewModel(app: playApp(), account: playAccount())
        await releases.loadIfNeeded()

        XCTAssertEqual(sync.calls, ["releasesAndTesters:com.acme.app"])
        XCTAssertEqual(releases.uiState.records.count, 1)
    }

    func testPullToRefreshForcesTheCombinedSync() async {
        await releasesViewModel(app: playApp(), account: playAccount()).loadIfNeeded()
        let testers = testersViewModel(app: playApp(), account: playAccount())
        await testers.loadIfNeeded()
        XCTAssertEqual(sync.calls.count, 1)

        await testers.refresh()

        XCTAssertEqual(sync.calls, ["releasesAndTesters:com.acme.app", "releasesAndTesters:com.acme.app"], "Pull to refresh reads again although the cache is fresh")
    }

    func testTheSecondScreenSyncsAgainOnceTheCombinedSyncIsStale() async {
        await releasesViewModel(app: playApp(), account: playAccount()).loadIfNeeded()
        now = now.addingTimeInterval(301)

        await testersViewModel(app: playApp(), account: playAccount()).loadIfNeeded()

        XCTAssertEqual(sync.calls.count, 2)
    }

    func testAFailedCombinedSyncIsNotSkipped() async {
        sync.error = URLError(.notConnectedToInternet)
        await releasesViewModel(app: playApp(), account: playAccount()).loadIfNeeded()
        sync.error = nil

        await testersViewModel(app: playApp(), account: playAccount()).loadIfNeeded()

        XCTAssertEqual(sync.calls.count, 2, "Nothing fresh to show after a failure")
    }

    func testTheSecondScreenJoinsACombinedSyncInFlight() async {
        let gate = AsyncStreamGate()
        sync.onCall = { _ in await gate.wait() }
        let releases = releasesViewModel(app: playApp(), account: playAccount())
        let testers = testersViewModel(app: playApp(), account: playAccount())

        let first = Task { await releases.loadIfNeeded() }
        while sync.calls.isEmpty { await Task.yield() }
        let second = Task { await testers.loadIfNeeded() }
        for _ in 0..<20 { await Task.yield() }
        await gate.open()
        await first.value
        await second.value

        XCTAssertEqual(sync.calls.count, 1, "Never two Play edits at once")
    }

    func testTheCombinedSyncIsPerApp() async {
        await releasesViewModel(app: playApp(), account: playAccount()).loadIfNeeded()

        await testersViewModel(app: F.app("com.acme.other", provider: .googlePlay), account: playAccount()).loadIfNeeded()

        XCTAssertEqual(sync.calls, ["releasesAndTesters:com.acme.app", "releasesAndTesters:com.acme.other"])
    }

    // MARK: - Listings per platform

    private static func listing(_ locale: String, version: String?) -> StoreListing {
        let externalId = "1/\(version ?? "-")/\(locale)"
        return StoreListing(id: "\(F.accountId).\(externalId)", origin: RecordOrigin(accountId: F.accountId, provider: .apple, externalId: externalId),
                            appExternalId: "1", releaseExternalId: version, locale: locale, title: nil, subtitle: nil, description: nil,
                            keywords: nil, whatsNew: nil, promotionalText: nil, marketingUrl: nil, supportUrl: nil, details: nil)
    }

    func testOneListingSetHasOneUntitledGroup() {
        let groups = StoreListingGrouping.groups([Self.listing("en-US", version: "v-ios"), Self.listing("pt-BR", version: "v-ios")], releases: [])

        XCTAssertEqual(groups.count, 1)
        XCTAssertNil(groups[0].title)
        XCTAssertEqual(groups[0].records.count, 2)
    }

    func testListingsAreGroupedPerPlatform() {
        var mac = F.release("v-mac", app: "1")
        mac.platform = .macOS
        mac.versionName = "2.0"
        var ios = F.release("v-ios", app: "1")
        ios.versionName = "3.1"
        let listings = [Self.listing("en-US", version: "v-mac"), Self.listing("en-US", version: "v-ios"), Self.listing("de-DE", version: "v-ios"), Self.listing("en-US", version: "v-tv")]

        let groups = StoreListingGrouping.groups(listings, releases: [mac, ios])

        XCTAssertEqual(groups.map(\.id), ["v-ios", "v-mac", "v-tv"], "iOS first; a version that isn't cached last")
        XCTAssertEqual(groups.map(\.title), ["iOS 3.1", "macOS 2.0", String(localized: "Other Version")])
        XCTAssertEqual(groups[0].records.map(\.locale), ["en-US", "de-DE"], "Order inside a group is kept")
    }

    func testListingsScreenGroupsTheCachedSetsByPlatform() async throws {
        var mac = F.release("v-mac", app: "1")
        mac.platform = .macOS
        try await NormalizedStore(storage: storage).replace([F.release("v-ios", app: "1"), mac], for: F.accountId)
        try await NormalizedStore(storage: storage).replace([Self.listing("en-US", version: "v-mac"), Self.listing("en-US", version: "v-ios")], for: F.accountId)
        let sut = StoreSectionViewModels.listings(app: F.app("1"), account: F.account(), storage: storage, syncFactory: factory, analytics: analytics)

        await sut.loadIfNeeded()

        XCTAssertEqual(sut.uiState.groups.map(\.title), ["iOS 1.0", "macOS 1.0"])
        XCTAssertEqual(sync.calls, ["listings:1"], "Listings never read the releases from the store")
    }

    func testUnknownReleaseStatusIsANeutralLocalizedBadge() {
        XCTAssertEqual(ReleaseStatus.unknown.displayName, "Unknown")
        XCTAssertEqual(ReleaseStatus.unknown.color, .secondary)
        let decoded = try? JSONDecoder().decode(ReleaseStatus.self, from: Data("\"somethingNew\"".utf8))
        XCTAssertEqual(decoded, .unknown)
    }

    // MARK: - Team

    func testPlayTeamWithoutDeveloperIdReadsNothing() async {
        let sut = StoreSectionViewModels.team(account: F.account(provider: .googlePlay), app: nil, storage: storage, syncFactory: factory, analytics: analytics)

        await sut.loadIfNeeded()

        XCTAssertTrue(sut.uiState.needsDeveloperId)
        XCTAssertTrue(sync.calls.isEmpty, "Google needs the developer ID to list users")
    }

    func testPlayTeamPassesTheDeveloperId() async {
        let sut = StoreSectionViewModels.team(account: F.account(provider: .googlePlay, developerId: " 42 "), app: nil, storage: storage, syncFactory: factory, analytics: analytics)

        await sut.loadIfNeeded()

        XCTAssertFalse(sut.uiState.needsDeveloperId)
        XCTAssertEqual(sync.calls, ["team:42"])
    }

    func testTeamOfAnAppListsOnlyItsMembers() async throws {
        try await NormalizedStore(storage: storage).replace([
            F.member("all"), F.member("one", access: .apps(["1"])), F.member("other", access: .apps(["2"]))
        ], for: F.accountId)
        let sut = StoreSectionViewModels.team(account: F.account(), app: F.app("1"), storage: storage, syncFactory: factory, analytics: analytics)

        await sut.loadIfNeeded()

        XCTAssertEqual(sut.uiState.records.map(\.origin.externalId), ["all", "one"])
    }

    // MARK: - Routes to the store's own screens

    func testRecordsOpenTheStoresOwnScreens() async throws {
        let build = try JSONDecoder().decode(StoreBuild.self, from: Data(StoresGoldenBlobs.appleBuild.utf8))
        let builds = StoreSectionViewModels.builds(app: F.app("1234567890"), account: F.account(), storage: storage, syncFactory: factory, analytics: analytics)
        let route = await builds.route(for: build)
        guard case .buildDetail(let model, let appId, _)? = route else { return XCTFail("\(String(describing: route))") }
        XCTAssertEqual(model.id, "b-1")
        XCTAssertEqual(model.version, "42")
        XCTAssertEqual(model.marketingVersion, "2.6.0")
        XCTAssertEqual(appId, "1234567890")

        let group = try JSONDecoder().decode(TesterGroup.self, from: Data(StoresGoldenBlobs.appleTesterGroup.utf8))
        let groups = StoreSectionViewModels.testerGroups(app: F.app("1234567890"), account: F.account(), storage: storage, syncFactory: factory, coalescer: coalescer, analytics: analytics)
        guard case .betaGroupDetail(let betaGroup, _, _)? = await groups.route(for: group) else { return XCTFail() }
        XCTAssertEqual(betaGroup.id, "g-1")
        XCTAssertTrue(betaGroup.isPublicLinkEnabled)

        let playGroups = StoreSectionViewModels.testerGroups(app: F.app("com.acme.app", provider: .googlePlay), account: F.account(provider: .googlePlay), storage: storage, syncFactory: factory, coalescer: coalescer, analytics: analytics)
        var playGroup = group
        playGroup = TesterGroup(id: "x", origin: RecordOrigin(accountId: F.accountId, provider: .googlePlay, externalId: "com.acme.app/beta"), appExternalId: "com.acme.app", name: "beta", level: .open, testerCount: nil, publicLink: nil, createdAt: nil, details: nil)
        guard case .googlePlayTracks(let item, _)? = await playGroups.route(for: playGroup) else { return XCTFail() }
        XCTAssertEqual(item.packageName, "com.acme.app")
    }

    func testReleaseOrderingPutsProductionFirst() {
        let releases = [
            F.release("b", app: "1", channel: .testing(level: .internal, name: "internal")),
            F.release("a", app: "1"),
            F.release("c", app: "1", channel: .testing(level: .open, name: "beta"))
        ]

        let groups = StoreReleaseOrdering.grouped(releases)

        XCTAssertEqual(groups.map(\.channel.displayName), [ReleaseChannel.production.displayName, String(localized: "Open testing"), String(localized: "Internal testing")])
    }
}

/// Holds async callers until opened.
private actor AsyncStreamGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
