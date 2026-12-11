import Foundation

/// The last alert categories known from the relay (`/v1/alert-prefs`, the
/// source of truth), kept on the device so the launch sync of the webhook
/// events (`PushWebhookEvents`) needs no network for them. Not a secret:
/// app data, in SwiftData.
@MainActor
protocol PushAlertPreferencesStoring: AnyObject {
    /// The stored map; nothing stored yet means every category on (the
    /// relay's default).
    func preferences() async -> PushAlertPreferences
    func save(_ preferences: PushAlertPreferences) async
}

/// The stored record (`pushalert.preferences`), keyed by the relay's raw
/// category names. Its type name is the SwiftData row's type key: never
/// rename it once shipped.
struct PushAlertPreferencesRecord: Codable, Equatable, Sendable {
    var categories: [String: Bool]
}

@MainActor
final class PushAlertPreferencesStore: PushAlertPreferencesStoring {

    static let storageId = "pushalert.preferences"

    private let storage: PersistentStorable

    init(storage: PersistentStorable? = nil) {
        self.storage = storage ?? SwiftDataStorable.shared
    }

    func preferences() async -> PushAlertPreferences {
        do {
            guard let record = try await storage.fetch(PushAlertPreferencesRecord.self, id: Self.storageId) else {
                return PushAlertPreferences()
            }
            return PushAlertPreferences(wire: record.categories)
        } catch {
            Log.print.error("[PushRelay] Alert preferences not read from storage: \(error.localizedDescription, privacy: .public)")
            return PushAlertPreferences()
        }
    }

    func save(_ preferences: PushAlertPreferences) async {
        let record = PushAlertPreferencesRecord(
            categories: Dictionary(uniqueKeysWithValues: preferences.categories.map { ($0.key.rawValue, $0.value) })
        )
        do {
            try await storage.save(record, id: Self.storageId)
        } catch {
            Log.print.error("[PushRelay] Alert preferences not saved to storage: \(error.localizedDescription, privacy: .public)")
        }
    }
}
