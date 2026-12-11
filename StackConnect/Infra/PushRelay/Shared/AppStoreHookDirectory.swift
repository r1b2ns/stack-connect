import Foundation
import StackCore

// Compiled into the app, the widget extension and the Notification Service
// Extension (project.yml lists this file in their sources): the app writes
// it, the extensions read it. Keep it free of app types.
//
// Plan `push-subscription.md`, "Phase 4 contract" and
// `realtime-push-alerts.md` D3: app names never reach the relay. The relay
// only knows an opaque hook id per App Store Connect app; this directory,
// in the App Group container, turns a hook id back into the app (account,
// app id, name, bundle id, icon, version strings) on the device.

/// One App Store Connect app turned on in Settings › Push › App Store
/// Connect: its relay hook and its App Store Connect webhook.
struct AppStoreHookEntry: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// The relay's hook id (`sc.hookId` of a push, `hookId` of the review
    /// Live Activity).
    let hookId: String
    /// The app's local account id.
    let accountId: String
    /// The App Store Connect app id.
    let appId: String
    var appName: String
    var bundleId: String
    /// The app icon's URL (its bytes are in `WidgetIconCache` once a sync
    /// cached them).
    var iconUrl: String?
    /// The App Store Connect webhook id (update, delete, ping, deliveries).
    var webhookId: String
    /// The webhook delivers (D14: a disabled one drops every event, pings
    /// included).
    var isEnabled: Bool
    /// The event types the webhook carries now (`AppStoreWebhookEvents`).
    var eventTypes: [String]
    /// App Store version id → version string ("2.4.0"), for the review Live
    /// Activity (its attributes carry the version id only).
    var versions: [String: String]
    var enabledAt: Date

    var id: String { hookId }

    /// "accountId|appId": one entry per app.
    var appKey: String { Self.appKey(accountId: accountId, appId: appId) }

    static func appKey(accountId: String, appId: String) -> String {
        "\(accountId)|\(appId)"
    }
}

/// The hook directory: one JSON file in the App Group container
/// (`PushAlerts/appstore-hooks.json`). Reads never throw (a missing or
/// unreadable file is an empty directory); writes are atomic. No secret is
/// stored here (the webhook secret lives only on the relay and on App Store
/// Connect).
struct AppStoreHookDirectory: Sendable {

    /// Replaces the App Group location (set once at launch, before any read
    /// or write): the DEBUG fake data mode points it at a private folder so
    /// demo apps never reach the extensions.
    nonisolated(unsafe) static var directoryOverride: URL?

    static let fileName = "appstore-hooks.json"

    /// The App Group file (or the override); `nil` when the container is
    /// unavailable (no App Group entitlement).
    static var defaultFileURL: URL? {
        let directory: URL
        if let directoryOverride {
            directory = directoryOverride
        } else {
            guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier) else {
                return nil
            }
            directory = base.appendingPathComponent("PushAlerts", isDirectory: true)
        }
        return directory.appendingPathComponent(fileName)
    }

    static var shared: AppStoreHookDirectory { AppStoreHookDirectory(fileURL: defaultFileURL) }

    let fileURL: URL?

    init(fileURL: URL?) {
        self.fileURL = fileURL
    }

    /// The stored file's shape.
    private struct File: Codable {
        var entries: [AppStoreHookEntry]
    }

    // MARK: - Read

    func allEntries() -> [AppStoreHookEntry] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(File.self, from: data))?.entries ?? []
    }

    func entry(hookId: String) -> AppStoreHookEntry? {
        allEntries().first { $0.hookId == hookId }
    }

    // MARK: - Write

    func write(_ entries: [AppStoreHookEntry]) throws {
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
