import XCTest
import APIProviderFirebase
@testable import StackConnect

/// The widgets' lighter request set (`fetchWidgetSummary`): property lookup,
/// then the core report, realtime and crash-free users in parallel, nothing else.
final class AnalyticsWidgetSummaryServiceTests: XCTestCase {

    private static let detailsJSON = #"{"analyticsProperty": {"id": "123", "displayName": "Demo – GA4"}}"#
    private static let coreJSON = #"""
    {"rows": [
      {"dimensionValues": [{"value": "20261207"}], "metricValues": [{"value": "10"}, {"value": "30"}, {"value": "90"}]},
      {"dimensionValues": [{"value": "20261208"}], "metricValues": [{"value": "12"}, {"value": "31"}, {"value": "91"}]}
    ]}
    """#
    private static let crashFreeJSON = #"{"metricHeaders": [{"name": "crashFreeUsersRate"}], "rows": [{"metricValues": [{"value": "0.9934"}]}]}"#
    private static let realtimeJSON = #"""
    {"rows": [{"dimensionValues": [{"value": "00"}], "metricValues": [{"value": "4"}]}],
     "totals": [{"dimensionValues": [{"value": "RESERVED_TOTAL"}], "metricValues": [{"value": "8"}]}]}
    """#
    private static let failureJSON = #"{"error": {"code": 400, "status": "INVALID_ARGUMENT", "message": "bad"}}"#
    private static let byVersionJSON = #"""
    {"dimensionHeaders": [{"name": "appVersion"}, {"name": "platform"}, {"name": "dateRange"}],
     "metricHeaders": [{"name": "activeUsers"}, {"name": "crashFreeUsersRate"}],
     "rows": [{"dimensionValues": [{"value": "2.5.9"}, {"value": "iOS"}, {"value": "current"}],
               "metricValues": [{"value": "400"}, {"value": "0.96"}]}]}
    """#

    private static func body(_ request: URLRequest) -> String {
        request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private func makeSUT(
        details: (Int, String) = (200, detailsJSON),
        core: (Int, String) = (200, coreJSON),
        crashFree: (Int, String) = (200, crashFreeJSON),
        realtime: (Int, String) = (200, realtimeJSON),
        byVersion: (Int, String) = (200, byVersionJSON)
    ) -> (AnalyticsDashboardService, ScriptedFirebaseExecutor) {
        let executor = ScriptedFirebaseExecutor { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("analyticsDetails") { return details }
            if url.contains(":runRealtimeReport") { return realtime }
            if url.contains(":runReport") {
                let body = Self.body(request)
                if body.contains("appVersion") { return byVersion }
                return body.contains("crashFreeUsersRate") ? crashFree : core
            }
            return (404, "{}")
        }
        let provider = APIProviderFirebase(authenticator: FakeFirebaseAuthenticator(), requestExecutor: executor)
        return (AnalyticsDashboardService(provider: provider), executor)
    }

    func testTheSummaryHasActiveUsersRealtimeAndCrashFreeUsers() async throws {
        let (sut, _) = makeSUT()

        let summary = try await sut.fetchWidgetSummary(projectId: "demo")

        XCTAssertEqual(summary.activeUsers.currentDAU, 12)
        XCTAssertEqual(summary.activeUsers.currentWAU, 31)
        XCTAssertEqual(summary.activeUsers.currentMAU, 91)
        XCTAssertEqual(summary.realtime?.totalUsers, 8)
        XCTAssertEqual(try XCTUnwrap(summary.crashFreeUsersRate), 0.9934, accuracy: 0.00001)
        XCTAssertEqual(summary.versionStability?.current.map(\.appVersion), ["2.5.9"], "Crash-free users per version")
    }

    func testOnlyTheWidgetsRequestsAreSent() async throws {
        let (sut, executor) = makeSUT()

        _ = try await sut.fetchWidgetSummary(projectId: "demo")

        let urls = executor.requests.compactMap { $0.url?.absoluteString }
        XCTAssertEqual(urls.count, 5, "lookup, core, realtime, crash-free, crash-free by version")
        XCTAssertFalse(urls.contains { $0.contains(":batchRunReports") }, "no dashboard batch")
        XCTAssertFalse(executor.requests.contains { Self.body($0).contains("cohortSpec") }, "no retention")
        let paths = executor.requests.compactMap { $0.url?.path }
        XCTAssertEqual(paths.first, "/v1beta1/projects/demo/analyticsDetails")
        XCTAssertEqual(paths.filter { $0 == "/v1beta/properties/123:runReport" }.count, 3, "core + crash-free + by version")
        XCTAssertEqual(paths.filter { $0 == "/v1beta/properties/123:runRealtimeReport" }.count, 1)
    }

    func testTheVersionReportIsLeftOutWhenNotAsked() async throws {
        let (sut, executor) = makeSUT()

        let summary = try await sut.fetchWidgetSummary(projectId: "demo", includesVersionStability: false)

        XCTAssertNil(summary.versionStability)
        XCTAssertFalse(executor.requests.contains { Self.body($0).contains("appVersion") }, "no per-version report")
        XCTAssertEqual(executor.requests.count, 4, "lookup, core, realtime, crash-free")
    }

    func testFailingRealtimeAndCrashFreeLeaveThemEmpty() async throws {
        let (sut, _) = makeSUT(crashFree: (400, Self.failureJSON), realtime: (400, Self.failureJSON))

        let summary = try await sut.fetchWidgetSummary(projectId: "demo")

        XCTAssertNil(summary.realtime)
        XCTAssertNil(summary.crashFreeUsersRate)
        XCTAssertEqual(summary.activeUsers.currentDAU, 12)
    }

    func testAFailingVersionReportLeavesItEmpty() async throws {
        let (sut, _) = makeSUT(byVersion: (400, Self.failureJSON))

        let summary = try await sut.fetchWidgetSummary(projectId: "demo")

        XCTAssertNil(summary.versionStability)
        XCTAssertEqual(summary.activeUsers.currentDAU, 12)
    }

    func testTheCoreReportFailingFailsTheSummary() async {
        let (sut, _) = makeSUT(core: (400, Self.failureJSON))

        do {
            _ = try await sut.fetchWidgetSummary(projectId: "demo")
            XCTFail("Expected the core report's error")
        } catch {
            XCTAssertTrue(error is APIProviderFirebase.Error)
        }
    }

    func testNoLinkedPropertyThrows() async {
        let (sut, _) = makeSUT(details: (200, "{}"))

        do {
            _ = try await sut.fetchWidgetSummary(projectId: "demo")
            XCTFail("Expected noPropertyLinked")
        } catch {
            XCTAssertEqual(error as? AnalyticsDashboardServiceError, .noPropertyLinked)
        }
    }
}
