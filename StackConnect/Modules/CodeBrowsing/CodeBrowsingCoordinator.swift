import SwiftUI

// MARK: - Navigation

/// Code navigation (plan `code-navigation.md`, flag `codeBrowsing`) pushes
/// on the first tab's `HomeCoordinator`, like the repository it starts from
/// (`HomeRoute.codeRepositoryDetail`, the repository home while the flag is
/// ON). The run card opens the existing run detail
/// (`navigateToPipelineRunDetail`).
extension HomeCoordinator {

    /// The CI runs, narrowed to `scope` (a branch, a commit) when given.
    func navigateToCodeRuns(repository: CodeRepository, account: AccountModel, scope: CodeRunsScope = .repository) {
        push(HomeRoute.codeRuns(repository: repository, account: account, scope: scope))
    }

    /// Branches; picking one sets `selection` (the home's ref).
    func navigateToCodeBranches(repository: CodeRepository, account: AccountModel, selection: CodeRefSelection) {
        push(HomeRoute.codeBranches(repository: repository, account: account, selection: selection))
    }

    /// Tags; picking one sets `selection` (the home's ref).
    func navigateToCodeTags(repository: CodeRepository, account: AccountModel, selection: CodeRefSelection) {
        push(HomeRoute.codeTags(repository: repository, account: account, selection: selection))
    }

    /// Releases, newest first (GitHub, GitLab).
    func navigateToCodeReleases(repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codeReleases(repository: repository, account: account))
    }

    /// One release: notes, files, tag.
    func navigateToCodeReleaseDetail(release: CodeRelease, repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codeReleaseDetail(release: release, repository: repository, account: account))
    }

    /// Contributors, by commits (GitHub, GitLab).
    func navigateToCodeContributors(repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codeContributors(repository: repository, account: account))
    }

    /// Repository Settings (repository home "…" menu).
    func navigateToCodeRepositorySettings(repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codeRepositorySettings(repository: repository, account: account))
    }

    /// Issues / work items (flag `codeIssues`).
    func navigateToCodeIssues(repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codeIssues(repository: repository, account: account))
    }

    /// One issue / work item, from its row (or the one just created).
    func navigateToCodeIssueDetail(issue: CodeIssue, repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codeIssueDetail(number: issue.number, issue: issue, repository: repository, account: account))
    }

    /// One issue / work item by number (a sub-issue).
    func navigateToCodeIssueDetail(number: Int, repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codeIssueDetail(number: number, issue: nil, repository: repository, account: account))
    }

    /// The README already read by the repository home, in full.
    func navigateToCodeReadme(_ readme: CodeReadme, repository: CodeRepository, account: AccountModel? = nil, ref: CodeRef? = nil) {
        push(HomeRoute.codeReadme(readme: readme, repository: repository, account: account, ref: ref))
    }

    /// The commits of `branch`, grouped by day.
    func navigateToCodeCommits(repository: CodeRepository, account: AccountModel, branch: String) {
        navigateToCodeCommits(repository: repository, account: account, ref: .branch(branch))
    }

    /// The commits of `ref`, a branch or a tag, grouped by day.
    func navigateToCodeCommits(repository: CodeRepository, account: AccountModel, ref: CodeRef) {
        push(HomeRoute.codeCommits(repository: repository, account: account, ref: ref))
    }

    /// The open pull / merge requests.
    func navigateToCodePullRequests(repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codePullRequests(repository: repository, account: account))
    }

    /// A commit's message, checks and changed files. `branch` is the branch
    /// it was reached from (a chip, and where its CI runs are looked for).
    func navigateToCodeCommitDetail(commit: CodeCommit, repository: CodeRepository, account: AccountModel, branch: String?) {
        push(HomeRoute.codeCommitDetail(commit: commit, repository: repository, account: account, branch: branch))
    }

    /// The diff of `file`, one of `commit`'s files (previous / next cycle
    /// through the others without popping).
    func navigateToCodeFileDiff(commit: CodeCommitDetail, file: CodeFileChange, repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codeFileDiff(commit: CodeLoadedCommit(commit), path: file.path, repository: repository, account: account))
    }
}

// MARK: - Route payload

/// A commit already read by the commit detail, handed to the diff route
/// with its files (and their patches, which can be thousands of lines).
/// Compared and hashed by SHA only, so the navigation path never hashes the
/// patches.
struct CodeLoadedCommit: Hashable, Sendable {
    let detail: CodeCommitDetail

    init(_ detail: CodeCommitDetail) {
        self.detail = detail
    }

    static func == (lhs: CodeLoadedCommit, rhs: CodeLoadedCommit) -> Bool {
        lhs.detail.sha == rhs.detail.sha
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(detail.sha)
    }
}

// MARK: - Commit tap

/// What a commit row does when tapped (`CodeCommitButton`): with
/// `codeBrowsing` ON the commit detail, OFF the commit on its host (as
/// before phase 3); nothing without a safe web page.
enum CodeCommitTapAction: Equatable {
    case detail
    case web(URL)
    case none

    init(commit: CodeCommit, featureFlags: FeatureFlags) {
        if featureFlags.allowsCodeBrowsing {
            self = .detail
        } else if let url = CodeHostWebURL.sanitized(commit.webURL) {
            self = .web(url)
        } else {
            self = .none
        }
    }
}
