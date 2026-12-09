import Foundation
import StackCore

/// A version that crashes clearly more than its baseline (Today's crash
/// spike card).
struct CrashSpike: Hashable, Sendable {
    let appVersion: String
    /// GA4's platform: "iOS", "Android", "web".
    let platform: String
    /// The version's users over the current window.
    let users: Int
    /// Crash-free users of the version, ratio 0…1.
    let crashFreeRate: Double
    /// Crash-free users of what it is compared with, ratio 0…1.
    let baselineCrashFreeRate: Double
    /// The previous version it is compared with; `nil` when compared with
    /// the platform's other versions together.
    let baselineVersion: String?

    var crashRate: Double { max(0, 1 - crashFreeRate) }
    var baselineCrashRate: Double { max(0, 1 - baselineCrashFreeRate) }

    /// How many times more users crash ("3×"); `nil` when the baseline had
    /// no crash at all.
    var ratio: Double? {
        baselineCrashRate > 0 ? crashRate / baselineCrashRate : nil
    }

    /// Users who crashed on the version (users × crash rate).
    var affectedUsers: Int {
        Int((Double(users) * crashRate).rounded())
    }
}

/// Finds the crash spikes of a Firebase project's version stability. Pure.
///
/// For each version with at least `minimumUsers` users over the current
/// window, on each platform, the baseline is, in order:
/// 1. the previous version (the newest older one) of the same platform over
///    the same window, when it has `minimumUsers` users;
/// 2. else that previous version over the window before (a version that
///    replaced it completely);
/// 3. else the platform's other versions together over the current window,
///    when they add up to `minimumUsers` users;
/// 4. else no baseline: no spike (too little to tell).
///
/// A spike is a crash rate (1 − crash-free users) at least
/// `minimumRatio` times the baseline's **and** at least `minimumDrop` higher
/// (1 point of crash-free users): 99.9 % → 99.7 % is 3× but no spike; 99.5 %
/// → 98.0 % is a spike.
enum CrashSpikeDetector {

    static let minimumUsers = 50
    static let minimumRatio = 2.0
    static let minimumDrop = 0.01

    static func spikes(in stability: FirebaseVersionStability) -> [CrashSpike] {
        let platforms = Set(stability.current.map(\.platform))
        return platforms.sorted().flatMap { platform -> [CrashSpike] in
            let current = rows(stability.current, platform: platform)
            let previous = rows(stability.previous, platform: platform)
            return current
                .filter { $0.activeUsers >= minimumUsers }
                .compactMap { row -> CrashSpike? in
                    guard let crashFree = row.crashFreeRate,
                          let baseline = baseline(for: row, current: current, previous: previous) else { return nil }
                    let crashRate = 1 - crashFree
                    let baselineRate = 1 - baseline.rate
                    guard crashRate >= baselineRate * minimumRatio, crashRate - baselineRate >= minimumDrop else { return nil }
                    return CrashSpike(appVersion: row.appVersion, platform: platform, users: row.activeUsers,
                                      crashFreeRate: crashFree, baselineCrashFreeRate: baseline.rate,
                                      baselineVersion: baseline.version)
                }
        }
        .sorted { ($0.affectedUsers, $1.appVersion) > ($1.affectedUsers, $0.appVersion) }
    }

    /// A platform's rows with a version and a rate, one per version (the
    /// most used when GA4 split one).
    private static func rows(_ rows: [FirebaseVersionStabilityRow], platform: String) -> [FirebaseVersionStabilityRow] {
        var byVersion: [String: FirebaseVersionStabilityRow] = [:]
        for row in rows where row.platform == platform && row.crashFreeRate != nil && isVersion(row.appVersion) {
            if let existing = byVersion[row.appVersion], existing.activeUsers >= row.activeUsers { continue }
            byVersion[row.appVersion] = row
        }
        return Array(byVersion.values)
    }

    /// GA4 writes "(not set)" for events without a version.
    private static func isVersion(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !trimmed.hasPrefix("(")
    }

    private static func baseline(
        for row: FirebaseVersionStabilityRow,
        current: [FirebaseVersionStabilityRow],
        previous: [FirebaseVersionStabilityRow]
    ) -> (rate: Double, version: String?)? {
        if let older = previousVersion(of: row.appVersion, in: current), let rate = older.crashFreeRate {
            return (rate, older.appVersion)
        }
        if let older = previousVersion(of: row.appVersion, in: previous), let rate = older.crashFreeRate {
            return (rate, older.appVersion)
        }
        let others = current.filter { $0.appVersion != row.appVersion }
        let users = others.reduce(0) { $0 + $1.activeUsers }
        guard users >= minimumUsers else { return nil }
        let crashed = others.reduce(0.0) { $0 + Double($1.activeUsers) * (1 - ($1.crashFreeRate ?? 1)) }
        return (1 - crashed / Double(users), nil)
    }

    /// The newest version older than `version` with `minimumUsers` users.
    private static func previousVersion(of version: String, in rows: [FirebaseVersionStabilityRow]) -> FirebaseVersionStabilityRow? {
        rows
            .filter { $0.activeUsers >= minimumUsers && ProjectVersionString.compare($0.appVersion, version) == .orderedAscending }
            .max { ProjectVersionString.compare($0.appVersion, $1.appVersion) == .orderedAscending }
    }
}
