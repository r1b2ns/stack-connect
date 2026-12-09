import XCTest
@testable import StackConnect

/// Flag `today` (plan `today.md` T6, §8): the first tab keeps its raw value
/// and switches its title and icon between Today and Apps.
@MainActor
final class TodayTabTests: XCTestCase {

    // MARK: - Flag

    func testTodayFlagIsRemoteAndOffByDefault() {
        XCTAssertFalse(FeatureFlag.today.defaultValue)
        XCTAssertEqual(FeatureFlag.today.rawValue, "featureFlag.today")
        XCTAssertEqual(FeatureFlag.today.remoteConfigKey, "today_enabled")

        let suite = "TodayTabTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        XCTAssertFalse(FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues()).isEnabled(.today))
        XCTAssertTrue(FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: ["today_enabled": true])).isEnabled(.today))
    }

    // MARK: - Tab title and icon

    func testFirstTabIsAppsWithTheFlagOff() {
        let flags = FeatureFlags.testing([.today: false])

        XCTAssertEqual(RootTab.accounts.title(featureFlags: flags), String(localized: "Apps"))
        XCTAssertEqual(RootTab.accounts.systemImage(featureFlags: flags), "apps.iphone")
    }

    func testFirstTabIsTodayWithTheFlagOn() {
        let flags = FeatureFlags.testing([.today: true])

        XCTAssertEqual(RootTab.accounts.title(featureFlags: flags), "Today")
        XCTAssertEqual(RootTab.accounts.systemImage(featureFlags: flags), "sun.max")
    }

    func testTheFirstTabKeepsItsRawValueAndAnalyticsDestination() {
        XCTAssertEqual(RootTab.accounts.rawValue, "accounts")
        XCTAssertEqual(RootTab.accounts.analyticsDestination, .dashboard)
        XCTAssertEqual(RootTab.available(featureFlags: .testing([.today: true])).first, .accounts)
    }

    func testOtherTabsDoNotDependOnTheFlag() {
        let on = FeatureFlags.testing([.today: true])
        let off = FeatureFlags.testing([.today: false])
        for tab in RootTab.allCases where tab != .accounts {
            XCTAssertEqual(tab.title(featureFlags: on), tab.title(featureFlags: off))
            XCTAssertEqual(tab.systemImage(featureFlags: on), tab.systemImage(featureFlags: off))
        }
    }

    func testCoordinatorReadsTheFlagOnce() {
        let on = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: .testing([.today: true]))
        let off = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: .testing([.today: false]))

        XCTAssertTrue(on.showsToday)
        XCTAssertEqual(on.title(for: .accounts), "Today")
        XCTAssertEqual(on.systemImage(for: .accounts), "sun.max")
        XCTAssertFalse(off.showsToday)
        XCTAssertEqual(off.systemImage(for: .accounts), "apps.iphone")
    }
}
