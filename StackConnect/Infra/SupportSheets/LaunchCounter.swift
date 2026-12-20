import Foundation

/// Reads the persisted launch count.
@MainActor
protocol LaunchCounting: AnyObject {
    /// Launches counted so far, including the current one once registered.
    var launchCount: Int { get }
    /// This process already counted its launch.
    var hasRegisteredLaunch: Bool { get }
}

/// Counts the app launches, once per process, on the first `.active` scene
/// phase (`PostSyncPrompts.sceneDidBecomeActive()`), so a cold launch by a
/// background refresh task, which the user never sees, does not count.
///
/// Extracted from `ReviewPromptService`, keeping its `UserDefaults` key
/// (`reviewPrompt.launchCount`), so no count is lost. Read by the review
/// request, the Home tip card and the support sheets.
@MainActor
final class LaunchCounter: LaunchCounting {

    /// `UserDefaults` key of the persisted launch counter (kept by "Delete
    /// All Accounts", `AppPreferencesWipePolicy`).
    nonisolated static let launchCountKey = "reviewPrompt.launchCount"

    static let shared = LaunchCounter(isEnabled: ReviewPromptService.isEnabledForCurrentProcess)

    private let defaults: UserDefaults
    private let isEnabled: Bool
    private(set) var hasRegisteredLaunch = false

    /// - Parameters:
    ///   - defaults: Backing store. Inject a suite in tests.
    ///   - isEnabled: `false` never counts (unit-test host, DEBUG fake data
    ///     sessions).
    init(defaults: UserDefaults = .standard, isEnabled: Bool = true) {
        self.defaults = defaults
        self.isEnabled = isEnabled
    }

    var launchCount: Int {
        defaults.integer(forKey: Self.launchCountKey)
    }

    /// Counts the current launch. Idempotent per instance, so calling it again
    /// (another scene, the app coming back to the foreground) is harmless.
    func registerLaunch() {
        guard isEnabled, !hasRegisteredLaunch else { return }
        hasRegisteredLaunch = true
        let count = launchCount + 1
        defaults.set(count, forKey: Self.launchCountKey)
        Log.print.info("[LaunchCounter] Launch registered (#\(count))")
    }
}
