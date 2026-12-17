import Foundation

/// An account's "Release and rollout alerts" (Settings › Push › Google Play),
/// stored on the device only: the alerts are local notifications of the
/// background sync, no relay involved. Nothing stored means ON.
protocol GooglePlayReleaseAlertsSettingsStoring: Sendable {
    func isOn(accountId: String) async -> Bool
    /// The accounts turned OFF (one read for a whole sync run).
    func offAccountIds() async -> Set<String>
    func setOn(_ isOn: Bool, accountId: String) async throws
    /// Forgets the account's choice (the account was deleted).
    func remove(accountId: String) async
}

/// The stored record (`googleplay-release-alerts.{accountId}`). Its type name
/// is the SwiftData row's type key: never rename it once shipped.
struct GooglePlayReleaseAlertsSetting: Codable, Equatable, Sendable {
    let accountId: String
    var isOn: Bool

    static func storageId(accountId: String) -> String {
        "googleplay-release-alerts.\(accountId)"
    }
}

struct GooglePlayReleaseAlertsSettingsStore: GooglePlayReleaseAlertsSettingsStoring {

    private let storage: PersistentStorable

    init(storage: PersistentStorable) {
        self.storage = storage
    }

    func isOn(accountId: String) async -> Bool {
        let stored = try? await storage.fetch(GooglePlayReleaseAlertsSetting.self,
                                              id: GooglePlayReleaseAlertsSetting.storageId(accountId: accountId))
        return stored?.isOn ?? true
    }

    func offAccountIds() async -> Set<String> {
        do {
            return Set(try await storage.fetchAll(GooglePlayReleaseAlertsSetting.self).filter { !$0.isOn }.map(\.accountId))
        } catch {
            Log.print.error("[GooglePlayReleaseAlerts] Settings not read: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    func setOn(_ isOn: Bool, accountId: String) async throws {
        try await storage.save(GooglePlayReleaseAlertsSetting(accountId: accountId, isOn: isOn),
                               id: GooglePlayReleaseAlertsSetting.storageId(accountId: accountId))
    }

    func remove(accountId: String) async {
        try? await storage.delete(GooglePlayReleaseAlertsSetting.self, id: GooglePlayReleaseAlertsSetting.storageId(accountId: accountId))
    }
}
