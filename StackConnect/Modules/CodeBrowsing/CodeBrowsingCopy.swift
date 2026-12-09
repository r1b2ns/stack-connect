import Foundation

/// The user-facing strings of code navigation's repository home, Branches,
/// Commits and pull request list (plan `code-navigation.md`, phase 2).
/// Keyed (`code.*`) so short words ("Commits", "Active") never collide with
/// the same English text elsewhere in the catalog.
enum CodeBrowsingCopy {

    // MARK: Repository home

    static let switchBranch = String(localized: "code.home.switchBranch", defaultValue: "Switch Branch",
                                     comment: "Repository home: trailing text of the selected branch row, which opens the branches.")
    static let noBranch = String(localized: "code.home.noBranch", defaultValue: "No branches yet",
                                 comment: "Repository home: the branch row of an empty repository (no branch to pick).")
    static let viewRun = String(localized: "code.home.viewRun", defaultValue: "View Run",
                                comment: "Repository home: button of the latest run card, opening the run's jobs and logs.")
    static let recentCommits = String(localized: "code.home.recentCommits", defaultValue: "Recent Commits",
                                      comment: "Repository home: section with the latest commits of the selected branch.")
    static let seeAll = String(localized: "See All")

    /// "Latest run on main".
    static func latestRun(on branch: String) -> String {
        String(localized: "code.home.latestRunOn", defaultValue: "Latest run on \(branch)",
               comment: "Repository home: title of the latest CI run card. The placeholder is a branch name, e.g. main.")
    }

    static let noRuns = String(localized: "No runs on this branch yet.",
                               comment: "Code host repository: no CI run on the default branch.")

    // MARK: Menu

    static let commits = String(localized: "code.menu.commits", defaultValue: "Commits",
                                comment: "Code navigation: the commits of a branch (repository home row and screen title).")
    static let branches = String(localized: "code.menu.branches", defaultValue: "Branches",
                                 comment: "Code navigation: a repository's branches (repository home row and screen title).")
    static let tags = String(localized: "code.menu.tags", defaultValue: "Tags",
                             comment: "Repository home: row opening the repository's tags on its host (GitHub, GitLab or Azure DevOps).")

    /// "6 open", "100+ open".
    static func openCount(_ count: String) -> String {
        String(localized: "code.menu.openCount", defaultValue: "\(count) open",
               comment: "Repository home: how many pull / merge requests are open, after the row title. The placeholder is a number, e.g. 6 or 100+.")
    }

    // MARK: Branches

    static let searchBranches = String(localized: "code.branches.search", defaultValue: "Search Branches",
                                       comment: "Branches: prompt of the search field.")
    static let defaultBadge = String(localized: "code.branches.default", defaultValue: "Default",
                                     comment: "Branches: badge of the repository's default branch.")
    static let protectedBadge = String(localized: "code.branches.protected", defaultValue: "Protected",
                                       comment: "Branches: badge of a protected (GitHub, GitLab) or locked (Azure DevOps) branch.")
    static let viewCommits = String(localized: "code.branches.viewCommits", defaultValue: "View Commits",
                                    comment: "Branches: swipe and context menu action opening a branch's commits.")
    static let noBranches = String(localized: "code.branches.empty", defaultValue: "No branches to show.",
                                   comment: "Branches: nothing in the selected segment (Yours, Active or All).")

    static func filterTitle(_ filter: CodeBranchFilter) -> String {
        switch filter {
        case .yours:
            return String(localized: "code.branches.filter.yours", defaultValue: "Yours",
                          comment: "Branches segment: the branches whose latest commit is the account's own.")
        case .active:
            return String(localized: "code.branches.filter.active", defaultValue: "Active",
                          comment: "Branches segment: the branches with a commit in the last two weeks.")
        case .all:
            return String(localized: "code.branches.filter.all", defaultValue: "All",
                          comment: "Branches segment: every branch.")
        }
    }

    /// VoiceOver for "↑12 ↓3".
    static func aheadBehind(ahead: Int, behind: Int) -> String {
        String(localized: "code.branches.aheadBehind", defaultValue: "\(ahead) ahead, \(behind) behind",
               comment: "Branches, VoiceOver: commits ahead of and behind the default branch. Arguments: two counts.")
    }

    // MARK: Commits

    static let noCommits = String(localized: "code.commits.empty", defaultValue: "No commits on this branch yet.",
                                  comment: "Commits and repository home: the branch has no commit to show.")
    static let retry = String(localized: "Retry", comment: "A button that reloads data when an error occurs.")

    // MARK: Pull requests

    static let nothingOpen = String(localized: "Nothing open.", comment: "Code host repository: no open pull / merge request.")

    static func openOn(_ host: CodeHostKind) -> String {
        String(localized: "Open on \(host.displayName)",
               comment: "Code host repository: opens it in the browser. The placeholder is GitHub, GitLab or Azure DevOps.")
    }

    static let noCredentials = String(localized: "No credentials found for this account.")
}

// MARK: - Commit detail and diff (phase 3)

extension CodeBrowsingCopy {

    static let copied = String(localized: "Copied")
    static let copySHA = String(localized: "code.commit.copySHA", defaultValue: "Copy Commit SHA",
                                comment: "Commit detail, VoiceOver: the button showing the short SHA, which copies the full SHA.")
    static let checks = String(localized: "code.commit.checks", defaultValue: "Checks",
                               comment: "Commit detail: title of the card summarizing the CI runs of the commit.")
    static let noFiles = String(localized: "code.commit.noFiles", defaultValue: "This commit changed no files.",
                                comment: "Commit detail: the commit has no changed file (e.g. an empty merge).")

    /// "parent 5b0d3f1".
    static func parent(_ shortSHA: String) -> String {
        String(localized: "code.commit.parent", defaultValue: "parent \(shortSHA)",
               comment: "Commit detail: chip with a parent commit. The placeholder is a short SHA, e.g. 5b0d3f1.")
    }

    /// VoiceOver for the branch chip.
    static func branch(_ name: String) -> String {
        String(localized: "code.commit.branch", defaultValue: "Branch: \(name)",
               comment: "Commit detail, VoiceOver: the branch chip. The placeholder is a branch name, e.g. main.")
    }

    /// "4 files changed" (plural variations in the catalog).
    static func filesChanged(_ count: Int) -> String {
        String(localized: "code.commit.filesChanged", defaultValue: "\(count) files changed",
               comment: "Commit detail: header of the changed files list. The placeholder is the number of files.")
    }

    static func filesTruncated(_ host: CodeHostKind) -> String {
        String(localized: "code.commit.filesTruncated", defaultValue: "This commit changed more files than shown here. See them all on \(host.displayName).",
               comment: "Commit detail: under the files list when the host sent only part of them. The placeholder is GitHub, GitLab or Azure DevOps.")
    }

    // MARK: Diff

    static let previousFile = String(localized: "code.diff.previousFile", defaultValue: "Previous File",
                                     comment: "Diff, VoiceOver: shows the previous changed file of the commit.")
    static let nextFile = String(localized: "code.diff.nextFile", defaultValue: "Next File",
                                 comment: "Diff, VoiceOver: shows the next changed file of the commit.")
    static let wrapLines = String(localized: "code.diff.wrapLines", defaultValue: "Wrap Lines",
                                  comment: "Diff: toggle that wraps long code lines instead of scrolling sideways.")
    static let onlyChanges = String(localized: "code.diff.onlyChanges", defaultValue: "Only Changes",
                                    comment: "Diff: toggle that hides the unchanged lines around the changes.")
    static let binary = String(localized: "code.diff.binary", defaultValue: "This is a binary file, so there are no lines to show.",
                               comment: "Diff: the file is binary (an image, an archive).")
    static let tooLarge = String(localized: "code.diff.tooLarge", defaultValue: "This diff is too large to show here.",
                                 comment: "Diff: the file's diff is over the size the app shows.")
    static let noChanges = String(localized: "code.diff.noChanges", defaultValue: "No line changes to show for this file.",
                                  comment: "Diff: the file has no changed line (an empty file, a permission change).")
    static let contentUnchanged = String(localized: "code.diff.contentUnchanged", defaultValue: "Its content didn't change.",
                                         comment: "Diff: under “Renamed from …” when a renamed file has no changed line.")
    static let blankLine = String(localized: "code.diff.blankLine", defaultValue: "blank",
                                  comment: "Diff, VoiceOver: read instead of the text of an empty code line.")

    /// "1 of 4".
    static func position(_ position: Int, of total: Int) -> String {
        String(localized: "code.diff.position", defaultValue: "\(position) of \(total)",
               comment: "Diff: which changed file of the commit is shown. Arguments: the file's position, the number of files.")
    }

    /// "Renamed from Old.swift".
    static func renamedFrom(_ path: String) -> String {
        String(localized: "code.diff.renamedFrom", defaultValue: "Renamed from \(path)",
               comment: "Diff: the file's path before the commit renamed it. The placeholder is a file path.")
    }

    /// VoiceOver for "@@ -41,12 +41,20 @@".
    static func hunk(from line: Int) -> String {
        String(localized: "code.diff.hunk", defaultValue: "Changes from line \(line)",
               comment: "Diff, VoiceOver: a hunk header (@@ … @@). The placeholder is the first line number of the hunk.")
    }

    /// VoiceOver for one code line.
    static func line(_ kind: CodeDiffLine.Kind, number: Int, text: String) -> String {
        switch kind {
        case .added:
            return String(localized: "code.diff.line.added", defaultValue: "Added, line \(number): \(text)",
                          comment: "Diff, VoiceOver: an added code line. Arguments: the line number, the code.")
        case .removed:
            return String(localized: "code.diff.line.removed", defaultValue: "Removed, line \(number): \(text)",
                          comment: "Diff, VoiceOver: a removed code line. Arguments: the line number, the code.")
        case .context:
            return String(localized: "code.diff.line.unchanged", defaultValue: "Unchanged, line \(number): \(text)",
                          comment: "Diff, VoiceOver: an unchanged code line around a change. Arguments: the line number, the code.")
        }
    }
}
