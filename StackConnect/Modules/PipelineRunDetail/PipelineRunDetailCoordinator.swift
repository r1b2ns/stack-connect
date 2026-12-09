import SwiftUI

// MARK: - Navigation

/// The run detail is pushed on the first tab's `HomeCoordinator` (Today's
/// cards, plan `today.md` §8). It opens nothing else in the app: the run's
/// page on its host opens in the browser.
extension HomeCoordinator {

    func navigateToPipelineRunDetail(run: CodePipelineRun, repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.pipelineRunDetail(run: run, repository: repository, account: account))
    }
}
