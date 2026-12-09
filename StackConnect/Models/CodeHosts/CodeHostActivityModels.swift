import Foundation

// MARK: - Comment

/// A comment on a pull / merge request of a watched repository (plan
/// `today.md` §6.3, phase 3): a GitHub issue (conversation) or review (diff)
/// comment, a GitLab merge request note (system notes left out) or an Azure
/// DevOps pull request thread comment (system threads left out). Stored by
/// the sync in `CodeHostRepositorySnapshot.comments`; read only (plan §11
/// default 4).
struct CodeComment: Codable, Identifiable, Hashable, Sendable {
    /// The most of a body kept: a card shows a few lines, the PR comments
    /// screen the start of the comment ("Open in …" for the rest).
    static let excerptLimit = 1_000

    /// Unique in its repository, stable across syncs: "issue.<id>",
    /// "review.<id>" (GitHub), "note.<id>" (GitLab),
    /// "thread.<pr>.<thread>.<comment>" (Azure DevOps).
    let id: String
    /// The pull / merge request it belongs to (GitHub `number`, GitLab
    /// `iid`, Azure DevOps `pullRequestId`).
    let pullRequestNumber: Int
    /// A login (GitHub, GitLab) or a display name (Azure DevOps).
    var author: String?
    /// The start of the body (`excerptLimit`), trimmed.
    var body: String
    /// The file a review (diff) comment is on, when it is one.
    var filePath: String?
    var line: Int?
    var createdAt: Date
    var webURL: URL?

    /// A comment on a line of the diff rather than on the conversation.
    var isReviewComment: Bool { filePath != nil }

    /// "Sources/App.swift:42", "Sources/App.swift", or `nil`.
    var location: String? {
        guard let filePath, !filePath.isEmpty else { return nil }
        guard let line else { return filePath }
        return "\(filePath):\(line)"
    }

    /// `raw` trimmed and cut at `excerptLimit` (with an ellipsis).
    static func excerpt(_ raw: String?) -> String {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > excerptLimit else { return text }
        return String(text.prefix(excerptLimit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}

// MARK: - Activity event

/// What happened on a watched repository (plan `today.md` §6.3, phase 3).
enum CodeActivityKind: String, Codable, Hashable, Sendable, CaseIterable {
    /// Commits pushed to a branch.
    case push
    /// A pull / merge request merged (GitHub `merged`, GitLab `accepted`,
    /// Azure DevOps a completed pull request).
    case merge
    /// A pull / merge request opened.
    case pullRequestOpened
    /// A tag pushed.
    case tag
    /// A release published (GitHub).
    case release
    /// A comment on a pull / merge request. Today's cards take comments from
    /// `CodeHostProviding.pullRequestComments` (grouped per pull request);
    /// these events are kept for completeness only.
    case comment
}

/// One event of a watched repository's activity: a GitHub repository event,
/// a GitLab project event, an Azure DevOps push or completed pull request.
/// Stored by the sync in `CodeHostRepositorySnapshot.events`.
struct CodeActivityEvent: Codable, Identifiable, Hashable, Sendable {
    /// Unique in its repository, stable across syncs.
    let id: String
    let kind: CodeActivityKind
    /// Who did it: a login (GitHub, GitLab) or a display name (Azure DevOps).
    var actor: String?
    /// The branch (push, merge target) or tag (tag, release), without
    /// `refs/heads/` / `refs/tags/`.
    var ref: String?
    /// The pull request's title, the release's name or the pushed commit's
    /// title, when known. GitHub's trimmed payloads often lack a pull
    /// request's title: the sync fills it from the stored pull requests.
    var title: String?
    /// The pull / merge request's number (merge, opened, comment).
    var number: Int?
    var date: Date
    var webURL: URL?
    /// Commits in a push, when the host says (GitLab). GitHub's trimmed
    /// payloads and Azure DevOps' pushes list don't: the card says "pushed
    /// to <branch>" without a count.
    var commitCount: Int? = nil
}

// MARK: - Lenient decoding

/// One element of a JSON array decoded on its own: an element of an
/// unexpected shape (a host's new event type, a trimmed payload) becomes
/// `nil` instead of failing the whole page.
struct CodeHostLossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

extension CodeHostError {

    /// The token, the connection or the host's limits: nothing else of the
    /// account would work either, so a listing stops (and the sync fails the
    /// account) instead of skipping one item.
    var isAccountWide: Bool {
        switch self {
        case .invalidToken, .rateLimited, .offline, .network, .organizationNotFound, .instanceNotFound:
            return true
        case .missingScope, .notFound, .server, .invalidResponse, .actionRejected:
            return false
        }
    }
}
