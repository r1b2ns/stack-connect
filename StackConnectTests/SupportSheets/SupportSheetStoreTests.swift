import XCTest
@testable import StackConnect

/// `SupportSheetStore` (plan §3.1) and `LaunchCounter`.
@MainActor
final class SupportSheetStoreTests: XCTestCase {

    private let suiteName = "SupportSheetStoreTests.\(UUID().uuidString)"
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: suiteName) ?? .standard

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try await super.tearDown()
    }

    func testAFreshStoreIsEmpty() {
        XCTAssertEqual(SupportSheetStore(defaults: defaults).load(), SupportSheetState())
    }

    func testRoundTrip() {
        let state = SupportSheetState(
            queue: [.tipJar, .gitHubStar, .appStoreRating],
            retired: [.openSource, .pushPlan],
            shownCount: 3,
            lastShownLaunch: 21,
            lastShownAt: Date(timeIntervalSinceReferenceDate: 800_000_000),
            firstSeenAt: Date(timeIntervalSinceReferenceDate: 790_000_000)
        )

        SupportSheetStore(defaults: defaults).save(state)

        XCTAssertEqual(SupportSheetStore(defaults: defaults).load(), state)
    }

    func testTheDocumentedKeys() {
        SupportSheetStore(defaults: defaults).save(SupportSheetState(
            queue: [.openSource], retired: [.tipJar], shownCount: 1, lastShownLaunch: 5,
            lastShownAt: .now, firstSeenAt: .now
        ))

        XCTAssertEqual(defaults.stringArray(forKey: "supportSheets.queue"), ["openSource"])
        XCTAssertEqual(defaults.stringArray(forKey: "supportSheets.retired"), ["tipJar"])
        XCTAssertEqual(defaults.integer(forKey: "supportSheets.shownCount"), 1)
        XCTAssertEqual(defaults.integer(forKey: "supportSheets.lastShownLaunch"), 5)
        XCTAssertNotNil(defaults.object(forKey: "supportSheets.lastShownAt") as? Date)
        XCTAssertNotNil(defaults.object(forKey: "supportSheets.launch.firstSeenAt") as? Date)
    }

    func testUnknownIdsAreDropped() {
        defaults.set(["futureKind", "gitHubStar", "gitHubStar", "openSource"], forKey: SupportSheetStore.queueKey)
        defaults.set(["anotherFutureKind", "tipJar"], forKey: SupportSheetStore.retiredKey)

        let state = SupportSheetStore(defaults: defaults).load()

        XCTAssertEqual(state.queue, [.gitHubStar, .openSource])
        XCTAssertEqual(state.retired, [.tipJar])
    }

    func testClearedOptionalsAreRemoved() {
        let store = SupportSheetStore(defaults: defaults)
        store.save(SupportSheetState(lastShownLaunch: 3, lastShownAt: .now))

        store.save(SupportSheetState())

        XCTAssertNil(defaults.object(forKey: SupportSheetStore.lastShownLaunchKey))
        XCTAssertNil(defaults.object(forKey: SupportSheetStore.lastShownAtKey))
    }

    func testDeleteAllAccountsKeepsTheSchedule() {
        XCTAssertEqual(SupportSheetStore.allKeys.count, 6)
        for key in SupportSheetStore.allKeys {
            XCTAssertTrue(AppPreferencesWipePolicy.keeps(key), key)
        }
        XCTAssertTrue(AppPreferencesWipePolicy.keeps(LaunchCounter.launchCountKey))
    }

    // MARK: - LaunchCounter

    func testLaunchCounterKeepsTheReviewPromptKey() {
        XCTAssertEqual(LaunchCounter.launchCountKey, "reviewPrompt.launchCount")
        XCTAssertEqual(ReviewPromptService.launchCountKey, LaunchCounter.launchCountKey)
    }

    func testLaunchCounterContinuesAnExistingCount() {
        defaults.set(41, forKey: "reviewPrompt.launchCount")
        let counter = LaunchCounter(defaults: defaults)

        counter.registerLaunch()
        counter.registerLaunch()

        XCTAssertEqual(counter.launchCount, 42, "Once per process, no count lost")
        XCTAssertTrue(counter.hasRegisteredLaunch)
    }

    func testDisabledLaunchCounterNeverCounts() {
        let counter = LaunchCounter(defaults: defaults, isEnabled: false)

        counter.registerLaunch()

        XCTAssertEqual(counter.launchCount, 0)
        XCTAssertFalse(counter.hasRegisteredLaunch)
    }

    func testReviewPromptAndSchedulerShareTheCounter() {
        let counter = LaunchCounter(defaults: defaults)
        let review = ReviewPromptService(launchCounter: counter, isEnabled: true)

        review.registerLaunch()

        XCTAssertEqual(counter.launchCount, 1)
        XCTAssertTrue(counter.hasRegisteredLaunch)
        XCTAssertEqual(review.launchCount, 1)
    }

    // MARK: - Flag

    func testTheFlagIsARemoteRevealOffByDefault() {
        XCTAssertFalse(FeatureFlag.supportSheets.defaultValue)
        XCTAssertEqual(FeatureFlag.supportSheets.rawValue, "featureFlag.supportSheets")
        XCTAssertEqual(FeatureFlag.supportSheets.remoteConfigKey, "support_sheets_enabled")
        XCTAssertFalse(FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues()).isEnabled(.supportSheets))
        XCTAssertTrue(FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: ["support_sheets_enabled": true]))
            .isEnabled(.supportSheets))
    }
}
