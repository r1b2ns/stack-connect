import Foundation

/// Pull requests' rows (plan `now-tab.md` §6.2, D8): the open pull / merge
/// requests of the watched repositories, from the code host snapshots
/// (`NowCodeHostData`). Those that ask the token owner's review come first,
/// then the owner's own, then the others; newest first inside each (drafts
/// after the rest). The same pull request reached through two accounts shows
/// once, as the account that sees it awaiting review when there is one.
/// Each row opens the pull request (§4.2: its detail with code navigation,
/// its comments otherwise).
enum NowPullRequestsReader {

    static func rows(_ data: NowCodeHostData) -> [NowWidgetRow] {
        var best: [String: (rank: Int, row: NowWidgetRow)] = [:]
        for snapshot in data.snapshots {
            let user = data.users[snapshot.accountId]
            for pull in snapshot.pullRequests where pull.closure == nil {
                let role: NowPullRequestItem.Role
                if let user, pull.awaitsReview(from: user) {
                    role = .reviewRequested
                } else if let user, user.matches(pull.author) {
                    role = .mine
                } else {
                    role = .other
                }
                let item = NowPullRequestItem(pull: pull, repository: snapshot.repository, role: role)
                let key = "\(snapshot.repository.id)#\(pull.number)"
                let rank = rank(item)
                if let existing = best[key], existing.rank <= rank { continue }
                best[key] = (rank, NowWidgetRow(
                    id: "pull.\(snapshot.accountId).\(snapshot.repository.id).\(pull.number)",
                    date: pull.createdAt,
                    content: .pullRequest(item),
                    destination: .pullRequestComments(TodayPullRequestTarget(
                        repository: snapshot.repository, accountId: snapshot.accountId, number: pull.number, title: pull.title
                    ))
                ))
            }
        }
        return best.values.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.row.date != rhs.row.date { return (lhs.row.date ?? .distantPast) > (rhs.row.date ?? .distantPast) }
            return lhs.row.id < rhs.row.id
        }
        .map(\.row)
    }

    /// Review requested, mine, others; a draft after the ready ones of its
    /// group.
    private static func rank(_ item: NowPullRequestItem) -> Int {
        let base: Int
        switch item.role {
        case .reviewRequested: base = 0
        case .mine:            base = 2
        case .other:           base = 4
        }
        return base + (item.pull.isDraft ? 1 : 0)
    }
}
