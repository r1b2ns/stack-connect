import Foundation
import APIProviderFirebase
import StackCore

// MARK: - Protocol

/// Loads the Firebase console's Analytics → Dashboard for a project, from the
/// GA4 property linked to it (Google Analytics Data API).
protocol AnalyticsDashboardServicing: Sendable {
    /// Throws for the property lookup and the core "active users" report
    /// (`AnalyticsDashboardServiceError`, `APIProviderFirebase.Error`, …);
    /// every other section that fails is left empty in the snapshot.
    func fetchDashboard(projectId: String) async throws -> AnalyticsDashboardSnapshot
}

/// The lighter request set of the Firebase Analytics widgets (Home and home
/// screen): only what they draw.
protocol AnalyticsWidgetSummaryFetching: Sendable {
    /// Throws like `fetchDashboard(projectId:)` for the property lookup and
    /// the core report; realtime and crash-free users that fail are `nil`.
    /// - Parameter includesVersionStability: also asks for the crash-free
    ///   users per version (Today's crash spike card), a heavier report the
    ///   caller throttles on its own (`FirebaseAnalyticsWidgetRefresher`).
    func fetchWidgetSummary(projectId: String, includesVersionStability: Bool) async throws -> AnalyticsWidgetSummary
}

extension AnalyticsWidgetSummaryFetching {
    /// Every report, the per-version one included.
    func fetchWidgetSummary(projectId: String) async throws -> AnalyticsWidgetSummary {
        try await fetchWidgetSummary(projectId: projectId, includesVersionStability: true)
    }
}

enum AnalyticsDashboardServiceError: Error, Equatable {
    /// The Firebase project has no Google Analytics property linked.
    case noPropertyLinked
}

// MARK: - Implementation

/// Requests, all in parallel once the property is known:
/// - `runReport` — active users per day (1, 7 and 28 days), the core report;
/// - `batchRunReports` A — key metrics, events, key events, countries, platforms;
/// - `batchRunReports` B — app versions, acquisition, crash-free users;
/// - `runReport` with a `cohortSpec` — weekly retention;
/// - `runRealtimeReport` — users in the last 30 minutes.
///
/// A batch fails as a whole, so its sections share their fate.
struct AnalyticsDashboardService: AnalyticsDashboardServicing, AnalyticsWidgetSummaryFetching {

    /// Days covered by the dashboard (the console's default).
    static let periodDays = 30
    static let topLimit = 10
    static let cohortWeeks = 6

    let provider: APIProviderFirebase
    var now: @Sendable () -> Date = { Date() }

    func fetchDashboard(projectId: String) async throws -> AnalyticsDashboardSnapshot {
        let (propertyId, propertyDisplayName) = try await linkedProperty(of: projectId)
        let api = FirebaseAPI.analyticsData(propertyId: propertyId)
        let cohorts = Self.cohortWeeks(endingBefore: now())

        async let core = fetchActiveUsers(api)
        async let batchA = fetchBatchA(api)
        async let batchB = fetchBatchB(api)
        async let retention = fetchRetention(api, cohorts: cohorts)
        async let realtime = fetchRealtime(api)

        var snapshot = AnalyticsDashboardSnapshot(propertyId: propertyId, propertyDisplayName: propertyDisplayName)
        // The core report decides success; the optional sections are awaited
        // anyway so no child task outlives the call.
        let coreResult = await core
        let (a, b, cohortRows, live) = await (batchA, batchB, retention, realtime)
        snapshot.activeUsers = try coreResult.get()
        if let a {
            snapshot.keyMetrics = a.keyMetrics
            snapshot.topEvents = a.topEvents
            snapshot.keyEvents = a.keyEvents
            snapshot.countries = a.countries
            snapshot.platforms = a.platforms
        }
        if let b {
            snapshot.appVersions = b.appVersions
            snapshot.acquisition = b.acquisition
            snapshot.crashFreeUsersRate = b.crashFreeUsersRate
        }
        snapshot.retention = cohortRows ?? []
        snapshot.realtime = live
        Log.print.info("[Analytics] Loaded dashboard for property \(propertyId, privacy: .public)")
        return snapshot
    }

    /// Requests, in parallel once the property is known: the core "active
    /// users" report, the realtime report, the crash-free users total and,
    /// when asked, the crash-free users per version
    /// (`AnalyticsVersionStabilityQuery`).
    func fetchWidgetSummary(projectId: String, includesVersionStability: Bool) async throws -> AnalyticsWidgetSummary {
        let (propertyId, _) = try await linkedProperty(of: projectId)
        let api = FirebaseAPI.analyticsData(propertyId: propertyId)

        async let core = fetchActiveUsers(api)
        async let realtime = fetchRealtime(api)
        async let crashFree = fetchCrashFreeUsersRate(api)
        async let byVersion = includesVersionStability ? fetchVersionStability(api) : nil

        let coreResult = await core
        let (live, rate, stability) = await (realtime, crashFree, byVersion)
        let summary = AnalyticsWidgetSummary(activeUsers: try coreResult.get(), realtime: live, crashFreeUsersRate: rate,
                                             versionStability: stability)
        Log.print.info("[Analytics] Loaded widget summary for property \(propertyId, privacy: .public)")
        return summary
    }

    // MARK: - Requests

    /// The GA4 property linked to the Firebase project (id, display name).
    private func linkedProperty(of projectId: String) async throws -> (id: String, displayName: String?) {
        let details = try await provider.request(FirebaseAPI.v1beta1.projects.id(projectId).analyticsDetails())
        guard let propertyId = details.analyticsProperty?.id, !propertyId.isEmpty else {
            throw AnalyticsDashboardServiceError.noPropertyLinked
        }
        return (propertyId, details.analyticsProperty?.displayName)
    }

    private func fetchCrashFreeUsersRate(_ api: AnalyticsDataProperty) async -> Double? {
        do {
            let report = try await provider.request(api.runReport(
                RunReportRequest(metrics: [.init(name: "crashFreeUsersRate")], dateRanges: periodRange)
            ))
            return AnalyticsDashboardMapper.total("crashFreeUsersRate", in: report)
        } catch {
            Log.print.error("[Analytics] Crash-free users failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func fetchVersionStability(_ api: AnalyticsDataProperty) async -> FirebaseVersionStability? {
        do {
            let report = try await provider.request(api.runReport(AnalyticsVersionStabilityQuery.request))
            return AnalyticsVersionStabilityMapper.stability(report, fetchedAt: now())
        } catch {
            Log.print.error("[Analytics] Crash-free users by version failed: \(error.localizedDescription)")
            return nil
        }
    }

    private var periodRange: [RunReportRequest.DateRange] {
        [.init(startDate: "\(Self.periodDays)daysAgo", endDate: "today")]
    }

    private func fetchActiveUsers(_ api: AnalyticsDataProperty) async -> Result<AnalyticsActiveUsers, Error> {
        do {
            let report = try await provider.request(api.runReport(
                RunReportRequest(
                    dimensions: [.init(name: "date")],
                    metrics: [.init(name: "activeUsers"), .init(name: "active7DayUsers"), .init(name: "active28DayUsers")],
                    dateRanges: periodRange,
                    orderBys: [.init(dimension: .init(dimensionName: "date"), desc: false)],
                    keepEmptyRows: true
                )
            ))
            return .success(AnalyticsDashboardMapper.activeUsers(report))
        } catch {
            return .failure(error)
        }
    }

    private struct BatchA: Sendable {
        var keyMetrics: AnalyticsKeyMetrics?
        var topEvents: [AnalyticsRankedItem]
        var keyEvents: [AnalyticsRankedItem]
        var countries: [AnalyticsRankedItem]
        var platforms: [AnalyticsRankedItem]
    }

    private func fetchBatchA(_ api: AnalyticsDataProperty) async -> BatchA? {
        let requests = [
            RunReportRequest(
                metrics: AnalyticsDashboardMapper.keyMetricNames.map { .init(name: $0) },
                dateRanges: periodRange
            ),
            ranked(dimensions: ["eventName"], metric: "eventCount"),
            ranked(dimensions: ["eventName"], metric: "keyEvents"),
            ranked(dimensions: ["country"], metric: "activeUsers"),
            ranked(dimensions: ["platform"], metric: "activeUsers")
        ]
        do {
            let reports = try await provider.request(api.batchRunReports(BatchRunReportsRequest(requests: requests))).reports ?? []
            return BatchA(
                keyMetrics: reports[safe: 0].flatMap(AnalyticsDashboardMapper.keyMetrics),
                topEvents: AnalyticsDashboardMapper.ranked(reports[safe: 1]),
                keyEvents: AnalyticsDashboardMapper.ranked(reports[safe: 2]).filter { $0.value > 0 },
                countries: AnalyticsDashboardMapper.ranked(reports[safe: 3]),
                platforms: AnalyticsDashboardMapper.ranked(reports[safe: 4])
            )
        } catch {
            Log.print.error("[Analytics] Dashboard batch A failed: \(error.localizedDescription)")
            return nil
        }
    }

    private struct BatchB: Sendable {
        var appVersions: [AnalyticsRankedItem]
        var acquisition: [AnalyticsRankedItem]
        var crashFreeUsersRate: Double?
    }

    private func fetchBatchB(_ api: AnalyticsDataProperty) async -> BatchB? {
        let requests = [
            ranked(dimensions: ["appVersion"], metric: "activeUsers"),
            ranked(dimensions: ["firstUserSource", "firstUserMedium"], metric: "newUsers"),
            RunReportRequest(metrics: [.init(name: "crashFreeUsersRate")], dateRanges: periodRange)
        ]
        do {
            let reports = try await provider.request(api.batchRunReports(BatchRunReportsRequest(requests: requests))).reports ?? []
            return BatchB(
                appVersions: AnalyticsDashboardMapper.ranked(reports[safe: 0]),
                acquisition: AnalyticsDashboardMapper.ranked(reports[safe: 1]),
                crashFreeUsersRate: reports[safe: 2].flatMap { AnalyticsDashboardMapper.total("crashFreeUsersRate", in: $0) }
            )
        } catch {
            Log.print.error("[Analytics] Dashboard batch B failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func fetchRetention(_ api: AnalyticsDataProperty, cohorts: [Date]) async -> [AnalyticsCohort]? {
        let request = RunReportRequest(
            dimensions: [.init(name: "cohort"), .init(name: "cohortNthWeek")],
            metrics: [.init(name: "cohortActiveUsers")],
            dateRanges: [],
            cohortSpec: Self.cohortSpec(weekStarts: cohorts)
        )
        do {
            let report = try await provider.request(api.runReport(request))
            return AnalyticsDashboardMapper.retention(report, weekStarts: cohorts, today: now())
        } catch {
            Log.print.error("[Analytics] Dashboard retention failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func fetchRealtime(_ api: AnalyticsDataProperty) async -> AnalyticsRealtime? {
        let request = RunRealtimeReportRequest(
            dimensions: [.init(name: "minutesAgo")],
            metrics: [.init(name: "activeUsers")],
            metricAggregations: ["TOTAL"]
        )
        do {
            let report = try await provider.request(api.runRealtimeReport(request))
            return AnalyticsDashboardMapper.realtime(report)
        } catch {
            Log.print.error("[Analytics] Dashboard realtime failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Top `topLimit` rows of `dimensions` by `metric`, descending.
    private func ranked(dimensions: [String], metric: String) -> RunReportRequest {
        RunReportRequest(
            dimensions: dimensions.map { .init(name: $0) },
            metrics: [.init(name: metric)],
            dateRanges: periodRange,
            orderBys: [.init(metric: .init(metricName: metric), desc: true)],
            limit: Self.topLimit
        )
    }

    // MARK: - Cohorts

    /// Calendar of the cohort weeks: Sunday-to-Saturday, in UTC.
    static var cohortCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        calendar.firstWeekday = 1
        return calendar
    }

    /// The first day (Sunday) of the last `cohortWeeks` complete weeks before
    /// `date`, oldest first.
    static func cohortWeeks(endingBefore date: Date) -> [Date] {
        let calendar = cohortCalendar
        let today = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: today) // Sunday = 1 … Saturday = 7
        let daysBack = weekday == 7 ? 7 : weekday
        guard let lastSaturday = calendar.date(byAdding: .day, value: -daysBack, to: today),
              let lastSunday = calendar.date(byAdding: .day, value: -6, to: lastSaturday) else { return [] }
        return (0..<cohortWeeks).reversed().compactMap { calendar.date(byAdding: .day, value: -7 * $0, to: lastSunday) }
    }

    static func cohortSpec(weekStarts: [Date]) -> RunReportRequest.CohortSpec {
        let calendar = cohortCalendar
        let cohorts = weekStarts.enumerated().map { index, start in
            let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
            return RunReportRequest.CohortSpec.Cohort(
                name: AnalyticsDashboardMapper.cohortName(index),
                dateRange: .init(startDate: AnalyticsDashboardMapper.apiDay(start), endDate: AnalyticsDashboardMapper.apiDay(end))
            )
        }
        return RunReportRequest.CohortSpec(
            cohorts: cohorts,
            cohortsRange: .init(granularity: "WEEKLY", startOffset: 0, endOffset: max(weekStarts.count - 1, 0)),
            cohortReportSettings: .init(accumulate: false)
        )
    }
}

// MARK: - Mapping

/// Turns Analytics Data API reports into the dashboard's sections.
enum AnalyticsDashboardMapper {

    static let keyMetricNames = ["newUsers", "userEngagementDuration", "activeUsers", "totalRevenue"]
    static let defaultCurrencyCode = "USD"

    static func cohortName(_ index: Int) -> String { "cohort_\(index)" }

    /// `yyyy-MM-dd`, the API's date format for explicit dates.
    static func apiDay(_ date: Date) -> String {
        dayFormatter("yyyy-MM-dd").string(from: date)
    }

    private static func dayFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = format
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }

    // MARK: Active users

    static func activeUsers(_ report: RunReportResponse) -> AnalyticsActiveUsers {
        let formatter = dayFormatter("yyyyMMdd")
        let days = (report.rows ?? []).compactMap { row -> (date: Date, values: [Int])? in
            guard let day = row.dimensionValues?.first?.value, let date = formatter.date(from: day) else { return nil }
            let values = (0..<3).map { int(row.metricValues?[safe: $0]?.value) }
            return (date, values)
        }
        var result = AnalyticsActiveUsers()
        result.points = days.flatMap { day in
            [
                ActiveUsersPoint(date: day.date, value: day.values[0], series: .dau),
                ActiveUsersPoint(date: day.date, value: day.values[1], series: .wau),
                ActiveUsersPoint(date: day.date, value: day.values[2], series: .mau)
            ]
        }
        if let latest = days.max(by: { $0.date < $1.date }) {
            result.currentDAU = latest.values[0]
            result.currentWAU = latest.values[1]
            result.currentMAU = latest.values[2]
        }
        return result
    }

    // MARK: Key metrics

    /// `nil` when the period has no data at all (no row).
    static func keyMetrics(_ report: RunReportResponse) -> AnalyticsKeyMetrics? {
        guard report.rows?.isEmpty == false else { return nil }
        let activeUsers = total("activeUsers", in: report) ?? 0
        let engagement = total("userEngagementDuration", in: report) ?? 0
        return AnalyticsKeyMetrics(
            newUsers: Int(total("newUsers", in: report) ?? 0),
            averageEngagementTime: activeUsers > 0 ? engagement / activeUsers : nil,
            totalRevenue: total("totalRevenue", in: report) ?? 0,
            currencyCode: report.metadata?.currencyCode.flatMap { $0.isEmpty ? nil : $0 } ?? defaultCurrencyCode
        )
    }

    /// The value of `metric` in the first row of a report without dimensions.
    static func total(_ metric: String, in report: RunReportResponse) -> Double? {
        guard let row = report.rows?.first else { return nil }
        let index = report.metricHeaders?.firstIndex { $0.name == metric } ?? keyMetricNames.firstIndex(of: metric) ?? 0
        return row.metricValues?[safe: index]?.value.flatMap(Double.init)
    }

    // MARK: Ranked lists

    /// One item per row (dimension values joined with " / "), by the first
    /// metric, highest first, at most `limit`.
    static func ranked(_ report: RunReportResponse?, limit: Int = AnalyticsDashboardService.topLimit) -> [AnalyticsRankedItem] {
        let items = (report?.rows ?? []).compactMap { row -> AnalyticsRankedItem? in
            let names = (row.dimensionValues ?? []).compactMap(\.value)
            guard !names.isEmpty else { return nil }
            return AnalyticsRankedItem(name: names.joined(separator: " / "), value: int(row.metricValues?.first?.value))
        }
        return Array(items.sorted { $0.value > $1.value }.prefix(limit))
    }

    // MARK: Retention

    /// One cohort per requested week (oldest first): `retention[n]` is the
    /// share of week 0's users active in week `n`; weeks still in the future
    /// on `today` are `nil`. Cohorts without users are dropped.
    static func retention(_ report: RunReportResponse, weekStarts: [Date], today: Date) -> [AnalyticsCohort] {
        var users: [String: [Int: Int]] = [:]
        for row in report.rows ?? [] {
            guard let cohort = row.dimensionValues?[safe: 0]?.value,
                  let week = row.dimensionValues?[safe: 1]?.value.flatMap({ Int($0) }) else { continue }
            users[cohort, default: [:]][week] = int(row.metricValues?.first?.value)
        }
        let calendar = AnalyticsDashboardService.cohortCalendar
        return weekStarts.enumerated().compactMap { index, start in
            let weeks = users[cohortName(index)] ?? [:]
            guard let size = weeks[0], size > 0 else { return nil }
            let retention: [Double?] = (0..<weekStarts.count).map { week in
                guard let weekStart = calendar.date(byAdding: .day, value: 7 * week, to: start), weekStart <= today else { return nil }
                return Double(weeks[week] ?? 0) / Double(size)
            }
            return AnalyticsCohort(weekStart: start, users: size, retention: retention)
        }
    }

    // MARK: Realtime

    /// Users per minute (0…29 minutes ago) and the distinct total; the total
    /// falls back to the busiest minute when the API sends no `totals`.
    static func realtime(_ report: RunRealtimeReportResponse) -> AnalyticsRealtime {
        var perMinute = Array(repeating: 0, count: 30)
        for row in report.rows ?? [] {
            guard let minute = row.dimensionValues?.first?.value.flatMap({ Int($0) }), perMinute.indices.contains(minute) else { continue }
            perMinute[minute] = int(row.metricValues?.first?.value)
        }
        let total = report.totals?.first?.metricValues?.first?.value.map { int($0) } ?? perMinute.max() ?? 0
        return AnalyticsRealtime(totalUsers: total, usersPerMinute: perMinute)
    }

    // MARK: Helpers

    /// Metric values come as strings, sometimes decimal ("12.0").
    private static func int(_ value: String?) -> Int {
        guard let value else { return 0 }
        return Int(value) ?? Int(Double(value) ?? 0)
    }
}
