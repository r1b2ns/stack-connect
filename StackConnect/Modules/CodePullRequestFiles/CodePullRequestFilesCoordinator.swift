import SwiftUI

// MARK: - Navigation

/// Pull request reviews, phase 3 (plan `pull-request-reviews.md`, Files
/// board): the detail's "Files Changed" row pushes the changed files, a file
/// pushes its diff (previous / next cycle through the others without
/// popping). Both screens share the detail's `CodePullRequestReviewViewModel`
/// (files, viewed marks, pending comments, threads), carried by the route.
extension HomeCoordinator {

    /// The changed files of the pull request `review` stands for.
    func navigateToCodePullRequestFiles(review: CodePullRequestReviewViewModel) {
        push(HomeRoute.codePullRequestFiles(review: CodeLoadedPullRequest(review)))
    }

    /// The diff of the file at `path`, one of `review`'s files.
    func navigateToCodePullRequestFileDiff(review: CodePullRequestReviewViewModel, path: String) {
        push(HomeRoute.codePullRequestFileDiff(review: CodeLoadedPullRequest(review), path: path))
    }
}

// MARK: - Route payload

/// A pull request already read by its detail, with its review state, handed
/// to the files and diff routes. Compared and hashed by identity (like
/// `CodeRefSelection`): the pushed screens act on the detail's own review
/// state, and the navigation path never hashes the files or their patches.
struct CodeLoadedPullRequest: Hashable {
    let review: CodePullRequestReviewViewModel

    init(_ review: CodePullRequestReviewViewModel) {
        self.review = review
    }

    static func == (lhs: CodeLoadedPullRequest, rhs: CodeLoadedPullRequest) -> Bool {
        lhs.review === rhs.review
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(review))
    }
}
