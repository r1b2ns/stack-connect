import Foundation

/// The single policy for the code Feed (plan `code-repositories-and-feed.md`,
/// flag `codeFeed`). Code navigation, pull request reviews, the CI write
/// actions, discovery and issues have no flag: they are always on. The flag
/// is live (Remote Config updates apply in the running app): screens that
/// cache the answer re-read it on `FeatureFlagsStore.changes`.
extension FeatureFlags {

    /// The Feed (activity and inbox) and its entry.
    var allowsCodeFeed: Bool {
        isEnabled(.codeFeed)
    }
}
