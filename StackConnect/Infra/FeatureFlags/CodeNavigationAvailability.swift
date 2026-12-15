import Foundation

/// The single policy for code navigation (plan `code-navigation.md`):
/// browsing (`codeBrowsing`) and the CI write actions (`codeHostCIWrites`),
/// which only exist on top of browsing. Screens ask these, never the write
/// flag on its own. Both flags are live (Remote Config updates apply in the
/// running app): screens that cache an answer re-read it on
/// `FeatureFlagsStore.changes`.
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

    /// Watching / Starred scopes, global search, Star / Watch / Fork (plan
    /// `code-repositories-and-feed.md`): `codeDiscovery` and `codeBrowsing`
    /// both ON. What a host can do is `CodeHostKind.supports(_:)`.
    var allowsCodeDiscovery: Bool {
        isEnabled(.codeBrowsing) && isEnabled(.codeDiscovery)
    }

    /// Issues / work items list, detail and new issue: `codeIssues` and
    /// `codeBrowsing` both ON.
    var allowsCodeIssues: Bool {
        isEnabled(.codeBrowsing) && isEnabled(.codeIssues)
    }

    /// The Feed (activity and inbox) and its entry: `codeFeed` and
    /// `codeBrowsing` both ON.
    var allowsCodeFeed: Bool {
        isEnabled(.codeBrowsing) && isEnabled(.codeFeed)
    }
}
