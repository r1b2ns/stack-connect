import Foundation

/// What the Firebase Analytics widgets draw (Realtime users, Active users,
/// Stability), on the Home and on the home screen: one entry per Firebase
/// project the user can pin, with the last numbers the app fetched for it.
///
/// The app writes it (`FirebaseAnalyticsWidgetRefresher`): the project list
/// from what it has stored (no network), the numbers when the Analytics
/// dashboard loads a project and, throttled, on Home load for the pinned
/// projects. The extension only reads it: it never reaches the Keychain nor
/// the network, so the numbers can be stale; each widget shows their time.
public struct FirebaseAnalyticsWidgetSnapshot: Codable, Equatable, Sendable {
    /// Bumped when the format changes incompatibly; an older file is ignored.
    public static let currentVersion = 1

    public var version: Int
    public var generatedAt: Date
    /// Firebase accounts stored in the app when the snapshot was written;
    /// `nil` when unknown (they couldn't be read).
    public var firebaseAccountCount: Int?
    /// Every project a widget can pin, sorted by name.
    public var projects: [FirebaseAnalyticsWidgetProject]

    public init(generatedAt: Date, firebaseAccountCount: Int?, projects: [FirebaseAnalyticsWidgetProject]) {
        self.version = Self.currentVersion
        self.generatedAt = generatedAt
        self.firebaseAccountCount = firebaseAccountCount
        self.projects = projects
    }

    public static let empty = FirebaseAnalyticsWidgetSnapshot(generatedAt: .distantPast, firebaseAccountCount: nil, projects: [])

    /// The app had no Firebase account when it wrote this snapshot. Unknown
    /// (`nil`) is not "no account".
    public var hasNoFirebaseAccount: Bool { firebaseAccountCount == 0 }

    public func project(id: String) -> FirebaseAnalyticsWidgetProject? {
        projects.first { $0.id == id }
    }

    public func project(accountId: String, projectId: String) -> FirebaseAnalyticsWidgetProject? {
        project(id: FirebaseAnalyticsWidgetProject.id(accountId: accountId, projectId: projectId))
    }
}

/// One Firebase project of a stored account.
public struct FirebaseAnalyticsWidgetProject: Codable, Hashable, Sendable, Identifiable {
    public var accountId: String
    /// The Firebase project id (`my-app-1a2b3`).
    public var projectId: String
    public var displayName: String
    /// The account's name, to tell two accounts' projects apart in pickers.
    public var accountName: String?
    /// `stackconnect://analytics/{accountId}/{projectId}`, built by the app.
    public var deepLink: String?
    /// The last numbers fetched; `nil` until the app fetched them once.
    public var metrics: FirebaseAnalyticsWidgetMetrics?
    /// The account's Google sign-in hasn't granted Analytics, or expired: the
    /// app couldn't refresh the numbers in the background. `nil` = no.
    public var needsAccess: Bool?
    /// Crash-free users per version (Today's crash spike card); `nil` until
    /// fetched once, and in files written before it existed. Only the app
    /// reads it.
    public var versionStability: FirebaseVersionStability?

    /// Stable across launches: the widget configuration stores it.
    public var id: String { Self.id(accountId: accountId, projectId: projectId) }

    public static func id(accountId: String, projectId: String) -> String {
        "\(accountId)|\(projectId)"
    }

    public init(
        accountId: String,
        projectId: String,
        displayName: String,
        accountName: String? = nil,
        deepLink: String? = nil,
        metrics: FirebaseAnalyticsWidgetMetrics? = nil,
        needsAccess: Bool? = nil,
        versionStability: FirebaseVersionStability? = nil
    ) {
        self.accountId = accountId
        self.projectId = projectId
        self.displayName = displayName
        self.accountName = accountName
        self.deepLink = deepLink
        self.metrics = metrics
        self.needsAccess = needsAccess
        self.versionStability = versionStability
    }
}

/// The numbers of one project at `updatedAt`. Every section is optional: a
/// report that failed leaves its own section empty.
public struct FirebaseAnalyticsWidgetMetrics: Codable, Hashable, Sendable {
    /// Minutes in the realtime window (the Firebase console's).
    public static let realtimeMinutes = 30
    /// Days of the active users sparkline.
    public static let seriesDays = 30

    public var updatedAt: Date
    /// Distinct users in the last 30 minutes.
    public var realtimeTotal: Int?
    /// Users per minute, oldest first (29 minutes ago … now). Empty without
    /// realtime data.
    public var realtimePerMinute: [Int]
    /// Latest day's 1, 7 and 28-day active users.
    public var dau: Int?
    public var wau: Int?
    public var mau: Int?
    /// Daily active users, oldest first (at most `seriesDays`).
    public var dauSeries: [Int]
    /// Crash-free users over the last 30 days, ratio 0…1.
    public var crashFreeRate: Double?

    public init(
        updatedAt: Date,
        realtimeTotal: Int?,
        realtimePerMinute: [Int],
        dau: Int?,
        wau: Int?,
        mau: Int?,
        dauSeries: [Int],
        crashFreeRate: Double?
    ) {
        self.updatedAt = updatedAt
        self.realtimeTotal = realtimeTotal
        self.realtimePerMinute = realtimePerMinute
        self.dau = dau
        self.wau = wau
        self.mau = mau
        self.dauSeries = dauSeries
        self.crashFreeRate = crashFreeRate
    }

    public var hasRealtime: Bool { realtimeTotal != nil }
    public var hasActiveUsers: Bool { dau != nil }
    public var hasStability: Bool { crashFreeRate != nil }
}

// MARK: - Stability

/// How healthy a crash-free users rate is (the Stability widget's colour).
public enum CrashFreeLevel: String, Sendable, CaseIterable {
    /// ≥ 99.5 %.
    case good
    /// ≥ 98 %.
    case warning
    /// Below 98 %.
    case critical

    public static let goodThreshold = 0.995
    public static let warningThreshold = 0.98

    public init(rate: Double) {
        if rate >= Self.goodThreshold {
            self = .good
        } else if rate >= Self.warningThreshold {
            self = .warning
        } else {
            self = .critical
        }
    }
}

// MARK: - WidgetKit kinds

/// The `kind` of each home-screen Firebase Analytics widget, shared so the app
/// reloads exactly their timelines after writing the snapshot.
public enum FirebaseAnalyticsWidgetKinds {
    public static let realtime = "StackConnectFirebaseRealtimeWidget"
    public static let activeUsers = "StackConnectFirebaseActiveUsersWidget"
    public static let stability = "StackConnectFirebaseStabilityWidget"

    public static let all = [realtime, activeUsers, stability]
}

// MARK: - Store

/// The snapshot file, `FirebaseAnalyticsWidgets.json` in the App Group
/// container, next to `WidgetDashboard.json` and like it a plain file the DEBUG
/// fake data mode can move out of the App Group.
public enum FirebaseAnalyticsWidgetSnapshotStore {

    public static let fileName = "FirebaseAnalyticsWidgets.json"

    /// Replaces the App Group location (set once at launch by the DEBUG fake
    /// data mode, like `WidgetDashboardSnapshotStore.directoryOverride`).
    nonisolated(unsafe) public static var directoryOverride: URL?

    public static func fileURL() -> URL? {
        if let directoryOverride {
            try? FileManager.default.createDirectory(at: directoryOverride, withIntermediateDirectories: true)
            return directoryOverride.appendingPathComponent(fileName)
        }
        return FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
            .appendingPathComponent(fileName)
    }

    public static func save(_ snapshot: FirebaseAnalyticsWidgetSnapshot, to url: URL? = fileURL()) throws {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(snapshot).write(to: url, options: .atomic)
    }

    /// `nil` when there is no snapshot yet or it can't be read (another format).
    public static func load(from url: URL? = fileURL()) -> FirebaseAnalyticsWidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let snapshot = try? decoder.decode(FirebaseAnalyticsWidgetSnapshot.self, from: data),
              snapshot.version == FirebaseAnalyticsWidgetSnapshot.currentVersion else { return nil }
        return snapshot
    }
}
