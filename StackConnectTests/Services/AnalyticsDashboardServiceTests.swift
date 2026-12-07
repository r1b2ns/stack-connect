import XCTest
import APIProviderFirebase
@testable import StackConnect

/// The Analytics dashboard's queries (property lookup, core report, two
/// batches, cohorts, realtime) through the real `APIProviderFirebase` with a
/// scripted executor, and how each answer maps to a section.
final class AnalyticsDashboardServiceTests: XCTestCase {

    private var executor: ScriptedFirebaseExecutor!
    private var provider: APIProviderFirebase!

    /// Wednesday 2026-12-09 12:00 UTC: the last complete week is Nov 29 – Dec 5.
    private static let now = Date(timeIntervalSince1970: 1_796_817_600)

    override func setUp() {
        super.setUp()
        executor = ScriptedFirebaseExecutor { Self.answer($0) }
        provider = APIProviderFirebase(authenticator: FakeFirebaseAuthenticator(), requestExecutor: executor)
    }

    override func tearDown() {
        provider = nil
        executor = nil
        super.tearDown()
    }

    private func makeSUT() -> AnalyticsDashboardService {
        AnalyticsDashboardService(provider: provider, now: { Self.now })
    }

    // MARK: - Fixtures

    private static let detailsJSON = #"{"analyticsProperty": {"id": "123", "displayName": "Demo – GA4"}}"#

    private static let coreJSON = #"""
    {"rows": [
      {"dimensionValues": [{"value": "20261207"}], "metricValues": [{"value": "10"}, {"value": "30"}, {"value": "90"}]},
      {"dimensionValues": [{"value": "20261208"}], "metricValues": [{"value": "12"}, {"value": "31"}, {"value": "91"}]}
    ]}
    """#

    private static let batchAJSON = #"""
    {"reports": [
      {"metricHeaders": [{"name": "newUsers"}, {"name": "userEngagementDuration"}, {"name": "activeUsers"}, {"name": "totalRevenue"}],
       "rows": [{"metricValues": [{"value": "420"}, {"value": "15000"}, {"value": "100"}, {"value": "1234.5"}]}],
       "metadata": {"currencyCode": "EUR"}},
      {"rows": [{"dimensionValues": [{"value": "user_engagement"}], "metricValues": [{"value": "50"}]},
                {"dimensionValues": [{"value": "screen_view"}], "metricValues": [{"value": "80"}]}]},
      {"rows": [{"dimensionValues": [{"value": "purchase"}], "metricValues": [{"value": "7"}]},
                {"dimensionValues": [{"value": "screen_view"}], "metricValues": [{"value": "0"}]},
                {"dimensionValues": [{"value": "first_open"}], "metricValues": [{"value": "12.0"}]}]},
      {"rows": [{"dimensionValues": [{"value": "Brazil"}], "metricValues": [{"value": "60"}]}]},
      {"rows": [{"dimensionValues": [{"value": "iOS"}], "metricValues": [{"value": "70"}]},
                {"dimensionValues": [{"value": "Android"}], "metricValues": [{"value": "30"}]}]}
    ]}
    """#

    private static let batchBJSON = #"""
    {"reports": [
      {"rows": [{"dimensionValues": [{"value": "2.0.0"}], "metricValues": [{"value": "40"}]}]},
      {"rows": [{"dimensionValues": [{"value": "google"}, {"value": "organic"}], "metricValues": [{"value": "25"}]}]},
      {"metricHeaders": [{"name": "crashFreeUsersRate"}], "rows": [{"metricValues": [{"value": "0.9934"}]}]}
    ]}
    """#

    private static let cohortJSON = #"""
    {"rows": [
      {"dimensionValues": [{"value": "cohort_0"}, {"value": "0000"}], "metricValues": [{"value": "100"}]},
      {"dimensionValues": [{"value": "cohort_0"}, {"value": "0001"}], "metricValues": [{"value": "25"}]},
      {"dimensionValues": [{"value": "cohort_0"}, {"value": "0002"}], "metricValues": [{"value": "10"}]},
      {"dimensionValues": [{"value": "cohort_5"}, {"value": "0000"}], "metricValues": [{"value": "50"}]}
    ]}
    """#

    private static let realtimeJSON = #"""
    {"rows": [{"dimensionValues": [{"value": "00"}], "metricValues": [{"value": "4"}]},
              {"dimensionValues": [{"value": "02"}], "metricValues": [{"value": "6"}]}],
     "totals": [{"dimensionValues": [{"value": "RESERVED_TOTAL"}], "metricValues": [{"value": "8"}]}]}
    """#

    private static func body(_ request: URLRequest) -> String {
        request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private static func answer(_ request: URLRequest) -> (status: Int, json: String) {
        let url = request.url?.absoluteString ?? ""
        if url.contains("analyticsDetails") { return (200, detailsJSON) }
        if url.contains(":runRealtimeReport") { return (200, realtimeJSON) }
        if url.contains(":batchRunReports") {
            return body(request).contains("keyEvents") ? (200, batchAJSON) : (200, batchBJSON)
        }
        if url.contains(":runReport") {
            return body(request).contains("cohortSpec") ? (200, cohortJSON) : (200, coreJSON)
        }
        return (404, "{}")
    }

    private static let failureJSON = #"{"error": {"code": 400, "status": "INVALID_ARGUMENT", "message": "bad"}}"#

    // MARK: - Sections

    func testEverySectionIsMapped() async throws {
        let snapshot = try await makeSUT().fetchDashboard(projectId: "demo")

        XCTAssertEqual(snapshot.propertyId, "123")
        XCTAssertEqual(snapshot.propertyDisplayName, "Demo – GA4")
        XCTAssertEqual(snapshot.activeUsers.points.count, 6)
        XCTAssertEqual(snapshot.activeUsers.currentDAU, 12, "latest day")
        XCTAssertEqual(snapshot.activeUsers.currentWAU, 31)
        XCTAssertEqual(snapshot.activeUsers.currentMAU, 91)

        let metrics = try XCTUnwrap(snapshot.keyMetrics)
        XCTAssertEqual(metrics.newUsers, 420)
        XCTAssertEqual(try XCTUnwrap(metrics.averageEngagementTime), 150, accuracy: 0.001, "15000 s ÷ 100 users")
        XCTAssertEqual(metrics.totalRevenue, 1234.5, accuracy: 0.001)
        XCTAssertEqual(metrics.currencyCode, "EUR")

        XCTAssertEqual(snapshot.topEvents.map(\.name), ["screen_view", "user_engagement"], "highest first")
        XCTAssertEqual(snapshot.keyEvents, [.init(name: "first_open", value: 12), .init(name: "purchase", value: 7)], "zeros dropped")
        XCTAssertEqual(snapshot.countries, [.init(name: "Brazil", value: 60)])
        XCTAssertEqual(snapshot.platforms.map(\.name), ["iOS", "Android"])
        XCTAssertEqual(snapshot.appVersions, [.init(name: "2.0.0", value: 40)])
        XCTAssertEqual(snapshot.acquisition, [.init(name: "google / organic", value: 25)])
        XCTAssertEqual(try XCTUnwrap(snapshot.crashFreeUsersRate), 0.9934, accuracy: 0.00001)
    }

    func testRetentionIsTheShareOfWeekZeroAndFutureWeeksAreEmpty() async throws {
        let snapshot = try await makeSUT().fetchDashboard(projectId: "demo")

        XCTAssertEqual(snapshot.retention.count, 2, "cohorts without users are dropped")
        let first = snapshot.retention[0]
        XCTAssertEqual(AnalyticsDashboardMapper.apiDay(first.weekStart), "2026-10-25")
        XCTAssertEqual(first.users, 100)
        XCTAssertEqual(first.retention, [1, 0.25, 0.1, 0, 0, 0], "every week of the oldest cohort has started")

        let last = snapshot.retention[1]
        XCTAssertEqual(AnalyticsDashboardMapper.apiDay(last.weekStart), "2026-11-29")
        XCTAssertEqual(last.users, 50)
        XCTAssertEqual(last.retention, [1, 0, nil, nil, nil, nil], "week 1 started Dec 6, week 2 is in the future")
    }

    func testCohortRequestUsesSixWeeklyCohortsAndNoDateRanges() async throws {
        _ = try await makeSUT().fetchDashboard(projectId: "demo")

        let request = try XCTUnwrap(executor.requests.first { Self.body($0).contains("cohortSpec") })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertNil(json["dateRanges"])
        let spec = try XCTUnwrap(json["cohortSpec"] as? [String: Any])
        let cohorts = try XCTUnwrap(spec["cohorts"] as? [[String: Any]])
        XCTAssertEqual(cohorts.count, 6)
        XCTAssertEqual(cohorts.first?["name"] as? String, "cohort_0")
        XCTAssertEqual(cohorts.first?["dimension"] as? String, "firstSessionDate")
        XCTAssertEqual(cohorts.first?["dateRange"] as? [String: String], ["startDate": "2026-10-25", "endDate": "2026-10-31"])
        XCTAssertEqual(cohorts.last?["dateRange"] as? [String: String], ["startDate": "2026-11-29", "endDate": "2026-12-05"])
        let range = try XCTUnwrap(spec["cohortsRange"] as? [String: Any])
        XCTAssertEqual(range["granularity"] as? String, "WEEKLY")
        XCTAssertEqual(range["endOffset"] as? Int, 5)
    }

    func testRealtimeHasTheDistinctTotalAndThirtyMinutes() async throws {
        let snapshot = try await makeSUT().fetchDashboard(projectId: "demo")
        let realtime = try XCTUnwrap(snapshot.realtime)

        XCTAssertEqual(realtime.totalUsers, 8, "from totals, not the sum of minutes")
        XCTAssertEqual(realtime.usersPerMinute.count, 30)
        XCTAssertEqual(realtime.usersPerMinute[0], 4)
        XCTAssertEqual(realtime.usersPerMinute[1], 0)
        XCTAssertEqual(realtime.usersPerMinute[2], 6)
    }

    func testRealtimeWithoutTotalsFallsBackToTheBusiestMinute() throws {
        let data = Data(#"{"rows": [{"dimensionValues": [{"value": "01"}], "metricValues": [{"value": "9"}]}]}"#.utf8)
        let report = try JSONDecoder().decode(RunRealtimeReportResponse.self, from: data)

        XCTAssertEqual(AnalyticsDashboardMapper.realtime(report).totalUsers, 9)
    }

    func testRequestsGoToTheLinkedProperty() async throws {
        _ = try await makeSUT().fetchDashboard(projectId: "demo")

        let paths = executor.requests.compactMap { $0.url?.path }
        XCTAssertEqual(paths.first, "/v1beta1/projects/demo/analyticsDetails")
        XCTAssertEqual(paths.filter { $0 == "/v1beta/properties/123:batchRunReports" }.count, 2)
        XCTAssertEqual(paths.filter { $0 == "/v1beta/properties/123:runReport" }.count, 2, "core + cohorts")
        XCTAssertEqual(paths.filter { $0 == "/v1beta/properties/123:runRealtimeReport" }.count, 1)
    }

    func testBatchRequestsOrderTheTopTenByTheirMetric() async throws {
        _ = try await makeSUT().fetchDashboard(projectId: "demo")

        let batchA = try XCTUnwrap(executor.requests.first { Self.body($0).contains("keyEvents") })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(batchA.httpBody)) as? [String: Any])
        let requests = try XCTUnwrap(json["requests"] as? [[String: Any]])
        XCTAssertEqual(requests.count, 5, "the API's maximum per batch")
        XCTAssertTrue(requests.allSatisfy { $0["property"] == nil })
        let events = requests[1]
        XCTAssertEqual(events["limit"] as? Int, 10)
        let orderBy = try XCTUnwrap((events["orderBys"] as? [[String: Any]])?.first)
        XCTAssertEqual((orderBy["metric"] as? [String: String])?["metricName"], "eventCount")
        XCTAssertEqual(orderBy["desc"] as? Bool, true)
    }

    // MARK: - Partial failures

    func testAFailingBatchOnlyEmptiesItsSections() async throws {
        executor.handler = { request in
            if Self.body(request).contains("appVersion") { return (400, Self.failureJSON) }
            return Self.answer(request)
        }

        let snapshot = try await makeSUT().fetchDashboard(projectId: "demo")

        XCTAssertTrue(snapshot.appVersions.isEmpty)
        XCTAssertTrue(snapshot.acquisition.isEmpty)
        XCTAssertNil(snapshot.crashFreeUsersRate)
        XCTAssertNotNil(snapshot.keyMetrics, "batch A still loads")
        XCTAssertFalse(snapshot.topEvents.isEmpty)
        XCTAssertFalse(snapshot.retention.isEmpty)
    }

    func testFailingCohortsAndRealtimeLeaveThoseSectionsEmpty() async throws {
        executor.handler = { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains(":runRealtimeReport") || Self.body(request).contains("cohortSpec") { return (500, Self.failureJSON) }
            return Self.answer(request)
        }

        let snapshot = try await makeSUT().fetchDashboard(projectId: "demo")

        XCTAssertTrue(snapshot.retention.isEmpty)
        XCTAssertNil(snapshot.realtime)
        XCTAssertEqual(snapshot.activeUsers.currentDAU, 12)
        XCTAssertNotNil(snapshot.keyMetrics)
    }

    func testAPeriodWithoutDataHasNoKeyMetrics() async throws {
        executor.handler = { request in
            if Self.body(request).contains("keyEvents") {
                return (200, #"{"reports": [{"rowCount": 0}, {}, {}, {}, {}]}"#)
            }
            return Self.answer(request)
        }

        let snapshot = try await makeSUT().fetchDashboard(projectId: "demo")

        XCTAssertNil(snapshot.keyMetrics)
        XCTAssertTrue(snapshot.topEvents.isEmpty)
        XCTAssertTrue(snapshot.keyEvents.isEmpty)
    }

    func testMissingCurrencyFallsBackToUSDAndNoActiveUsersHasNoEngagementTime() throws {
        let data = Data(#"{"rows": [{"metricValues": [{"value": "3"}, {"value": "0"}, {"value": "0"}, {"value": "0"}]}]}"#.utf8)
        let report = try JSONDecoder().decode(RunReportResponse.self, from: data)

        let metrics = try XCTUnwrap(AnalyticsDashboardMapper.keyMetrics(report))
        XCTAssertEqual(metrics.newUsers, 3, "headers missing: request order")
        XCTAssertNil(metrics.averageEngagementTime)
        XCTAssertEqual(metrics.currencyCode, "USD")
    }

    // MARK: - Fatal failures

    func testTheCoreReportFailingFailsTheDashboard() async {
        executor.handler = { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains(":runReport") && !Self.body(request).contains("cohortSpec") {
                return (403, ScriptedFirebaseExecutor.serviceDisabledJSON)
            }
            return Self.answer(request)
        }

        do {
            _ = try await makeSUT().fetchDashboard(projectId: "demo")
            XCTFail("Expected the core report's error")
        } catch let error as APIProviderFirebase.Error {
            guard case .requestFailure(_, let response?, _) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(response.isServiceDisabled)
        } catch {
            XCTFail("Unexpected \(error)")
        }
    }

    func testNoLinkedPropertyThrowsAndRunsNoReport() async {
        executor.handler = { _ in (200, #"{"analyticsProperty": null}"#) }

        do {
            _ = try await makeSUT().fetchDashboard(projectId: "demo")
            XCTFail("Expected noPropertyLinked")
        } catch {
            XCTAssertEqual(error as? AnalyticsDashboardServiceError, .noPropertyLinked)
        }
        XCTAssertEqual(executor.requests.count, 1)
    }

    // MARK: - Cohort weeks

    func testCohortWeeksEndOnTheLastCompleteSaturday() {
        let weeks = AnalyticsDashboardService.cohortWeeks(endingBefore: Self.now).map(AnalyticsDashboardMapper.apiDay)
        XCTAssertEqual(weeks, ["2026-10-25", "2026-11-01", "2026-11-08", "2026-11-15", "2026-11-22", "2026-11-29"])

        // On a Saturday that week isn't complete yet.
        let saturday = Date(timeIntervalSince1970: 1_797_076_800) // 2026-12-12 12:00 UTC
        XCTAssertEqual(AnalyticsDashboardService.cohortWeeks(endingBefore: saturday).last.map(AnalyticsDashboardMapper.apiDay), "2026-11-29")
    }
}
