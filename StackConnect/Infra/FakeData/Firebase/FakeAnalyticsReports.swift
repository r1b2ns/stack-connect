#if DEBUG
import Foundation

/// Google Analytics Data API answers for fake data mode, built from the
/// request body: the dimensions and metrics asked for, `orderBys`, `limit`,
/// a `cohortSpec` and realtime minutes. Values are deterministic per project
/// (`FakeRandom`) and scale with the project's `dailyUsers`.
enum FakeAnalyticsReports {

    // MARK: - Entry points

    /// One `runReport` answer (also one entry of `batchRunReports`).
    static func report(for request: [String: Any], project: FakeFirebaseCatalog.Project, clock: FakeClock) -> [String: Any] {
        let dimensions = names(request["dimensions"])
        let metrics = names(request["metrics"])
        if let cohortSpec = request["cohortSpec"] as? [String: Any] {
            return cohortReport(cohortSpec, project: project, clock: clock)
        }
        // The daily active users series (dashboard chart, Growth metrics):
        // also the answer to an empty body, as before.
        if dimensions == ["date"] || (dimensions.isEmpty && metrics.isEmpty) {
            return dateReport(project: project, clock: clock)
        }
        if dimensions.isEmpty {
            return totalsReport(metrics: metrics, project: project)
        }
        // Crash-free users by version (Today's crash spike card).
        if dimensions == ["appVersion", "platform"] {
            return FakeTodaySignalsCatalog.versionStabilityReport(request, projectId: project.projectId)
        }
        return rankedReport(request, dimensions: dimensions, metrics: metrics, project: project)
    }

    /// One `runRealtimeReport` answer: users per `minutesAgo` (00…29), with
    /// `totals` when `metricAggregations` asks for them.
    static func realtime(for request: [String: Any], project: FakeFirebaseCatalog.Project) -> [String: Any] {
        var random = FakeRandom(seed: project.projectId + "|realtime")
        let perMinute = Double(project.dailyUsers) * 0.011
        let rows: [[String: Any]] = (0..<30).map { minute in
            // A gentle wave so the bar chart isn't flat.
            let wave = 1 + 0.25 * sin(Double(minute) / 4)
            let users = max(Int(perMinute * wave * (0.8 + random.unit() * 0.4)), 1)
            return row([String(format: "%02d", minute)], [String(users)])
        }
        var response: [String: Any] = [
            "dimensionHeaders": [["name": "minutesAgo"]],
            "metricHeaders": [["name": "activeUsers", "type": "TYPE_INTEGER"]],
            "rows": rows,
            "rowCount": rows.count
        ]
        if (request["metricAggregations"] as? [String])?.contains("TOTAL") == true {
            // Distinct users over the half hour: fewer than the sum of the minutes.
            let total = Int(perMinute * 30 * 0.55)
            response["totals"] = [row(["RESERVED_TOTAL"], [String(total)])]
        }
        return response
    }

    // MARK: - Reports

    /// Active users per day for the last 31 days (1, 7 and 28-day windows).
    private static func dateReport(project: FakeFirebaseCatalog.Project, clock: FakeClock) -> [String: Any] {
        var random = FakeRandom(seed: project.projectId)
        let formatter = dayFormatter("yyyyMMdd")
        let rows: [[String: Any]] = (0...30).reversed().map { daysAgo in
            let date = clock.date(daysAgo: Double(daysAgo))
            let weekday = Calendar(identifier: .gregorian).component(.weekday, from: date)
            let weekend = weekday == 1 || weekday == 7
            let growth = 1 + Double(30 - daysAgo) * 0.004
            let noise = 0.94 + random.unit() * 0.12
            let dau = Int(Double(project.dailyUsers) * growth * noise * (weekend ? 1.18 : 1))
            let wau = Int(Double(project.dailyUsers) * growth * 3.4)
            let mau = Int(Double(project.dailyUsers) * growth * 7.9)
            return row([formatter.string(from: date)], [String(dau), String(wau), String(mau)])
        }
        return [
            "dimensionHeaders": [["name": "date"]],
            "metricHeaders": [["name": "activeUsers", "type": "TYPE_INTEGER"],
                              ["name": "active7DayUsers", "type": "TYPE_INTEGER"],
                              ["name": "active28DayUsers", "type": "TYPE_INTEGER"]],
            "rows": rows,
            "rowCount": rows.count
        ]
    }

    /// One row with the period's value of every metric.
    private static func totalsReport(metrics: [String], project: FakeFirebaseCatalog.Project) -> [String: Any] {
        var random = FakeRandom(seed: project.projectId + "|totals")
        let values = metrics.map { format(total($0, project: project, random: &random), metric: $0) }
        return response(dimensions: [], metrics: metrics, rows: [row([], values)], project: project)
    }

    /// One row per known value of the dimensions, ordered and limited as asked.
    private static func rankedReport(
        _ request: [String: Any],
        dimensions: [String],
        metrics: [String],
        project: FakeFirebaseCatalog.Project
    ) -> [String: Any] {
        var random = FakeRandom(seed: ([project.projectId] + dimensions + metrics).joined(separator: "|"))
        let totals = metrics.map { total($0, project: project, random: &random) }
        var rows: [(names: [String], values: [Double])] = catalog(for: dimensions).compactMap { entry in
            let values = metrics.enumerated().map { index, metric -> Double in
                if metric == "keyEvents" && !entry.isKeyEvent { return 0 }
                return totals[index] * entry.weight * (0.9 + random.unit() * 0.2)
            }
            return (entry.names, values)
        }
        if let orderBy = (request["orderBys"] as? [[String: Any]])?.first,
           let metric = (orderBy["metric"] as? [String: Any])?["metricName"] as? String,
           let index = metrics.firstIndex(of: metric) {
            let descending = orderBy["desc"] as? Bool ?? false
            rows.sort { descending ? $0.values[index] > $1.values[index] : $0.values[index] < $1.values[index] }
        }
        let limit = (request["limit"] as? Int) ?? Int(request["limit"] as? String ?? "") ?? rows.count
        let encoded = rows.prefix(limit).map { entry in
            row(entry.names, zip(metrics, entry.values).map { format($1, metric: $0) })
        }
        return response(dimensions: dimensions, metrics: metrics, rows: encoded, project: project)
    }

    /// Weekly cohorts (dimensions `cohort`, `cohortNthWeek`): each cohort's
    /// active users per week since its first, for the weeks already started.
    private static func cohortReport(_ spec: [String: Any], project: FakeFirebaseCatalog.Project, clock: FakeClock) -> [String: Any] {
        var random = FakeRandom(seed: project.projectId + "|cohorts")
        let cohorts = spec["cohorts"] as? [[String: Any]] ?? []
        let endOffset = (spec["cohortsRange"] as? [String: Any])?["endOffset"] as? Int ?? 5
        let curve = [1, 0.24, 0.16, 0.13, 0.11, 0.1, 0.09, 0.085]
        let formatter = dayFormatter("yyyy-MM-dd")
        var rows: [[String: Any]] = []
        for cohort in cohorts {
            guard let name = cohort["name"] as? String,
                  let startText = (cohort["dateRange"] as? [String: Any])?["startDate"] as? String,
                  let start = formatter.date(from: startText) else { continue }
            let size = Double(project.dailyUsers) * 0.37 * (0.85 + random.unit() * 0.3)
            for week in 0...max(endOffset, 0) {
                guard start.addingTimeInterval(Double(week) * 7 * 86_400) <= clock.now else { break }
                let share = curve[min(week, curve.count - 1)] * (week == 0 ? 1 : 0.85 + random.unit() * 0.3)
                rows.append(row([name, String(format: "%04d", week)], [String(Int(size * share))]))
            }
        }
        return [
            "dimensionHeaders": [["name": "cohort"], ["name": "cohortNthWeek"]],
            "metricHeaders": [["name": "cohortActiveUsers", "type": "TYPE_INTEGER"]],
            "rows": rows,
            "rowCount": rows.count
        ]
    }

    // MARK: - Values

    /// The 30-day value of `metric` for the whole property.
    private static func total(_ metric: String, project: FakeFirebaseCatalog.Project, random: inout FakeRandom) -> Double {
        let users = Double(project.dailyUsers)
        let noise = 0.95 + random.unit() * 0.1
        switch metric {
        case "activeUsers", "totalUsers": return users * 7.9 * noise
        case "newUsers": return users * 1.6 * noise
        case "userEngagementDuration": return users * 7.9 * (170 + random.unit() * 80)
        case "totalRevenue": return users * 0.42 * noise
        case "crashFreeUsersRate": return 0.985 + random.unit() * 0.013
        case "eventCount": return users * 7.9 * 46 * noise
        case "keyEvents": return users * 7.9 * 46 * noise
        case "sessions": return users * 30 * 1.7 * noise
        default: return users * noise
        }
    }

    /// The API's string encoding for the metric's type.
    private static func format(_ value: Double, metric: String) -> String {
        switch metricType(metric) {
        case "TYPE_CURRENCY": return String(format: "%.2f", value)
        case "TYPE_FLOAT": return String(format: "%.4f", value)
        default: return String(Int(value.rounded()))
        }
    }

    private static func metricType(_ metric: String) -> String {
        switch metric {
        case "totalRevenue": return "TYPE_CURRENCY"
        case "userEngagementDuration": return "TYPE_SECONDS"
        case "crashFreeUsersRate": return "TYPE_FLOAT"
        default: return "TYPE_INTEGER"
        }
    }

    // MARK: - Dimension values

    private struct Entry {
        let names: [String]
        let weight: Double
        var isKeyEvent = false
    }

    private static func catalog(for dimensions: [String]) -> [Entry] {
        switch dimensions {
        case ["eventName"]:
            return events.map { Entry(names: [$0.name], weight: $0.weight, isKeyEvent: $0.isKey) }
        case ["country"]:
            return weighted(countries)
        case ["platform"]:
            return weighted([("iOS", 0.52), ("Android", 0.41), ("web", 0.07)])
        case ["appVersion"]:
            return weighted([("3.8.2", 0.44), ("3.8.1", 0.19), ("3.8.0", 0.11), ("3.7.4", 0.07), ("3.7.3", 0.05), ("3.6.0", 0.04),
                             ("3.5.2", 0.03), ("3.4.1", 0.02), ("3.9.0", 0.015), ("3.2.0", 0.012), ("2.9.8", 0.008)])
        case ["firstUserSource", "firstUserMedium"]:
            return acquisition.map { Entry(names: [$0.source, $0.medium], weight: $0.weight) }
        default:
            return (1...5).map { index in Entry(names: dimensions.map { "\($0) \(index)" }, weight: 0.3 / Double(index)) }
        }
    }

    private static func weighted(_ values: [(String, Double)]) -> [Entry] {
        values.map { Entry(names: [$0.0], weight: $0.1) }
    }

    /// Share of all events; key events are the property's conversions.
    private static let events: [(name: String, weight: Double, isKey: Bool)] = [
        ("screen_view", 0.31, false), ("user_engagement", 0.24, false), ("session_start", 0.12, false),
        ("notification_receive", 0.08, false), ("select_content", 0.05, false), ("search", 0.04, false),
        ("login", 0.03, false), ("notification_open", 0.03, false), ("first_open", 0.02, true),
        ("app_update", 0.015, false), ("tutorial_complete", 0.012, true), ("add_to_cart", 0.01, false),
        ("sign_up", 0.009, true), ("purchase", 0.004, true), ("app_remove", 0.003, false),
        ("in_app_purchase", 0.002, true)
    ]

    private static let countries: [(String, Double)] = [
        ("United States", 0.34), ("Brazil", 0.11), ("Germany", 0.08), ("United Kingdom", 0.07), ("India", 0.06),
        ("France", 0.05), ("Canada", 0.045), ("Japan", 0.04), ("Mexico", 0.035), ("Spain", 0.03),
        ("Australia", 0.025), ("Italy", 0.02)
    ]

    private static let acquisition: [(source: String, medium: String, weight: Double)] = [
        ("(direct)", "(none)", 0.38), ("google", "organic", 0.17), ("apps.apple.com", "referral", 0.14),
        ("google-play", "organic", 0.11), ("newsletter", "email", 0.06), ("facebook", "cpc", 0.05),
        ("twitter.com", "referral", 0.03), ("bing", "organic", 0.02), ("producthunt.com", "referral", 0.02),
        ("reddit.com", "referral", 0.015), ("(not set)", "(not set)", 0.01)
    ]

    // MARK: - JSON

    private static func response(dimensions: [String], metrics: [String], rows: [[String: Any]], project: FakeFirebaseCatalog.Project) -> [String: Any] {
        let europe = project.locationId.hasPrefix("europe")
        return [
            "dimensionHeaders": dimensions.map { ["name": $0] },
            "metricHeaders": metrics.map { ["name": $0, "type": metricType($0)] },
            "rows": rows,
            "rowCount": rows.count,
            "metadata": ["currencyCode": europe ? "EUR" : "USD", "timeZone": europe ? "Europe/Berlin" : "America/Los_Angeles"]
        ]
    }

    private static func row(_ dimensions: [String], _ metrics: [String]) -> [String: Any] {
        [
            "dimensionValues": dimensions.map { ["value": $0] },
            "metricValues": metrics.map { ["value": $0] }
        ]
    }

    private static func names(_ value: Any?) -> [String] {
        (value as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
    }

    private static func dayFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = format
        return formatter
    }
}
#endif
