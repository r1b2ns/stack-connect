import Foundation

/// Which store sections of the unified accounts lists the person collapsed
/// (`AccountProviderGroup.id`), kept across launches. Both lists (Home ›
/// Accounts and Settings › Accounts) share it, so a section collapsed in one
/// is collapsed in the other.
protocol AccountGroupCollapseStoring {
    func collapsedGroupIds() -> Set<String>
    func saveCollapsedGroupIds(_ ids: Set<String>)
}

/// `UserDefaults`-backed `AccountGroupCollapseStoring`. Inject a custom
/// `UserDefaults` in tests to keep the shared store untouched.
///
/// `@unchecked Sendable`: the only stored property is a `UserDefaults`, which
/// is documented as thread-safe.
struct AccountGroupCollapseStore: AccountGroupCollapseStoring, @unchecked Sendable {

    static let storageKey = "accountsList.collapsedGroupIds"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func collapsedGroupIds() -> Set<String> {
        Set(defaults.stringArray(forKey: Self.storageKey) ?? [])
    }

    func saveCollapsedGroupIds(_ ids: Set<String>) {
        if ids.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
        } else {
            defaults.set(ids.sorted(), forKey: Self.storageKey)
        }
    }
}
