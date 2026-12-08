import Foundation
import APIProviderFirebase
import StackCore

/// The GA4 query behind Today's crash spike card (plan `today.md` §5, phase
/// 5): crash-free users and active users by app version and platform, over
/// the last `FirebaseVersionStability.windowDays` days and the same span
/// before, in one `runReport` (two named date ranges).
///
/// `crashFreeUsersRate` is compatible with `appVersion` and `platform`
/// (GA4's Crashlytics-backed dimensions); a property that refuses the query
/// answers 400 and keeps the stored rows.
enum AnalyticsVersionStabilityQuery {

    static let currentRange = "current"
    static let previousRange = "previous"
    /// Versions × platforms read at most.
    static let rowLimit = 100

    static var request: RunReportRequest {
        let days = FirebaseVersionStability.windowDays
        return RunReportRequest(
            dimensions: [.init(name: "appVersion"), .init(name: "platform")],
            metrics: [.init(name: "activeUsers"), .init(name: "crashFreeUsersRate")],
            dateRanges: [
                .init(startDate: "\(days - 1)daysAgo", endDate: "today", name: currentRange),
                .init(startDate: "\(2 * days - 1)daysAgo", endDate: "\(days)daysAgo", name: previousRange)
            ],
            orderBys: [.init(metric: .init(metricName: "activeUsers"), desc: true)],
            limit: rowLimit
        )
    }
}

/// Maps the query's answer. A row's window is its `dateRange` dimension
/// (the range's name, or GA4's `date_range_0` / `date_range_1` when unnamed);
/// without it every row is current.
enum AnalyticsVersionStabilityMapper {

    static func stability(_ report: RunReportResponse, fetchedAt: Date) -> FirebaseVersionStability {
        let dimensions = (report.dimensionHeaders ?? []).map { $0.name ?? "" }
        let metrics = (report.metricHeaders ?? []).map { $0.name ?? "" }
        guard let versionIndex = dimensions.firstIndex(of: "appVersion"),
              let usersIndex = metrics.firstIndex(of: "activeUsers") else {
            return FirebaseVersionStability(fetchedAt: fetchedAt, current: [], previous: [])
        }
        let platformIndex = dimensions.firstIndex(of: "platform")
        let rangeIndex = dimensions.firstIndex(of: "dateRange")
        let rateIndex = metrics.firstIndex(of: "crashFreeUsersRate")
        var current: [FirebaseVersionStabilityRow] = []
        var previous: [FirebaseVersionStabilityRow] = []
        for row in report.rows ?? [] {
            let dimensionValues = (row.dimensionValues ?? []).map { $0.value ?? "" }
            let metricValues = (row.metricValues ?? []).map { $0.value ?? "" }
            guard versionIndex < dimensionValues.count, usersIndex < metricValues.count,
                  let users = Double(metricValues[usersIndex]) else { continue }
            let entry = FirebaseVersionStabilityRow(
                appVersion: dimensionValues[versionIndex],
                platform: platformIndex.flatMap { $0 < dimensionValues.count ? dimensionValues[$0] : nil } ?? "",
                activeUsers: Int(users.rounded()),
                crashFreeRate: rateIndex.flatMap { $0 < metricValues.count ? Double(metricValues[$0]) : nil }
            )
            let range = rangeIndex.flatMap { $0 < dimensionValues.count ? dimensionValues[$0] : nil }
            if isPrevious(range) {
                previous.append(entry)
            } else {
                current.append(entry)
            }
        }
        return FirebaseVersionStability(fetchedAt: fetchedAt, current: current, previous: previous)
    }

    private static func isPrevious(_ range: String?) -> Bool {
        range == AnalyticsVersionStabilityQuery.previousRange || range == "date_range_1"
    }
}
