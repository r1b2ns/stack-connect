import Foundation

// Compiled into the app and the Notification Service Extension (project.yml
// lists this file in its sources): the app writes it, the extension reads
// it. Keep it free of app types.
//
// "Revenue alerts" (App Store Server Notifications V2 through the relay):
// the relay only knows an opaque revenue hook id per app; this directory,
// in the App Group container next to `AppStoreHookDirectory`, turns it back
// into the app (account, app id, name) on the device.

/// One app with "Revenue alerts" on: its relay revenue hook, whose URL is
/// set as the app's App Store Server Notifications URL (production and
/// sandbox).
struct AppStoreRevenueHookEntry: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// The relay's revenue hook id (`sc.hookId` of a revenue push).
    let hookId: String
    /// The app's local account id.
    let accountId: String
    /// The App Store Connect app id.
    let appId: String
    var appName: String
    /// The hook's URL, to tell it apart from the developer's own server
    /// when reading the app's URLs back. Never logged nor shown.
    let url: String
    var enabledAt: Date

    var id: String { hookId }

    /// "accountId|appId": one entry per app.
    var appKey: String { AppStoreHookEntry.appKey(accountId: accountId, appId: appId) }
}

/// The revenue hook directory: one JSON file in the App Group container
/// (`PushAlerts/revenue-hooks.json`, or under
/// `AppStoreHookDirectory.directoryOverride` in the DEBUG fake data mode).
/// Reads never throw (a missing or unreadable file is an empty directory);
/// writes are atomic.
struct AppStoreRevenueHookDirectory: Sendable {

    static let fileName = "revenue-hooks.json"

    /// The App Group file (or the override); `nil` when the container is
    /// unavailable.
    static var defaultFileURL: URL? {
        AppStoreHookDirectory.defaultFileURL?.deletingLastPathComponent().appendingPathComponent(fileName)
    }

    static var shared: AppStoreRevenueHookDirectory { AppStoreRevenueHookDirectory(fileURL: defaultFileURL) }

    let fileURL: URL?

    init(fileURL: URL?) {
        self.fileURL = fileURL
    }

    private struct File: Codable {
        var entries: [AppStoreRevenueHookEntry]
    }

    // MARK: - Read

    func allEntries() -> [AppStoreRevenueHookEntry] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(File.self, from: data))?.entries ?? []
    }

    func entry(hookId: String) -> AppStoreRevenueHookEntry? {
        allEntries().first { $0.hookId == hookId }
    }

    // MARK: - Write

    func write(_ entries: [AppStoreRevenueHookEntry]) throws {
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
