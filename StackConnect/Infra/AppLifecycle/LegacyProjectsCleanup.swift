import Foundation

/// Deletes, once, what the removed Projects feature left on the device, so
/// the new Projects start clean:
/// - the saved projects (storage rows of type `ProjectModel`, ids
///   `project.<uuid>`);
/// - the project dashboard widgets' cached answers (rows of type
///   `ProjectWidgetCacheEntry`, ids `projectwidget.<key>`; Today's own
///   snapshots now live in `ServiceSnapshotEntry`);
/// - the project home-screen widget's snapshot (`ProjectWidgets.json` in the
///   App Group) and its mirrored flag (`sharedFeatureFlag.projects` in the
///   App Group defaults).
///
/// Best effort: a failure is logged and tried again at the next launch (the
/// done marker is only written once every step succeeded). Idempotent.
///
/// The rows are deleted by their stored type name. Whatever type the new
/// Projects feature stores must not be named `ProjectModel` or
/// `ProjectWidgetCacheEntry`, or this cleanup would delete it on a device
/// that skipped the version shipping it.
@MainActor
struct LegacyProjectsCleanup {

    static let doneKey = "legacyProjectsCleanup.done"
    static let snapshotFileName = "ProjectWidgets.json"
    static let sharedFlagKey = "sharedFeatureFlag.projects"

    /// Stand-ins named like the removed types: the storage keys rows by the
    /// type's name (`String(describing:)`), so deleting these deletes them.
    enum Legacy {
        struct ProjectModel: Codable {}
        struct ProjectWidgetCacheEntry: Codable {}
    }

    let storage: PersistentStorable
    var defaults: UserDefaults = .standard
    var appGroupDefaults: UserDefaults? = SharedFeatureFlags.appGroupDefaults
    /// The App Group container (`nil`: no file to delete).
    var appGroupDirectory: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)
    var fileManager: FileManager = .default

    /// Whether the cleanup already ran on this device.
    var isDone: Bool { defaults.bool(forKey: Self.doneKey) }

    /// Runs the cleanup unless it already ran. Returns whether it ran now and
    /// succeeded.
    @discardableResult
    func runIfNeeded() async -> Bool {
        guard !isDone else { return false }
        do {
            try await storage.deleteAll(Legacy.ProjectModel.self)
            try await storage.deleteAll(Legacy.ProjectWidgetCacheEntry.self)
            if let url = appGroupDirectory?.appendingPathComponent(Self.snapshotFileName),
               fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
            appGroupDefaults?.removeObject(forKey: Self.sharedFlagKey)
            defaults.set(true, forKey: Self.doneKey)
            Log.print.info("[Projects] Legacy projects data removed")
            return true
        } catch {
            Log.print.error("[Projects] Legacy projects cleanup failed, retried next launch: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
