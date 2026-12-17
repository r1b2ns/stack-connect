import Foundation

// Compiled into the app and the Notification Service Extension (project.yml
// lists this file in its sources): the app writes it, the extension reads
// it. Keep it free of app types.
//
// Google Play "Revenue alerts" (Real-time developer notifications through
// Cloud Pub/Sub to the relay): one relay hook per Google Play account. This
// directory, in the App Group container next to
// `AppStoreRevenueHookDirectory`, turns a push's hook id and package name
// back into the app's name on the device.
//
// The hook's URL carries its secret (`?token=`): it is never stored here
// (nor anywhere). The relay hands it back on every registration, so turning
// the alerts on again re-reads it instead of keeping it.

/// The categories of a Google Play revenue hook (`categories` of
/// `/v1/revenue-hooks`). Never rename a raw value: it is the relay contract.
enum GooglePlayRevenueCategory: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case purchase
    case subscription
    case renewal
    case refund
    case cancellation
    case billingProblem = "billing_problem"

    var id: String { rawValue }

    /// The relay's default: every category but renewals.
    var isOnByDefault: Bool { self != .renewal }

    /// Every category with its default.
    static var defaults: [GooglePlayRevenueCategory: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.isOnByDefault) })
    }
}

/// One app of a Google Play revenue hook.
struct GooglePlayRevenueHookApp: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// The Android application id (`sc.appId` of a push: the relay's
    /// default app id is the package name).
    let packageName: String
    /// The app's title when known, else empty.
    var name: String

    var id: String { packageName }

    /// The title, else the package name.
    var displayName: String { name.isEmpty ? packageName : name }
}

/// One Google Play account with "Revenue alerts" on: its relay hook and the
/// Pub/Sub subscription that pushes the account's notifications to it.
struct GooglePlayRevenueHookEntry: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// The relay's revenue hook id (`sc.hookId` of a revenue push).
    let hookId: String
    /// The app's local account id.
    let accountId: String
    /// The Google Cloud project of the account's key (`project_id`), where
    /// the topic and the subscription live.
    let projectId: String
    /// The push subscription's id (`stackconnect-play-rtdn-<hook prefix>`).
    let subscriptionId: String
    var apps: [GooglePlayRevenueHookApp]
    /// Raw `GooglePlayRevenueCategory` values; a missing one takes its
    /// default.
    var categories: [String: Bool]
    var enabledAt: Date
    /// The relay saw a Play Console test notification for one of `apps`.
    var testReceived: Bool
    /// When (relay clock, seconds since 1970); `nil` before the first one.
    var lastTestAt: Double?

    var id: String { hookId }

    /// The topic every subscription of the account reads.
    static let topicId = "stackconnect-play-rtdn"

    /// `projects/<project>/topics/stackconnect-play-rtdn`: what Play
    /// Console's Real-time developer notifications field takes.
    static func topicName(projectId: String) -> String {
        "projects/\(projectId)/topics/\(topicId)"
    }

    /// `stackconnect-play-rtdn-<first 8 characters of the hook id>`.
    static func subscriptionId(hookId: String) -> String {
        "\(topicId)-\(hookId.prefix(8).lowercased())"
    }

    var topicName: String { Self.topicName(projectId: projectId) }

    func isOn(_ category: GooglePlayRevenueCategory) -> Bool {
        categories[category.rawValue] ?? category.isOnByDefault
    }

    func app(packageName: String) -> GooglePlayRevenueHookApp? {
        apps.first { $0.packageName == packageName }
    }
}

/// The Google Play revenue hook directory: one JSON file in the App Group
/// container (`PushAlerts/play-revenue-hooks.json`, or under
/// `AppStoreHookDirectory.directoryOverride` in the DEBUG fake data mode).
/// Reads never throw (a missing or unreadable file is an empty directory);
/// writes are atomic.
struct GooglePlayRevenueHookDirectory: Sendable {

    static let fileName = "play-revenue-hooks.json"

    /// The App Group file (or the override); `nil` when the container is
    /// unavailable.
    static var defaultFileURL: URL? {
        AppStoreHookDirectory.defaultFileURL?.deletingLastPathComponent().appendingPathComponent(fileName)
    }

    static var shared: GooglePlayRevenueHookDirectory { GooglePlayRevenueHookDirectory(fileURL: defaultFileURL) }

    let fileURL: URL?

    init(fileURL: URL?) {
        self.fileURL = fileURL
    }

    private struct File: Codable {
        var entries: [GooglePlayRevenueHookEntry]
    }

    // MARK: - Read

    func allEntries() -> [GooglePlayRevenueHookEntry] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(File.self, from: data))?.entries ?? []
    }

    func entry(hookId: String) -> GooglePlayRevenueHookEntry? {
        allEntries().first { $0.hookId == hookId }
    }

    // MARK: - Write

    func write(_ entries: [GooglePlayRevenueHookEntry]) throws {
        guard let fileURL else { return }
        if entries.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(File(entries: entries.sorted { $0.hookId < $1.hookId }))
        // Readable by the Notification Service Extension while the device
        // is locked after the first unlock (pushes arrive locked).
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
