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
