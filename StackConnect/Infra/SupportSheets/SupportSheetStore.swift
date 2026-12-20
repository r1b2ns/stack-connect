import Foundation

/// What the support sheet scheduler persists (plan §3.1).
struct SupportSheetState: Equatable, Sendable {
    /// Kind ids in display order (unknown ids dropped on load).
    var queue: [SupportSheetKind] = []
    /// Kinds whose primary was tapped: never shown again.
    var retired: [SupportSheetKind] = []
    /// How many support sheets were ever presented (drives the backoff).
    var shownCount = 0
    /// Launch number of the last presentation.
    var lastShownLaunch: Int?
    /// Date of the last presentation.
    var lastShownAt: Date?
    /// The first launch that ran this code (install age for existing users).
    var firstSeenAt: Date?
    /// How many times each kind was presented (analytics `times_shown`).
    var shownByKind: [SupportSheetKind: Int] = [:]
    /// The kind on screen with no answer yet ("Not Now" or the primary):
    /// still set at the next launch means the app was killed with the sheet
    /// up (`support_sheet_abandoned`).
    var unansweredKind: SupportSheetKind?
}

@MainActor
protocol SupportSheetStoring: AnyObject {
    func load() -> SupportSheetState
    func save(_ state: SupportSheetState)
}

/// `UserDefaults` under the `supportSheets.` prefix. Kept by Settings ›
/// "Delete All Accounts" (`AppPreferencesWipePolicy`): not account data.
@MainActor
final class SupportSheetStore: SupportSheetStoring {

    nonisolated static let queueKey = "supportSheets.queue"
    nonisolated static let retiredKey = "supportSheets.retired"
    nonisolated static let shownCountKey = "supportSheets.shownCount"
    nonisolated static let lastShownLaunchKey = "supportSheets.lastShownLaunch"
    nonisolated static let lastShownAtKey = "supportSheets.lastShownAt"
    nonisolated static let firstSeenAtKey = "supportSheets.launch.firstSeenAt"
    nonisolated static let shownByKindKey = "supportSheets.shownByKind"
    nonisolated static let unansweredKindKey = "supportSheets.unansweredKind"

    nonisolated static let allKeys: [String] = [
        queueKey, retiredKey, shownCountKey, lastShownLaunchKey, lastShownAtKey, firstSeenAtKey,
        shownByKindKey, unansweredKindKey
    ]

    private let defaults: UserDefaults

    /// - Parameter defaults: `.standard`, or a suite in tests.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> SupportSheetState {
        SupportSheetState(
            queue: kinds(forKey: Self.queueKey),
            retired: kinds(forKey: Self.retiredKey),
            shownCount: defaults.integer(forKey: Self.shownCountKey),
            lastShownLaunch: defaults.object(forKey: Self.lastShownLaunchKey) as? Int,
            lastShownAt: defaults.object(forKey: Self.lastShownAtKey) as? Date,
            firstSeenAt: defaults.object(forKey: Self.firstSeenAtKey) as? Date,
            shownByKind: shownByKind(),
            unansweredKind: defaults.string(forKey: Self.unansweredKindKey).flatMap(SupportSheetKind.init(rawValue:))
        )
    }

    func save(_ state: SupportSheetState) {
        defaults.set(state.queue.map(\.rawValue), forKey: Self.queueKey)
        defaults.set(state.retired.map(\.rawValue), forKey: Self.retiredKey)
        defaults.set(state.shownCount, forKey: Self.shownCountKey)
        set(state.lastShownLaunch, forKey: Self.lastShownLaunchKey)
        set(state.lastShownAt, forKey: Self.lastShownAtKey)
        set(state.firstSeenAt, forKey: Self.firstSeenAtKey)
        let counts = Dictionary(uniqueKeysWithValues: state.shownByKind.map { ($0.key.rawValue, $0.value) })
        set(counts.isEmpty ? nil : counts, forKey: Self.shownByKindKey)
        set(state.unansweredKind?.rawValue, forKey: Self.unansweredKindKey)
    }

    /// Known ids only (a later version's kinds dropped).
    private func shownByKind() -> [SupportSheetKind: Int] {
        let stored = defaults.dictionary(forKey: Self.shownByKindKey) ?? [:]
        var result: [SupportSheetKind: Int] = [:]
        for (id, value) in stored {
            guard let kind = SupportSheetKind(rawValue: id), let count = value as? Int else { continue }
            result[kind] = count
        }
        return result
    }

    /// Known ids only, without duplicates (a later version's kinds dropped).
    private func kinds(forKey key: String) -> [SupportSheetKind] {
        let ids = defaults.stringArray(forKey: key) ?? []
        var result: [SupportSheetKind] = []
        for kind in ids.compactMap(SupportSheetKind.init(rawValue:)) where !result.contains(kind) {
            result.append(kind)
        }
        return result
    }

    private func set(_ value: Any?, forKey key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
