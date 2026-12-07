import XCTest
import StackCore
@testable import StackConnect

/// The Firebase Analytics widgets' snapshot (written by the app, read by the
/// extension), its mapping from the Analytics reports, and the Home widget
/// configuration that pins a project.
final class FirebaseAnalyticsWidgetSnapshotTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FirebaseAnalyticsWidgetSnapshotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    private var fileURL: URL { directory.appendingPathComponent(FirebaseAnalyticsWidgetSnapshotStore.fileName) }

    static func metrics(updatedAt: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> FirebaseAnalyticsWidgetMetrics {
        FirebaseAnalyticsWidgetMetrics(
            updatedAt: updatedAt, realtimeTotal: 42, realtimePerMinute: Array(0..<30),
            dau: 120, wau: 480, mau: 1_100, dauSeries: Array(100..<130), crashFreeRate: 0.9971
        )
    }

    // MARK: - Round trip

    func testSnapshotRoundTripsThroughTheFile() throws {
        let original = FirebaseAnalyticsWidgetSnapshot(
            generatedAt: Date(timeIntervalSince1970: 1_800_000_100),
            firebaseAccountCount: 2,
            projects: [
                FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "trailhead", displayName: "Trailhead",
                                               accountName: "Northwind", deepLink: "stackconnect://analytics/fb/trailhead",
                                               metrics: Self.metrics()),
                FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "mosaic", displayName: "Mosaic", needsAccess: true)
            ]
        )

        try FirebaseAnalyticsWidgetSnapshotStore.save(original, to: fileURL)

        XCTAssertEqual(FirebaseAnalyticsWidgetSnapshotStore.load(from: fileURL), original)
    }

    func testAnotherFormatVersionIsIgnored() throws {
        var snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1, projects: [])
        snapshot.version = FirebaseAnalyticsWidgetSnapshot.currentVersion + 1
        try FirebaseAnalyticsWidgetSnapshotStore.save(snapshot, to: fileURL)

        XCTAssertNil(FirebaseAnalyticsWidgetSnapshotStore.load(from: fileURL))
    }

    func testAMissingFileLoadsNothing() {
        XCTAssertNil(FirebaseAnalyticsWidgetSnapshotStore.load(from: fileURL))
    }

    func testProjectIdsQualifyTheAccount() {
        let snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 2, projects: [
            FirebaseAnalyticsWidgetProject(accountId: "a", projectId: "shared", displayName: "A"),
            FirebaseAnalyticsWidgetProject(accountId: "b", projectId: "shared", displayName: "B")
        ])

        XCTAssertEqual(snapshot.project(accountId: "b", projectId: "shared")?.displayName, "B")
        XCTAssertNotEqual(snapshot.projects[0].id, snapshot.projects[1].id)
    }

    func testOnlyAZeroAccountCountMeansNoAccount() {
        XCTAssertTrue(FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 0, projects: []).hasNoFirebaseAccount)
        XCTAssertFalse(FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: nil, projects: []).hasNoFirebaseAccount)
    }

    // MARK: - Stability thresholds

    func testCrashFreeLevels() {
        XCTAssertEqual(CrashFreeLevel(rate: 1), .good)
        XCTAssertEqual(CrashFreeLevel(rate: 0.995), .good)
        XCTAssertEqual(CrashFreeLevel(rate: 0.9949), .warning)
        XCTAssertEqual(CrashFreeLevel(rate: 0.98), .warning)
        XCTAssertEqual(CrashFreeLevel(rate: 0.9799), .critical)
        XCTAssertEqual(CrashFreeLevel(rate: 0.5), .critical)
    }

    // MARK: - Mapping

    func testSummaryMapsToWidgetNumbers() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let points = (0..<31).flatMap { day -> [ActiveUsersPoint] in
            let date = start.addingTimeInterval(Double(day) * 86_400)
            return [ActiveUsersPoint(date: date, value: day, series: .dau),
                    ActiveUsersPoint(date: date, value: day * 3, series: .wau)]
        }
        var active = AnalyticsActiveUsers()
        active.points = points.reversed()
        active.currentDAU = 30
        active.currentWAU = 90
        active.currentMAU = 200
        var minutes = Array(repeating: 0, count: 30)
        minutes[0] = 7 // now
        minutes[29] = 3 // 29 minutes ago
        let summary = AnalyticsWidgetSummary(
            activeUsers: active,
            realtime: AnalyticsRealtime(totalUsers: 9, usersPerMinute: minutes),
            crashFreeUsersRate: 0.991
        )

        let metrics = FirebaseAnalyticsWidgetMetrics(summary: summary, updatedAt: start)

        XCTAssertEqual(metrics.realtimeTotal, 9)
        XCTAssertEqual(metrics.realtimePerMinute.first, 3, "oldest minute first")
        XCTAssertEqual(metrics.realtimePerMinute.last, 7, "now last")
        XCTAssertEqual(metrics.dau, 30)
        XCTAssertEqual(metrics.wau, 90)
        XCTAssertEqual(metrics.mau, 200)
        XCTAssertEqual(metrics.dauSeries, Array(1...30), "the last 30 days of the DAU series, oldest first")
        XCTAssertEqual(metrics.crashFreeRate, 0.991)
        XCTAssertEqual(metrics.updatedAt, start)
    }

    func testFailedSectionsMapToNil() {
        let summary = AnalyticsWidgetSummary(activeUsers: AnalyticsActiveUsers(), realtime: nil, crashFreeUsersRate: nil)

        let metrics = FirebaseAnalyticsWidgetMetrics(summary: summary, updatedAt: Date())

        XCTAssertNil(metrics.realtimeTotal)
        XCTAssertTrue(metrics.realtimePerMinute.isEmpty)
        XCTAssertNil(metrics.dau, "no day at all is no data, not zero users")
        XCTAssertNil(metrics.crashFreeRate)
        XCTAssertFalse(metrics.hasRealtime || metrics.hasActiveUsers || metrics.hasStability)
    }

    func testADashboardSnapshotGivesItsWidgetSummary() {
        var snapshot = AnalyticsDashboardSnapshot(propertyId: "1")
        snapshot.crashFreeUsersRate = 0.97
        snapshot.realtime = AnalyticsRealtime(totalUsers: 5, usersPerMinute: [1, 2])
        snapshot.activeUsers.currentDAU = 12

        let summary = snapshot.widgetSummary

        XCTAssertEqual(summary.crashFreeUsersRate, 0.97)
        XCTAssertEqual(summary.realtime?.totalUsers, 5)
        XCTAssertEqual(summary.activeUsers.currentDAU, 12)
    }

    // MARK: - Home widget configuration

    /// Regression: configurations saved before Firebase widgets existed have
    /// no `firebaseProject` key and must still decode.
    func testConfigurationsSavedBeforeTheFirebaseTargetStillDecode() throws {
        let id = UUID()
        let json = #"[{"id":"\#(id.uuidString)","kind":"inReview","size":"compact"}]"#

        let decoded = try JSONDecoder().decode([HomeWidgetConfiguration].self, from: Data(json.utf8))

        XCTAssertEqual(decoded, [HomeWidgetConfiguration(id: id, kind: .inReview, size: .compact)])
        XCTAssertNil(decoded.first?.firebaseProject)
    }

    func testAFirebaseConfigurationRoundTripsThroughThePreferences() {
        let preferences = MockKeyStorable()
        let target = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "trailhead", displayName: "Trailhead", accountName: "Northwind")
        let stored = [
            HomeWidgetConfiguration(kind: .recentReviews),
            HomeWidgetConfiguration(kind: .firebaseStability, firebaseProject: target)
        ]

        preferences.setObject(stored, forKey: HomeViewModel.widgetsStorageKey)
        let loaded: [HomeWidgetConfiguration]? = preferences.object(forKey: HomeViewModel.widgetsStorageKey)

        XCTAssertEqual(loaded, stored)
        XCTAssertEqual(loaded?.last?.firebaseProject?.id, FirebaseAnalyticsWidgetProject.id(accountId: "fb", projectId: "trailhead"))
    }

    func testOnlyFirebaseKindsNeedAProject() {
        XCTAssertEqual(
            Set(HomeWidgetKind.allCases.filter(\.requiresFirebaseProject)),
            [.firebaseRealtime, .firebaseActiveUsers, .firebaseStability]
        )
    }
}
