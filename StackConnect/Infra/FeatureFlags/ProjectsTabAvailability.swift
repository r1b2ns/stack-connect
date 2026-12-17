import Foundation

/// The single policy for the Projects tab (flag `projectsTab`), which only
/// exists on top of `projects`. Screens ask this, never `projectsTab` on its
/// own. Both flags are live (Remote Config updates apply in the running app):
/// screens that cache the answer re-read it on `FeatureFlagsStore.changes`.
extension FeatureFlags {

    /// The compact tab bar has a Projects tab (Apps | Projects |
    /// Authenticator | Settings): `projects` and `projectsTab` both ON.
    var showsProjectsTab: Bool {
        isEnabled(.projects) && isEnabled(.projectsTab)
    }
}
