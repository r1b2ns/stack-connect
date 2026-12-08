import Foundation
import StackCore

// MARK: - Active users

enum ActiveUsersSeries: String, CaseIterable, Identifiable, Sendable {
    case dau = "Daily"
    case wau = "7-day"
    case mau = "28-day"

    var id: String { rawValue }
}

struct ActiveUsersPoint: Identifiable, Equatable, Sendable {
    let id = UUID()
    let date: Date
    let value: Int
    let series: ActiveUsersSeries

    static func == (lhs: ActiveUsersPoint, rhs: ActiveUsersPoint) -> Bool {
        lhs.date == rhs.date && lhs.value == rhs.value && lhs.series == rhs.series
    }
}

/// The "User activity over time" card: one point per day and series, and the
/// latest value of each series.
struct AnalyticsActiveUsers: Equatable, Sendable {
    var points: [ActiveUsersPoint] = []
    var currentDAU = 0
    var currentWAU = 0
    var currentMAU = 0
}

// MARK: - Sections

/// The headline numbers of the period (Firebase console's top row).
struct AnalyticsKeyMetrics: Equatable, Sendable {
    var newUsers: Int
    /// `userEngagementDuration ÷ activeUsers`; `nil` without active users.
    var averageEngagementTime: TimeInterval?
    var totalRevenue: Double
    /// ISO 4217 code of the property's currency.
    var currencyCode: String
}

/// One row of a ranked list ("Events by count", "Users by country", …).
struct AnalyticsRankedItem: Identifiable, Equatable, Sendable {
    var id: String { name }
    let name: String
    let value: Int
}

/// One weekly cohort of the retention grid: users who first opened the app
/// that week, and the share of them active in each following week.
struct AnalyticsCohort: Identifiable, Equatable, Sendable {
    var id: Date { weekStart }
    let weekStart: Date
    /// Active users in week 0 (the cohort size).
    let users: Int
    /// Index = weeks since the first one (0 is always 1 when `users > 0`);
    /// `nil` for weeks that haven't happened yet.
    let retention: [Double?]
}

/// Users active in the last 30 minutes.
struct AnalyticsRealtime: Equatable, Sendable {
    /// Distinct users over the 30 minutes (not the sum of the minutes).
    let totalUsers: Int
    /// Index = minutes ago (0…29), oldest last.
    let usersPerMinute: [Int]
}

// MARK: - Snapshot

/// Everything the Analytics dashboard shows. Each section is independent: a
/// section whose query failed is `nil` / empty, the rest still load.
struct AnalyticsDashboardSnapshot: Equatable, Sendable {
    var propertyId: String
    var propertyDisplayName: String?
    var activeUsers = AnalyticsActiveUsers()
    var keyMetrics: AnalyticsKeyMetrics?
    /// Ratio 0…1.
    var crashFreeUsersRate: Double?
    var topEvents: [AnalyticsRankedItem] = []
    var keyEvents: [AnalyticsRankedItem] = []
    var retention: [AnalyticsCohort] = []
    var countries: [AnalyticsRankedItem] = []
    var platforms: [AnalyticsRankedItem] = []
    var appVersions: [AnalyticsRankedItem] = []
    /// "source / medium" of the users' first visit, by new users.
    var acquisition: [AnalyticsRankedItem] = []
    var realtime: AnalyticsRealtime?
}

// MARK: - Widgets

/// What the Firebase Analytics widgets show: users in the last 30 minutes,
/// active users and crash-free users.
struct AnalyticsWidgetSummary: Equatable, Sendable {
    var activeUsers: AnalyticsActiveUsers
    var realtime: AnalyticsRealtime?
    /// Ratio 0…1; `nil` = no data.
    var crashFreeUsersRate: Double?
    /// Crash-free users per version (Today's crash spike card); `nil` when
    /// not asked or the report failed.
    var versionStability: FirebaseVersionStability? = nil
}

extension AnalyticsDashboardSnapshot {
    /// The widgets' part of a loaded dashboard (no extra request).
    var widgetSummary: AnalyticsWidgetSummary {
        AnalyticsWidgetSummary(activeUsers: activeUsers, realtime: realtime, crashFreeUsersRate: crashFreeUsersRate)
    }
}
