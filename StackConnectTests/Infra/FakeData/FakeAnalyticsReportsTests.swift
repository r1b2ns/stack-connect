import XCTest
import APIProviderFirebase
@testable import StackConnect

/// Fake data mode answers the Analytics dashboard's queries (`runReport`,
/// `batchRunReports`, cohorts, `runRealtimeReport`) from the request body,
/// through the real provider and `AnalyticsDashboardService`.
@MainActor
final class FakeAnalyticsReportsTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_796_817_600))

    private func provider() throws -> APIProviderFirebase {
        let keys = FakeKeyStorable()
        FakeDataSeeder.writeCredentials(into: keys)
        let credentials: FirebaseCredentials = try XCTUnwrap(keys.object(forKey: "credentials.\(FakeDataSeeder.AccountID.northwindFirebase)"))
        let factory = FakeFirebaseProviderFactory(server: FakeFirebaseServer(clock: clock))
        return try XCTUnwrap(factory.makeProvider(serviceAccountJSON: credentials.serviceAccountJSON))
    }

    func testEverySectionHasDataForEverySeededProject() async throws {
        let provider = try provider()
        let now = clock.now
        for project in FakeFirebaseCatalog.projects {
            let snapshot = try await AnalyticsDashboardService(provider: provider, now: { now }).fetchDashboard(projectId: project.projectId)

            XCTAssertEqual(snapshot.propertyId, project.analyticsPropertyId)
            XCTAssertEqual(snapshot.activeUsers.points.count, 31 * 3)
            XCTAssertGreaterThan(snapshot.activeUsers.currentDAU, 0)
            let metrics = try XCTUnwrap(snapshot.keyMetrics, project.projectId)
            XCTAssertGreaterThan(metrics.newUsers, 0)
            XCTAssertGreaterThan(metrics.averageEngagementTime ?? 0, 60)
            XCTAssertGreaterThan(metrics.totalRevenue, 0)
            XCTAssertEqual(snapshot.topEvents.count, 10)
            XCTAssertEqual(snapshot.topEvents.map(\.value), snapshot.topEvents.map(\.value).sorted(by: >))
            XCTAssertFalse(snapshot.keyEvents.isEmpty)
            XCTAssertTrue(Set(snapshot.keyEvents.map(\.name)).isSubset(of: ["first_open", "tutorial_complete", "sign_up", "purchase", "in_app_purchase"]))
            XCTAssertEqual(snapshot.countries.count, 10)
            XCTAssertEqual(Set(snapshot.platforms.map(\.name)), ["iOS", "Android", "web"])
            XCTAssertEqual(snapshot.appVersions.count, 10)
            XCTAssertEqual(snapshot.acquisition.count, 10)
            XCTAssertTrue(snapshot.acquisition.allSatisfy { $0.name.contains(" / ") })
            let crashFree = try XCTUnwrap(snapshot.crashFreeUsersRate)
            XCTAssertTrue((0.9...1).contains(crashFree))
            XCTAssertEqual(snapshot.retention.count, 6)
            XCTAssertEqual(snapshot.retention.first?.retention.first ?? nil, 1)
            XCTAssertEqual(snapshot.retention.last?.retention.compactMap { $0 }.count, 2, "week 0 and the week in progress")
            let realtime = try XCTUnwrap(snapshot.realtime)
            XCTAssertGreaterThan(realtime.totalUsers, 0)
            XCTAssertTrue(realtime.usersPerMinute.allSatisfy { $0 > 0 })
        }
    }

    func testValuesAreDeterministic() async throws {
        let now = clock.now
        let project = FakeFirebaseCatalog.projects[0].projectId
        let first = try await AnalyticsDashboardService(provider: provider(), now: { now }).fetchDashboard(projectId: project)
        let second = try await AnalyticsDashboardService(provider: provider(), now: { now }).fetchDashboard(projectId: project)

        XCTAssertEqual(first, second)
    }

    /// Growth metrics and the dashboard chart read the same date series.
    func testTheDateReportIsUnchanged() async throws {
        let project = FakeFirebaseCatalog.projects[0]
        let report = try await provider().request(
            FirebaseAPI.analyticsData(propertyId: project.analyticsPropertyId).runReport(
                RunReportRequest(
                    dimensions: [.init(name: "date")],
                    metrics: [.init(name: "activeUsers"), .init(name: "active7DayUsers"), .init(name: "active28DayUsers")],
                    dateRanges: [.init(startDate: "30daysAgo", endDate: "today")]
                )
            )
        )

        XCTAssertEqual(report.rows?.count, 31)
        XCTAssertEqual(report.metricHeaders?.compactMap(\.name), ["activeUsers", "active7DayUsers", "active28DayUsers"])
        XCTAssertEqual(report.rows?.first?.metricValues?.count, 3)
    }

    func testCurrencyFollowsTheProjectRegion() async throws {
        let now = clock.now
        let europe = try XCTUnwrap(FakeFirebaseCatalog.projects.first { $0.locationId.hasPrefix("europe") })
        let snapshot = try await AnalyticsDashboardService(provider: provider(), now: { now }).fetchDashboard(projectId: europe.projectId)

        XCTAssertEqual(snapshot.keyMetrics?.currencyCode, "EUR")
    }
}
