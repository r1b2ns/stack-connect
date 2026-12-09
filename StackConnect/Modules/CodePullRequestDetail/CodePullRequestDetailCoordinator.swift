import SwiftUI

// MARK: - Navigation

/// Pull request reviews (plan `pull-request-reviews.md`, no flag of its own:
/// on with `codeBrowsing`, `FeatureFlags.allowsCodePullRequestReviews`) push
/// on the first tab's `HomeCoordinator`, like the rest of code navigation.
/// The detail's checks card opens the run detail or the Runs list scoped to
/// the head commit.
///
/// The "Files Changed" row pushes the changed files and their diffs
/// (`CodePullRequestFilesCoordinator.swift`, phase 3), carrying the
/// detail's review state.
///
/// The review (phase 4) and the merge (phase 5) are sheets, no route: the
/// review sheet is presented by the screen whose Review button opened it
/// (the detail's `CodePullRequestActionsBar`, the files' and diff's
/// `CodeReviewPendingBar`; `View.codeReviewSheet(review:presenterId:onOpenComment:)`);
/// a pending comment tapped in it opens its file's diff.
extension HomeCoordinator {

    /// The pull / merge request detail: header, checks, reviewers,
    /// description and conversation.
    func navigateToCodePullRequestDetail(pull: CodePullRequest, repository: CodeRepository, account: AccountModel) {
        push(HomeRoute.codePullRequestDetail(pull: pull, repository: repository, account: account))
    }

    /// Today's pull request cards (comments, merged, opened): the pull
    /// request detail with code navigation, else the read-only comments
    /// screen as before (`HomeRoute.pullRequest(target:account:featureFlags:)`).
    func navigateToPullRequest(target: TodayPullRequestTarget, account: AccountModel, featureFlags: FeatureFlags = .shared) {
        push(HomeRoute.pullRequest(target: target, account: account, featureFlags: featureFlags))
    }
}

extension HomeRoute {

    /// Where Today opens a pull request: with `allowsCodePullRequestReviews`
    /// the pull request detail (it reads the pull request from the host),
    /// else `PullRequestComments` (from the stored snapshot), as before.
    static func pullRequest(target: TodayPullRequestTarget, account: AccountModel, featureFlags: FeatureFlags) -> HomeRoute {
        guard featureFlags.allowsCodePullRequestReviews else {
            return .pullRequestComments(target: target, account: account)
        }
        return .codePullRequestDetail(pull: target.pullRequestSeed, repository: target.repository, account: account)
    }
}

extension TodayPullRequestTarget {

    /// What the detail shows until it has read the pull request: its
    /// number and the title Today knew.
    var pullRequestSeed: CodePullRequest {
        CodePullRequest(number: number, title: title ?? repository.host.pullRequestReference(number), author: nil,
                        createdAt: nil, webURL: nil, isDraft: false, sourceBranch: nil, targetBranch: nil)
    }
}

// MARK: - Pull request tap

/// What a pull request row does when tapped (`CodePullRequestButton`): with
/// pull request reviews (`codeBrowsing` ON) the pull request detail, OFF the
/// pull request on its host, as before; nothing without a safe web page.
enum CodePullRequestTapAction: Equatable {
    case detail
    case web(URL)
    case none

    init(pull: CodePullRequest, featureFlags: FeatureFlags) {
        if featureFlags.allowsCodePullRequestReviews {
            self = .detail
        } else if let url = CodeHostWebURL.sanitized(pull.webURL) {
            self = .web(url)
        } else {
            self = .none
        }
    }
}
