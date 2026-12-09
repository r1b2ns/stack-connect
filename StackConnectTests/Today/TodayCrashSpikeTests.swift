import XCTest
import APIProviderFirebase
import StackCore
@testable import StackConnect

/// The crash spike by version (plan `today.md` phase 5): the GA4 query and
/// its mapping, the spike rule (minimum users, thresholds, baselines) and
/// the Needs attention card.
@MainActor
final class TodayCrashSpikeTests: XCTestCase {

    private let now = TodayFixtures.now

    // MARK: Query

    func testTheQueryAsksCrashFreeAndActiveUsersByVersionAndPlatformOverTwoNamedWeeks() throws {
        let data = try JSONEncoder().encode(AnalyticsVersionStabilityQuery.request)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        let dimensions = (json["dimensions"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
        let metrics = (json["metrics"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
        let ranges = json["dateRanges"] as? [[String: Any]]
        XCTAssertEqual(dimensions, ["appVersion", "platform"])
        XCTAssertEqual(metrics, ["activeUsers", "crashFreeUsersRate"])
        XCTAssertEqual(ranges?.count, 2)
        XCTAssertEqual(ranges?.first?["startDate"] as? String, "6daysAgo")
        XCTAssertEqual(ranges?.first?["endDate"] as? String, "today")
        XCTAssertEqual(ranges?.first?["name"] as? String, "current")
        XCTAssertEqual(ranges?.last?["startDate"] as? String, "13daysAgo")
        XCTAssertEqual(ranges?.last?["endDate"] as? String, "7daysAgo")
        XCTAssertEqual(ranges?.last?["name"] as? String, "previous")
    }

    func testAnUnnamedDateRangeIsNotEncoded() throws {
        let data = try JSONEncoder().encode(RunReportRequest.DateRange(startDate: "30daysAgo", endDate: "today"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["name"], "The other reports' bodies are unchanged")
    }

    // MARK: Mapping (fixture)

    private static let fixture = #"""
    {"dimensionHeaders": [{"name": "appVersion"}, {"name": "platform"}, {"name": "dateRange"}],
     "metricHeaders": [{"name": "activeUsers", "type": "TYPE_INTEGER"}, {"name": "crashFreeUsersRate", "type": "TYPE_FLOAT"}],
     "rows": [
       {"dimensionValues": [{"value": "2.5.9"}, {"value": "iOS"}, {"value": "current"}], "metricValues": [{"value": "4210"}, {"value": "0.9612"}]},
       {"dimensionValues": [{"value": "2.5.8"}, {"value": "iOS"}, {"value": "current"}], "metricValues": [{"value": "1830"}, {"value": "0.9941"}]},
       {"dimensionValues": [{"value": "2.5.8"}, {"value": "iOS"}, {"value": "previous"}], "metricValues": [{"value": "5120"}, {"value": "0.9938"}]},
       {"dimensionValues": [{"value": "(not set)"}, {"value": "Android"}, {"value": "current"}], "metricValues": [{"value": "12"}, {"value": "1"}]}
     ],
     "rowCount": 4}
    """#

    func testTheFixtureMapsToTheCurrentAndPreviousWeeks() throws {
        let report = try JSONDecoder().decode(RunReportResponse.self, from: Data(Self.fixture.utf8))

        let stability = AnalyticsVersionStabilityMapper.stability(report, fetchedAt: now)

        XCTAssertEqual(stability.fetchedAt, now)
        XCTAssertEqual(stability.current.count, 3)
        XCTAssertEqual(stability.current.first, FirebaseVersionStabilityRow(appVersion: "2.5.9", platform: "iOS", activeUsers: 4210, crashFreeRate: 0.9612))
        XCTAssertEqual(stability.previous, [FirebaseVersionStabilityRow(appVersion: "2.5.8", platform: "iOS", activeUsers: 5120, crashFreeRate: 0.9938)])
        XCTAssertEqual(stability.windowStart, now.addingTimeInterval(-7 * 86_400))
    }

    func testUnnamedRangesAndASingleRangeMapToo() throws {
        let unnamed = #"""
        {"dimensionHeaders": [{"name": "appVersion"}, {"name": "platform"}, {"name": "dateRange"}],
         "metricHeaders": [{"name": "activeUsers"}, {"name": "crashFreeUsersRate"}],
         "rows": [
           {"dimensionValues": [{"value": "3.0"}, {"value": "Android"}, {"value": "date_range_0"}], "metricValues": [{"value": "90"}, {"value": "0.99"}]},
           {"dimensionValues": [{"value": "2.9"}, {"value": "Android"}, {"value": "date_range_1"}], "metricValues": [{"value": "80"}, {"value": "0.995"}]}
         ]}
        """#
        let single = #"""
        {"dimensionHeaders": [{"name": "appVersion"}, {"name": "platform"}],
         "metricHeaders": [{"name": "activeUsers"}],
         "rows": [{"dimensionValues": [{"value": "3.0"}, {"value": "iOS"}], "metricValues": [{"value": "90"}]}]}
        """#

        let first = AnalyticsVersionStabilityMapper.stability(try JSONDecoder().decode(RunReportResponse.self, from: Data(unnamed.utf8)), fetchedAt: now)
        let second = AnalyticsVersionStabilityMapper.stability(try JSONDecoder().decode(RunReportResponse.self, from: Data(single.utf8)), fetchedAt: now)

        XCTAssertEqual(first.current.map(\.appVersion), ["3.0"])
        XCTAssertEqual(first.previous.map(\.appVersion), ["2.9"])
        XCTAssertEqual(second.current, [FirebaseVersionStabilityRow(appVersion: "3.0", platform: "iOS", activeUsers: 90, crashFreeRate: nil)])
        XCTAssertTrue(second.previous.isEmpty)
    }

    // MARK: Spike rule

    private func row(_ version: String, _ users: Int, _ crashFree: Double?, platform: String = "iOS") -> FirebaseVersionStabilityRow {
        FirebaseVersionStabilityRow(appVersion: version, platform: platform, activeUsers: users, crashFreeRate: crashFree)
    }

    private func stability(current: [FirebaseVersionStabilityRow], previous: [FirebaseVersionStabilityRow] = []) -> FirebaseVersionStability {
        FirebaseVersionStability(fetchedAt: now, current: current, previous: previous)
    }

    func testAVersionCrashingThreeTimesMoreThanThePreviousOneIsASpike() throws {
        let spikes = CrashSpikeDetector.spikes(in: stability(current: [row("2.5.9", 400, 0.97), row("2.5.8", 900, 0.99)]))

        let spike = try XCTUnwrap(spikes.first)
        XCTAssertEqual(spikes.count, 1)
        XCTAssertEqual(spike.appVersion, "2.5.9")
        XCTAssertEqual(spike.baselineVersion, "2.5.8")
        XCTAssertEqual(try XCTUnwrap(spike.ratio), 3, accuracy: 0.001)
        XCTAssertEqual(spike.affectedUsers, 12)
    }

    func testAVersionNeedsFiftyUsers() {
        XCTAssertTrue(CrashSpikeDetector.spikes(in: stability(current: [row("2.5.9", 49, 0.90), row("2.5.8", 900, 0.99)])).isEmpty,
                      "49 users: too few to tell")
        XCTAssertEqual(CrashSpikeDetector.spikes(in: stability(current: [row("2.5.9", 50, 0.90), row("2.5.8", 900, 0.99)])).count, 1)
    }

    func testBothThresholdsMustHold() {
        // 3× the crashes, but only 0.2 point of crash-free users: no spike.
        XCTAssertTrue(CrashSpikeDetector.spikes(in: stability(current: [row("2.5.9", 400, 0.997), row("2.5.8", 900, 0.999)])).isEmpty)
        // 1.5 points lower, but only 1.6× the crashes: no spike.
        XCTAssertTrue(CrashSpikeDetector.spikes(in: stability(current: [row("2.5.9", 400, 0.96), row("2.5.8", 900, 0.975)])).isEmpty)
        // Exactly 2× and 1 point: a spike.
        XCTAssertEqual(CrashSpikeDetector.spikes(in: stability(current: [row("2.5.9", 400, 0.98), row("2.5.8", 900, 0.99)])).count, 1)
    }

    func testHealthyVersionsAreNoSpike() {
        let spikes = CrashSpikeDetector.spikes(in: stability(
            current: [row("2.5.9", 400, 0.995), row("2.5.8", 900, 0.994), row("2.5.7", 300, 0.993)],
            previous: [row("2.5.8", 1500, 0.994)]
        ))
        XCTAssertTrue(spikes.isEmpty)
    }

    func testThePreviousVersionOfTheWeekBeforeIsTheBaselineWhenItIsGone() throws {
        let spike = try XCTUnwrap(CrashSpikeDetector.spikes(in: stability(
            current: [row("3.0.0", 1200, 0.95)],
            previous: [row("2.9.1", 1000, 0.99), row("3.0.0", 20, 0.95)]
        )).first)
        XCTAssertEqual(spike.baselineVersion, "2.9.1")
        XCTAssertEqual(spike.baselineCrashFreeRate, 0.99)
    }

    func testThePlatformsOtherVersionsTogetherAreTheLastBaseline() throws {
        // 3.1 is the oldest version: no previous one, compared with 3.2 + 3.3.
        let spike = try XCTUnwrap(CrashSpikeDetector.spikes(in: stability(
            current: [row("3.1", 100, 0.90), row("3.2", 100, 0.99), row("3.3", 100, 0.99)]
        )).first { $0.appVersion == "3.1" })
        XCTAssertNil(spike.baselineVersion)
        XCTAssertEqual(spike.baselineCrashFreeRate, 0.99, accuracy: 0.0001)
    }

    func testWithoutABaselineThereIsNoSpike() {
        XCTAssertTrue(CrashSpikeDetector.spikes(in: stability(current: [row("1.0", 500, 0.80)])).isEmpty, "A lone version: nothing to compare")
        XCTAssertTrue(CrashSpikeDetector.spikes(in: stability(current: [row("1.1", 500, 0.80), row("1.0", 30, 0.99)])).isEmpty,
                      "A previous version under 50 users is no baseline")
    }

    func testPlatformsAreComparedSeparatelyAndUnsetVersionsIgnored() {
        let spikes = CrashSpikeDetector.spikes(in: stability(current: [
            row("2.5.9", 400, 0.99, platform: "iOS"),
            row("2.5.8", 400, 0.97, platform: "Android"),
            row("2.5.9", 400, 0.97, platform: "Android"),
            row("(not set)", 400, 0.50, platform: "iOS")
        ]))
        XCTAssertTrue(spikes.isEmpty, "iOS 2.5.9 has no older iOS version; Android 2.5.9 is no worse than Android 2.5.8")
    }

    func testABaselineWithoutCrashesHasNoRatio() throws {
        let spike = try XCTUnwrap(CrashSpikeDetector.spikes(in: stability(current: [row("2.0", 300, 0.98), row("1.9", 300, 1)])).first)
        XCTAssertNil(spike.ratio)
        XCTAssertEqual(TodayCardPresentation.crashSpikeLine(spike), "Crash spike in 2.0 · 6 users affected")
    }

    // MARK: Card

    private func project(_ stability: FirebaseVersionStability?) -> FirebaseAnalyticsWidgetProject {
        FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "trailhead", displayName: "Trailhead", versionStability: stability)
    }

    func testASpikeIsANeedsAttentionCardOpeningTheAnalyticsDashboard() throws {
        let card = try XCTUnwrap(FirebaseTodayProvider.crashSpikeCards(
            project: project(stability(current: [row("2.5.9", 400, 0.97), row("2.5.8", 900, 0.99)])), now: now
        ).first)

        XCTAssertEqual(card.section, .attention)
        XCTAssertEqual(card.priority, FirebaseTodayProvider.Priority.crashSpike)
        XCTAssertEqual(card.id, "today.crashspike.fb.trailhead.iOS.2.5.9")
        XCTAssertEqual(card.dedupeKey, "crashspike.trailhead.iOS.2.5.9")
        XCTAssertEqual(card.content.analyticsKind, "crash_spike")
        XCTAssertEqual(card.destination, .analytics(HomeWidgetFirebaseTarget(accountId: "fb", projectId: "trailhead", displayName: "Trailhead")))
        let presentation = TodayCardPresentation(card: card)
        XCTAssertEqual(presentation.title, "Trailhead")
        XCTAssertEqual(presentation.subtitle, "Crashes 3× higher in 2.5.9 · 12 users affected")
        XCTAssertEqual(presentation.platform, .iOS)
    }

    func testOldNumbersAndProjectsWithoutThemAddNoCard() {
        var old = stability(current: [row("2.5.9", 400, 0.97), row("2.5.8", 900, 0.99)])
        old.fetchedAt = now.addingTimeInterval(-3 * 86_400)
        XCTAssertTrue(FirebaseTodayProvider.crashSpikeCards(project: project(old), now: now).isEmpty)
        XCTAssertTrue(FirebaseTodayProvider.crashSpikeCards(project: project(nil), now: now).isEmpty)
    }

    func testAProjectShowsAtMostTwoSpikesTheMostAffectedFirst() {
        let cards = FirebaseTodayProvider.crashSpikeCards(project: project(stability(current: [
            row("1.0", 1000, 0.995, platform: "iOS"), row("1.1", 1000, 0.95, platform: "iOS"),
            row("1.0", 1000, 0.995, platform: "Android"), row("1.1", 500, 0.95, platform: "Android"),
            row("1.0", 1000, 0.995, platform: "web"), row("1.1", 100, 0.95, platform: "web")
        ])), now: now)

        XCTAssertEqual(cards.count, 2)
        XCTAssertEqual(cards.compactMap { card -> String? in
            guard case .crashSpike(let item) = card.content else { return nil }
            return item.spike.platform
        }, ["iOS", "Android"])
    }
}
