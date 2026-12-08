import SwiftUI

// MARK: - Navigation

/// The PR comments screen is pushed on the first tab's `HomeCoordinator`
/// (Today's comment cards and All activity, plan `today.md` §8). From it, the
/// checks row opens the source branch's latest run
/// (`navigateToPipelineRunDetail`); the pull request itself opens on its host
/// in the browser.
extension HomeCoordinator {

    func navigateToPullRequestComments(target: TodayPullRequestTarget, account: AccountModel) {
        push(HomeRoute.pullRequestComments(target: target, account: account))
    }
}
