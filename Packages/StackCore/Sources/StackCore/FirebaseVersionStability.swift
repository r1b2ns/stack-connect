import Foundation

/// Crash-free users per app version and platform of one Firebase project
/// (GA4 `runReport`: `crashFreeUsersRate` and `activeUsers` by `appVersion`
/// and `platform`), for the last `windowDays` days and the `windowDays`
/// before, so the app can tell a version that crashes more than the one
/// before it (Today's crash spike card). Written by the app with the
/// project's other numbers; the widget extension ignores it.
public struct FirebaseVersionStability: Codable, Hashable, Sendable {
    /// Days of each window.
    public static let windowDays = 7

    public var fetchedAt: Date
    /// The last `windowDays` days (today included).
    public var current: [FirebaseVersionStabilityRow]
    /// The `windowDays` days before.
    public var previous: [FirebaseVersionStabilityRow]

    public init(fetchedAt: Date, current: [FirebaseVersionStabilityRow], previous: [FirebaseVersionStabilityRow]) {
        self.fetchedAt = fetchedAt
        self.current = current
        self.previous = previous
    }

    /// The first day of the current window.
    public var windowStart: Date {
        fetchedAt.addingTimeInterval(-Double(Self.windowDays) * 86_400)
    }
}

/// One app version on one platform over a window.
public struct FirebaseVersionStabilityRow: Codable, Hashable, Sendable {
    /// "2.5.9", as the app reports it.
    public var appVersion: String
    /// GA4's platform: "iOS", "Android" or "web".
    public var platform: String
    public var activeUsers: Int
    /// Crash-free users, ratio 0…1; `nil` when GA4 gave none.
    public var crashFreeRate: Double?

    public init(appVersion: String, platform: String, activeUsers: Int, crashFreeRate: Double?) {
        self.appVersion = appVersion
        self.platform = platform
        self.activeUsers = activeUsers
        self.crashFreeRate = crashFreeRate
    }

    /// The share of users who crashed (1 − crash-free), `nil` without a rate.
    public var crashRate: Double? {
        crashFreeRate.map { max(0, min(1, 1 - $0)) }
    }
}
