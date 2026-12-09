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

    /// Pull request reviews (plan `pull-request-reviews.md`): the pull
    /// request detail, files and diffs, review and merge. No flag of its
    /// own: the same as `codeBrowsing` (it ships with code navigation).
    /// Review and merge writes don't depend on `codeHostCIWrites`; only the
    /// token's permission limits them
    /// (`CodePullRequestWriting.writeAccess(to:)`, `.missingScope`).
    var allowsCodePullRequestReviews: Bool {
        allowsCodeBrowsing
    }
}
