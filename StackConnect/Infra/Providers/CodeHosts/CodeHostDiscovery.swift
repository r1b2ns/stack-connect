import Foundation

// Plan `code-repositories-and-feed.md`: repository discovery, releases,
// contributors, README, issues / work items, the Activity feed, the inbox
// and push details. One protocol per capability, so a host that can't do
// something simply doesn't conform (`CodeHostKind.supports(_:)` says so
// without building a provider). The three adapters conform in
// `*+Discovery.swift`, `*+Issues.swift` and `*+Feed.swift`, the fake data
// mode in `FakeCodeHostProvider+Discovery.swift`. Reached only behind
// `FeatureFlags.allowsCodeDiscovery` / `allowsCodeIssues` / `allowsCodeFeed`
// (README, releases and contributors ride on `allowsCodeBrowsing`).
//
// Every throwing method throws `CodeHostError`.

// MARK: - Capabilities

/// What a host offers beyond browsing. The UI hides what a host can't do.
enum CodeHostDiscoveryCapability: String, CaseIterable, Hashable, Sendable {
    /// Stars, forks, license, website on the home (`CodeRepositoryInsightsReading`).
    case repositoryExtras
    case readme
    /// The Starred scope (`CodeRepositoryStarring`).
    case starredList
    /// The Watching scope (`CodeRepositoryWatching`). GitLab: partial, only
    /// among the projects the app already knows.
    case watchedList
    /// Search on the whole host (`CodeRepositorySearching`).
    case globalSearch
    case star
    case watch
    case fork
    case releases
    case contributors
    case issues
    case activityFeed
    case inbox
    case pushDetail
}

extension CodeHostKind {

    /// The capabilities of plan `code-repositories-and-feed.md` ("Host
    /// differences"): Azure DevOps has no stars, watching, global search,
    /// releases, contributors or activity feed.
    var discoveryCapabilities: Set<CodeHostDiscoveryCapability> {
        switch self {
        case .github, .gitlab:
            return Set(CodeHostDiscoveryCapability.allCases)
        case .azureDevOps:
            return [.readme, .fork, .issues, .inbox, .pushDetail]
        }
    }

    func supports(_ capability: CodeHostDiscoveryCapability) -> Bool {
        discoveryCapabilities.contains(capability)
    }

    /// GitLab knows only the watched projects among those the app already
    /// lists (no list endpoint).
    var watchedListIsPartial: Bool { self == .gitlab }
}

// MARK: - Repository

/// The repository home's header extras (GitHub, GitLab).
protocol CodeRepositoryInsightsReading: Sendable {
    var host: CodeHostKind { get }

    /// Stars, forks, license, website, and whether the token's user stars /
    /// watches it (best effort: `nil` when unreadable).
    func repositoryExtras(of repository: CodeRepository) async throws -> CodeRepositoryExtras
}

/// The README of a repository (every host).
protocol CodeReadmeReading: Sendable {
    var host: CodeHostKind { get }

    /// The README at `ref` (the default branch when `nil`); `nil` when the
    /// repository has none.
    func readme(of repository: CodeRepository, ref: String?) async throws -> CodeReadme?
}

/// The Starred scope (GitHub, GitLab).
protocol CodeRepositoryStarring: Sendable {
    var host: CodeHostKind { get }

    /// The repositories the token's user starred, most recently starred
    /// (GitHub) or active (GitLab) first, capped.
    func starredRepositories() async throws -> [CodeDiscoveredRepository]
}

/// The Watching scope (GitHub, GitLab partial).
protocol CodeRepositoryWatching: Sendable {
    var host: CodeHostKind { get }

    /// The repositories the token's user watches. GitHub lists them
    /// (`known` is ignored); GitLab has no list: it reads the notification
    /// level of each of `known` (capped) and keeps the `watch` ones.
    func watchedRepositories(among known: [CodeRepository]) async throws -> [CodeDiscoveredRepository]
}

/// Search on the whole host (GitHub, GitLab). Azure DevOps filters the
/// organization's list on device instead.
protocol CodeRepositorySearching: Sendable {
    var host: CodeHostKind { get }

    /// One page of results for `query`, in `sort` order. `cursor` is the
    /// previous page's `nextCursor`.
    func searchRepositories(_ query: String, sort: CodeRepositorySearchSort, cursor: String?) async throws -> CodePage<CodeDiscoveredRepository>
}

/// Releases (GitHub, GitLab).
protocol CodeReleaseReading: Sendable {
    var host: CodeHostKind { get }

    /// One page of releases, newest first, the latest marked.
    func releases(in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeRelease>

    /// The release of `tag`; `nil` when there's none.
    func release(tag: String, in repository: CodeRepository) async throws -> CodeRelease?
}

/// Contributors (GitHub, GitLab).
protocol CodeContributorReading: Sendable {
    var host: CodeHostKind { get }

    /// The top contributors by commits (one page).
    func contributors(in repository: CodeRepository) async throws -> [CodeContributor]
}

/// Star / unstar, watch / unwatch and fork (plan phase 4). Declared now;
/// no adapter conforms yet.
protocol CodeRepositoryDiscoveryWriting: Sendable {
    var host: CodeHostKind { get }

    func setStarred(_ starred: Bool, repository: CodeRepository) async throws
    func setWatching(_ watching: Bool, repository: CodeRepository) async throws

    /// Asks the host to fork `repository` into `namespace` (the token's
    /// user when `nil`) as `name`; the host creates it asynchronously and
    /// returns the new repository (maybe still importing).
    func fork(_ repository: CodeRepository, into namespace: String?, name: String?, defaultBranchOnly: Bool) async throws -> CodeRepository
}

// MARK: - Issues

/// Issues (GitHub, GitLab) and work items (Azure DevOps).
protocol CodeIssueReading: Sendable {
    var host: CodeHostKind { get }

    /// One page of issues narrowed by `filter`, most recently updated
    /// first; `viewer` is the token's user (assigned to me, mine). Pull
    /// requests are left out (GitHub lists them with issues).
    func issues(in repository: CodeRepository, filter: CodeIssueFilter, viewer: CodeHostUser?, cursor: String?) async throws -> CodePage<CodeIssue>

    /// The issue `number` in full: body, labels, assignees, sub-issues
    /// (GitHub) / child work items (Azure DevOps).
    func issueDetail(number: Int, in repository: CodeRepository) async throws -> CodeIssue

    /// The comments, oldest first (system notes left out).
    func issueComments(number: Int, in repository: CodeRepository) async throws -> [CodeIssueComment]
}

/// Create, edit, comment, close / reopen (plan phase 5). Declared now; no
/// adapter conforms yet. Writes need a token with issue write access (a
/// 403 is `.missingScope`: "This token only reads").
protocol CodeIssueWriting: Sendable {
    var host: CodeHostKind { get }

    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess
    func createIssue(_ draft: CodeIssueDraft, in repository: CodeRepository) async throws -> CodeIssue
    func editIssue(number: Int, _ edit: CodeIssueEdit, in repository: CodeRepository) async throws -> CodeIssue
    func addIssueComment(_ body: String, number: Int, in repository: CodeRepository) async throws -> CodeIssueComment
}

// MARK: - Feed

/// The Activity feed (GitHub; GitLab partial; not Azure DevOps).
protocol CodeActivityFeedReading: Sendable {
    var host: CodeHostKind { get }

    /// Recent events, newest first. GitHub reads what `viewer` received
    /// (people followed, watched repositories); GitLab reads the events of
    /// each of `repositories` (favorites / starred, capped).
    func activityFeed(viewer: CodeHostUser, repositories: [CodeRepository]) async throws -> [CodeFeedEvent]
}

/// The inbox: GitHub Notifications, GitLab To-Do, Azure DevOps Pending.
protocol CodeInboxReading: Sendable {
    var host: CodeHostKind { get }

    /// The items of `filter`, most recently updated first. Azure DevOps
    /// builds Pending from `repositories`' projects and `viewer`'s identity
    /// id (PRs waiting for your vote, your PRs, work items assigned to you,
    /// your failed builds). GitHub needs a classic token with
    /// `notifications`: a fine-grained token gets `.missingScope`.
    func inbox(filter: CodeInboxFilter, viewer: CodeHostUser?, repositories: [CodeRepository]) async throws -> [CodeInboxItem]
}

/// Mark read / done (plan phase 6). Declared now; no adapter conforms yet.
/// Azure DevOps has no read state and never conforms.
protocol CodeInboxWriting: Sendable {
    var host: CodeHostKind { get }

    func markRead(_ item: CodeInboxItem) async throws
    func markAllRead() async throws
}

/// The commits of a push (every host).
protocol CodePushReading: Sendable {
    var host: CodeHostKind { get }

    func pushDetail(_ reference: CodePushReference, in repository: CodeRepository) async throws -> CodePushDetail
}

// MARK: - Limits

/// The caps the discovery adapters share.
enum CodeDiscoveryLimits {
    /// Pages of 100 read for the watched / starred lists.
    static let listPages = 3
    /// GitLab: known projects whose notification level is read.
    static let watchedLookups = 30
    /// GitLab: projects whose events make the Activity feed.
    static let feedProjects = 10
    /// Events read per GitLab project.
    static let eventsPerProject = 30
    /// Items per page of search, releases and issues.
    static let pageSize = 30
    /// Azure DevOps: work item ids a WIQL query returns at most.
    static let workItemQueryTop = 200
    /// Azure DevOps: projects read for Pending.
    static let pendingProjects = 10
    /// Commits a push detail lists at most.
    static let pushCommits = 100
}

// MARK: - Factory

extension CodeHostProviderMaking {

    /// The provider of `credentials` as the capability `type`, or `nil`
    /// when its host doesn't offer it (it doesn't conform).
    func makeCapability<Capability>(_ type: Capability.Type, credentials: CodeHostCredentials) -> Capability? {
        makeProvider(credentials: credentials) as? Capability
    }

    /// `makeCapability(_:credentials:)` for `account`'s stored credentials;
    /// `nil` when they are gone from the Keychain.
    @MainActor
    func makeCapability<Capability>(_ type: Capability.Type, for account: AccountModel, keychain: KeyStorable) -> Capability? {
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return nil }
        return makeCapability(type, credentials: credentials)
    }
}
