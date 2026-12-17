import Foundation

/// Pull requests' rows (plan `now-tab.md` §6.2, D8): the open pull / merge
/// requests of the watched repositories, from the code host snapshots
/// (`NowCodeHostData`), newest first (by creation date, ties by row id). Each
/// row keeps its role (awaiting the token owner's review, the owner's own,
/// other), which the row marks. The same pull request reached through two
/// accounts shows once, as the account that sees it awaiting review when
/// there is one (the role rank only picks that copy).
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
                    accountId: snapshot.accountId,
                    content: .pullRequest(item),
                    destination: .pullRequestComments(TodayPullRequestTarget(
                        repository: snapshot.repository, accountId: snapshot.accountId, number: pull.number, title: pull.title
                    ))
                ))
            }
        }
        return best.values.sorted { lhs, rhs in
            if lhs.row.date != rhs.row.date { return (lhs.row.date ?? .distantPast) > (rhs.row.date ?? .distantPast) }
            return lhs.row.id < rhs.row.id
        }
        .map(\.row)
    }

    /// Which copy of a pull request seen through two accounts survives:
    /// review requested, mine, others; a draft after a ready one.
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
