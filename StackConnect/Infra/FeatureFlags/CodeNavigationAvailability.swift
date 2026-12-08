import Foundation

/// The single policy for code navigation (plan `code-navigation.md`):
/// browsing (`codeBrowsing`) and the CI write actions (`codeHostCIWrites`),
/// which only exist on top of browsing. Screens ask these, never the write
/// flag on its own. The remote part of both flags is frozen at launch, so
/// the answers do not change during a session.
extension FeatureFlags {

    /// The repository home, Branches, Commits, Commit detail, Diff and Runs.
    var allowsCodeBrowsing: Bool {
        isEnabled(.codeBrowsing)
    }

    /// Restart failed / all, cancel and run buttons: `codeHostCIWrites`
    /// and `codeBrowsing` both ON.
    var allowsCodeHostCIWrites: Bool {
        isEnabled(.codeBrowsing) && isEnabled(.codeHostCIWrites)
    }
}
