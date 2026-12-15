#if DEBUG
import Foundation

/// The catalog's pull requests merged this session (`FakeReviewStore`): the
/// fake story has nothing closed before, as on the prototype's empty chip.
extension FakeCodeHostProvider: CodeClosedPullRequestReading {

    func recentlyClosedPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        let merged = await FakeReviewStore.shared.mergedNumbers(host: host, repositoryId: repository.id)
        return try entry(repository).pullRequests
            .filter { merged.contains($0.number) }
            .map { pull in
                var closed = pull
                closed.closure = .merged
                closed.closedAt = clock.now
                closed.requestedReviewers = []
                return closed
            }
    }
}
#endif
