import Foundation

// MARK: - Repository

/// A source repository of a code host account, normalized across GitHub,
/// GitLab and Azure DevOps (plan `projects.md` §9, phase 5). Persisted in the
/// account's repository cache (`CodeRepositoryListCache`), never with a token.
struct CodeRepository: Codable, Identifiable, Hashable, Sendable {
    let host: CodeHostKind
    /// The host's own identifier: GitHub's numeric id, GitLab's project id,
    /// Azure DevOps' repository GUID. GitLab and Azure DevOps API calls use it.
    let externalId: String
    /// The full path as the host names it, the path of a
    /// `LinkedItemRef.repository` link: "owner/name" (GitHub),
    /// "group/subgroup/name" (GitLab), "organization/project/repository"
    /// (Azure DevOps).
    let fullPath: String
    let name: String
    /// The branch name without `refs/heads/` ("main"). `nil` for an empty
    /// repository.
    var defaultBranch: String?
    var webURL: URL?
    var visibility: CodeRepositoryVisibility
    var lastActivityAt: Date?
    var summary: String?

    /// Stable across hosts and accounts of the same host.
    var id: String { "\(host.rawValue):\(fullPath)" }

    /// The `RecordAnnotation.storageKey` of a repository's favorite and
    /// archived flags (`CodeRepositoryAnnotationStore`). A repository isn't a
    /// `NormalizedRecord` (it lives in its account's `CodeRepositoryListCache`),
    /// but its annotations share the annotation store, apart from the cache,
    /// so a sync or a cache purge never wipes them. Must never change once
    /// shipped.
    static let storageKey = "code.repository"

    /// The annotation's record id: `id` scoped by the account ("<accountId>.
    /// github:owner/name"), since two accounts of the same host see the same
    /// `id` and each keeps its own flags.
    func annotationRecordId(accountId: String) -> String {
        "\(accountId).\(id)"
    }

    /// "owner" / "group/subgroup" / "organization/project": everything before
    /// the name.
    var namespace: String {
        let components = fullPath.split(separator: "/")
        return components.dropLast().joined(separator: "/")
    }

    /// The reference a project link stores (phase 5b).
    func linkedItemRef(accountId: String) -> LinkedItemRef {
        .repository(accountId: accountId, host: host, path: fullPath)
    }
}

enum CodeRepositoryVisibility: String, Codable, Hashable, Sendable {
    case `public`
    case `private`
    /// GitLab and GitHub Enterprise: visible to every signed-in user.
    case `internal`
}

// MARK: - Pipeline run

/// Where a pipeline run is.
enum CodePipelineState: String, Codable, Hashable, Sendable {
    case queued
    case running
    case completed
}

/// How a completed run ended.
enum CodePipelineConclusion: String, Codable, Hashable, Sendable {
    case succeeded
    case failed
    case cancelled
    case skipped
    /// Neither green nor red: GitHub `neutral` / `action_required`, GitLab
    /// `manual`, Azure DevOps `partiallySucceeded`.
    case neutral
}

/// The latest CI run of a branch: a GitHub Actions workflow run, a GitLab
/// pipeline or an Azure DevOps build.
struct CodePipelineRun: Codable, Identifiable, Hashable, Sendable {
    let id: String
    /// The workflow / definition name, when the host gives one.
    var name: String?
    var branch: String?
    var commitSHA: String?
    var state: CodePipelineState
    /// `nil` until `state` is `.completed`.
    var conclusion: CodePipelineConclusion?
    /// The host's own words, kept for the detail ("in_progress", "manual").
    var rawStatus: String
    var startedAt: Date?
    var finishedAt: Date?
    var webURL: URL?

    /// The one status a pill shows.
    var status: CodePipelineStatus {
        switch state {
        case .queued:  return .queued
        case .running: return .running
        case .completed:
            switch conclusion {
            case .succeeded?: return .succeeded
            case .failed?:    return .failed
            case .cancelled?: return .cancelled
            case .skipped?:   return .skipped
            case .neutral?, nil: return .neutral
            }
        }
    }
}

/// `CodePipelineRun.status`: state and conclusion folded into one value.
enum CodePipelineStatus: String, Codable, Hashable, Sendable {
    case queued, running, succeeded, failed, cancelled, skipped, neutral
}

// MARK: - Pull / merge request

/// An open GitHub pull request, GitLab merge request or Azure DevOps pull
/// request.
struct CodePullRequest: Codable, Identifiable, Hashable, Sendable {
    /// The number people see: GitHub `number`, GitLab `iid`, Azure DevOps
    /// `pullRequestId`.
    let number: Int
    var title: String
    var author: String?
    var createdAt: Date?
    var webURL: URL?
    var isDraft: Bool
    var sourceBranch: String?
    var targetBranch: String?

    var id: Int { number }
}

/// How many pull / merge requests are open, read from a single page.
struct CodePullRequestCount: Codable, Hashable, Sendable {
    /// The size of the one page read.
    static let pageSize = 100

    let count: Int
    /// The page was full (or the host said there's another): at least
    /// `count`, shown as "100+".
    var isLowerBound: Bool

    /// The count of one page of `pageSize`: a lower bound when the page is
    /// full or the host names a next page.
    static func page(count: Int, hasNextPage: Bool = false) -> CodePullRequestCount {
        CodePullRequestCount(count: count, isLowerBound: hasNextPage || count >= pageSize)
    }

    /// "12", or "100+" for a lower bound.
    var text: String {
        Self.text(count, isLowerBound: isLowerBound)
    }

    static func text(_ count: Int, isLowerBound: Bool) -> String {
        isLowerBound ? "\(count)+" : "\(count)"
    }
}

// MARK: - Tag and commit

struct CodeTag: Codable, Identifiable, Hashable, Sendable {
    /// Without `refs/tags/` ("v2.6.0").
    let name: String
    /// The commit the tag points to (peeled for annotated tags).
    var commitSHA: String?
    /// When the host gives it (GitLab); `nil` on GitHub and Azure DevOps.
    var date: Date?

    var id: String { name }
}

struct CodeCommit: Codable, Identifiable, Hashable, Sendable {
    let sha: String
    /// The first line of the message.
    var title: String
    var author: String?
    var date: Date?
    var webURL: URL?

    var id: String { sha }
}

// MARK: - Web pages

/// The web pages a code host's JSON names (`html_url`, `web_url`,
/// `remoteUrl`, `_links.web.href`): kept only as http(s) URLs with a host, so
/// the app never opens `tel:`, `sms:`, `javascript:` or another app's custom
/// scheme from what a host (or anything posing as one) answered.
enum CodeHostWebURL {

    /// `raw` as an http(s) URL with a host, else `nil`.
    static func parse(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        return sanitized(URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// `url` when it is an http(s) URL with a host, else `nil`.
    static func sanitized(_ url: URL?) -> URL? {
        guard let url, isWebPage(url) else { return nil }
        return url
    }

    static func isWebPage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return false }
        return true
    }
}

// MARK: - User

/// Who the token belongs to, read when the token is validated.
struct CodeHostUser: Codable, Hashable, Sendable {
    /// The login (GitHub, GitLab) or the organization (Azure DevOps).
    let login: String
    var displayName: String?

    /// The account name the wizard proposes.
    var suggestedAccountName: String {
        guard let displayName, !displayName.isEmpty else { return login }
        return displayName
    }
}

// MARK: - Host

extension CodeHostKind {

    /// The account provider of this host.
    var providerType: ProviderType {
        switch self {
        case .github:      return .github
        case .gitlab:      return .gitlab
        case .azureDevOps: return .azureDevOps
        }
    }

    var displayName: String {
        switch self {
        case .github:      return "GitHub"
        case .gitlab:      return "GitLab"
        case .azureDevOps: return "Azure DevOps"
        }
    }

    /// "Pull Requests" or "Merge Requests", the host's own word.
    var pullRequestsTitle: String {
        switch self {
        case .gitlab:
            return String(localized: "Merge Requests", comment: "Code host: GitLab's name for pull requests (section title).")
        case .github, .azureDevOps:
            return String(localized: "Pull Requests", comment: "Code host: GitHub and Azure DevOps pull requests (section title).")
        }
    }
}
