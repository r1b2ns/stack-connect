import SwiftUI

// MARK: - Navigation

/// Code navigation (plan `code-navigation.md`, flag `codeBrowsing`) pushes
/// on the first tab's `HomeCoordinator`, like the repository it starts from
/// (`HomeRoute.codeRepositoryDetail`, the repository home while the flag is
/// ON). The run card opens the existing run detail
/// (`navigateToPipelineRunDetail`).
extension HomeCoordinator {

    /// Branches; picking one sets `selection` (the home's branch).
    func navigateToCodeBranches(repository: CodeRepository, account: AccountModel, selection: CodeBranchSelection) {
        push(HomeRoute.codeBranches(repository: repository, account: account, selection: selection))
    }

    /// The commits of `branch`, grouped by day.
    func navigateToCodeCommits(repository: CodeRepository, account: AccountModel, branch: String) {
        push(HomeRoute.codeCommits(repository: repository, account: account, branch: branch))
    }

    /// The open pull / merge requests.
    func navigateToCodePullRequests(repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codePullRequests(repository: repository, account: account))
    }
}
