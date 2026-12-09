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

    /// "No runs on this branch yet." / "No runs on this tag yet.".
    static func noRuns(on ref: CodeRef) -> String {
        ref.isTag ? noRunsOnTag : noRuns
    }

    // MARK: Menu

    static let commits = String(localized: "code.menu.commits", defaultValue: "Commits",
                                comment: "Code navigation: the commits of a branch (repository home row and screen title).")
    static let branches = String(localized: "code.menu.branches", defaultValue: "Branches",
                                 comment: "Code navigation: a repository's branches (repository home row and screen title).")
    static let tags = String(localized: "code.menu.tags", defaultValue: "Tags",
                             comment: "Code navigation: a repository's tags (repository home row and screen title).")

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

// MARK: - Tags (2026-12-09)

extension CodeBrowsingCopy {

    static let searchTags = String(localized: "code.tags.search", defaultValue: "Search Tags",
                                   comment: "Tags: prompt of the search field.")
    static let noTags = String(localized: "code.tags.empty", defaultValue: "No tags yet.",
                               comment: "Tags: the repository has no tag.")
    static let releaseBadge = String(localized: "code.tags.release", defaultValue: "Release",
                                     comment: "Tags: badge of a tag with a release attached (GitHub release, GitLab release).")
    static let noRunsOnTag = String(localized: "code.home.noRunsOnTag", defaultValue: "No runs on this tag yet.",
                                    comment: "Repository home: no CI run on the selected tag.")

    /// VoiceOver of a tag (the repository home's ref row, the Runs scope
    /// chip): "Tag v2.6.0".
    static func tag(_ name: String) -> String {
        String(localized: "code.tags.tag", defaultValue: "Tag \(name)",
               comment: "Code navigation, VoiceOver: a tag. The placeholder is a tag name, e.g. v2.6.0.")
    }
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

    // MARK: Runs

    static let loadMore = String(localized: "code.runs.loadMore", defaultValue: "Load More",
                                 comment: "Runs: loads older CI runs when none matched the commit in the ones read so far.")
    static let noRunsYet = String(localized: "code.runs.empty", defaultValue: "Nothing has run yet.",
                                  comment: "Runs: the repository has no CI run at all.")
    static let noMatchingRuns = String(localized: "code.runs.emptyFiltered", defaultValue: "Nothing matches this filter.",
                                       comment: "Runs: no CI run for the selected filter (Failed, Running, Mine) or the branch / commit shown.")

    static func noRuns(filtered: Bool) -> String {
        filtered ? noMatchingRuns : noRunsYet
    }

    static func runsFilterTitle(_ filter: CodeRunsFilter) -> String {
        switch filter {
        case .all:
            return String(localized: "code.runs.filter.all", defaultValue: "All",
                          comment: "Runs: filter chip showing every CI run.")
        case .failed:
            return String(localized: "code.runs.filter.failed", defaultValue: "Failed",
                          comment: "Runs: filter chip showing the failed CI runs.")
        case .running:
            return String(localized: "code.runs.filter.running", defaultValue: "Running",
                          comment: "Runs: filter chip showing the CI runs running or queued.")
        case .mine:
            return String(localized: "code.runs.filter.mine", defaultValue: "Mine",
                          comment: "Runs: filter chip showing the CI runs the token's user started.")
        }
    }

    /// VoiceOver of the scope chips.
    static func branchScope(_ branch: String) -> String {
        String(localized: "code.runs.scope.branch", defaultValue: "Branch \(branch)",
               comment: "Runs, VoiceOver: the list only shows the runs of this branch. The placeholder is a branch name.")
    }

    static func commitScope(_ sha: String) -> String {
        String(localized: "code.runs.scope.commit", defaultValue: "Commit \(sha)",
               comment: "Runs, VoiceOver: the list only shows the runs of this commit. The placeholder is a short commit SHA.")
    }

    /// "push by r1b2ns", "PR #121 by mrocha" ("!121 by mrocha" on GitLab,
    /// the host's own merge request form), "manual", "scheduled"; `nil`
    /// when the host says neither what nor who.
    static func trigger(of run: CodePipelineRun, host: CodeHostKind) -> String? {
        let what: String?
        switch run.trigger {
        case .push?:
            what = String(localized: "code.runs.trigger.push", defaultValue: "push",
                          comment: "Runs: a CI run started by a push (lowercase, followed by “by <user>” when known).")
        case .pullRequest?:
            if let number = run.pullRequestNumber, host == .gitlab {
                // GitLab writes a merge request as "!121": no word to translate.
                what = host.pullRequestReference(number)
            } else if let number = run.pullRequestNumber {
                what = String(localized: "code.runs.trigger.pullRequestNumber", defaultValue: "PR #\(number)",
                              comment: "Runs: a CI run started by a pull / merge request. The placeholder is its number.")
            } else {
                what = String(localized: "code.runs.trigger.pullRequest", defaultValue: "PR",
                              comment: "Runs: a CI run started by a pull / merge request whose number is unknown.")
            }
        case .manual?:
            what = String(localized: "code.runs.trigger.manual", defaultValue: "manual",
                          comment: "Runs: a CI run started by hand (lowercase, followed by “by <user>” when known).")
        case .schedule?:
            return String(localized: "code.runs.trigger.scheduled", defaultValue: "scheduled",
                          comment: "Runs: a CI run started by a schedule (lowercase).")
        case .other?, nil:
            what = nil
        }
        guard let author = run.author, !author.isEmpty else { return what }
        guard let what else {
            return String(localized: "code.runs.trigger.byAuthor", defaultValue: "by \(author)",
                          comment: "Runs: who started a CI run, when what started it is unknown. The placeholder is a user name.")
        }
        return String(localized: "code.runs.trigger.by", defaultValue: "\(what) by \(author)",
                      comment: "Runs: what started a CI run and who. Arguments: push, PR #12 or manual; a user name.")
    }

    /// "1 running", the Runs row's value on the repository home.
    static func runningCount(_ count: Int) -> String {
        String(localized: "code.menu.runningCount", defaultValue: "\(count) running",
               comment: "Repository home: how many CI runs are running or queued, after the Runs / Pipelines row title.")
    }
}

extension CodeHostKind {

    /// The host's word for its CI runs: "Runs" (GitHub Actions),
    /// "Pipelines" (GitLab, Azure DevOps). The Runs screen's title.
    var runsTitle: String {
        switch self {
        case .github:
            return String(localized: "code.runs.title.runs", defaultValue: "Runs",
                          comment: "Runs: title of a GitHub repository's CI runs (GitHub Actions workflow runs).")
        case .gitlab, .azureDevOps:
            return String(localized: "code.runs.title.pipelines", defaultValue: "Pipelines",
                          comment: "Runs: title of a GitLab or Azure DevOps repository's CI runs (pipelines).")
        }
    }

    /// The repository home's row: "Runs (Actions)" on GitHub, "Pipelines"
    /// elsewhere.
    var runsMenuTitle: String {
        switch self {
        case .github:
            return String(localized: "code.menu.runs.actions", defaultValue: "Runs (Actions)",
                          comment: "Repository home: row opening a GitHub repository's CI runs. Keep “Actions”, GitHub's product name.")
        case .gitlab, .azureDevOps:
            return runsTitle
        }
    }

    /// Commits' entry next to the branch or tag: "Runs of This Branch" /
    /// "Runs of This Tag" (GitHub), "Pipelines of This …" elsewhere.
    func refRunsTitle(_ kind: CodeRefKind) -> String {
        switch (self, kind) {
        case (_, .branch):
            return branchRunsTitle
        case (.github, .tag):
            return String(localized: "code.commits.tagRuns", defaultValue: "Runs of This Tag",
                          comment: "Commits: button opening the CI runs of the tag shown (GitHub).")
        case (.gitlab, .tag), (.azureDevOps, .tag):
            return String(localized: "code.commits.tagPipelines", defaultValue: "Pipelines of This Tag",
                          comment: "Commits: button opening the CI pipelines of the tag shown (GitLab, Azure DevOps).")
        }
    }

    /// Commits' entry next to the branch: "Runs of This Branch" /
    /// "Pipelines of This Branch".
    var branchRunsTitle: String {
        switch self {
        case .github:
            return String(localized: "code.commits.branchRuns", defaultValue: "Runs of This Branch",
                          comment: "Commits: button opening the CI runs of the branch shown (GitHub).")
        case .gitlab, .azureDevOps:
            return String(localized: "code.commits.branchPipelines", defaultValue: "Pipelines of This Branch",
                          comment: "Commits: button opening the CI pipelines of the branch shown (GitLab, Azure DevOps).")
        }
    }
}
