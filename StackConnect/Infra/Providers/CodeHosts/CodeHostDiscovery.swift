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

/// Star / unstar, watch / unwatch and fork (plan phase 4). GitHub and
/// GitLab do all three; Azure DevOps only forks (inside the organization,
/// into one of its projects): its `setStarred` / `setWatching` throw
/// `.actionRejected`, and the home never offers them
/// (`CodeHostKind.supports(.star)` / `.watch`). Writes need a token that
/// writes (GitHub classic `public_repo` / `repo`, fine-grained Starring /
/// Watching / Administration; GitLab `api`; Azure DevOps Code read & write):
/// a 403 is `.missingScope` ("This token only reads").
protocol CodeRepositoryDiscoveryWriting: Sendable {
    var host: CodeHostKind { get }

    func setStarred(_ starred: Bool, repository: CodeRepository) async throws
    func setWatching(_ watching: Bool, repository: CodeRepository) async throws

    /// Where `repository` can be forked: the token user's account first
    /// (GitHub, GitLab), then the organizations / groups / projects.
    func forkDestinations(for repository: CodeRepository) async throws -> [CodeForkDestination]

    /// Asks the host to fork `repository` into `namespace` (the token's
    /// user when `nil`; an Azure DevOps project id, required there) as
    /// `name` (the repository's own name when `nil`), with only the default
    /// branch when `defaultBranchOnly` (GitHub, GitLab). The host creates it
    /// asynchronously and returns the new repository (maybe still
    /// importing): poll `forkReadiness(of:)` (`CodeForkWaiter`).
    func fork(_ repository: CodeRepository, into namespace: String?, name: String?, defaultBranchOnly: Bool) async throws -> CodeRepository

    /// Whether the fork `fork(…)` returned is ready.
    func forkReadiness(of fork: CodeRepository) async throws -> CodeForkReadiness
}

/// Polls `CodeRepositoryDiscoveryWriting.forkReadiness(of:)` until the fork
/// is ready, waiting `delays` between reads. A fork still creating once the
/// delays run out is handed back as it is (the host keeps going; its home
/// says so when opened too early). `.failed` throws `.actionRejected`. A
/// read that fails (a 404 while GitHub creates it is `.creating`, not an
/// error) is retried like `.creating`, except a missing scope.
struct CodeForkWaiter: Sendable {

    /// About a minute in all.
    var delays: [Duration] = [.seconds(1), .seconds(2), .seconds(2), .seconds(3), .seconds(3),
                              .seconds(5), .seconds(5), .seconds(5), .seconds(10), .seconds(10), .seconds(15)]

    func waitUntilReady(_ fork: CodeRepository, writer: any CodeRepositoryDiscoveryWriting) async throws -> CodeRepository {
        for delay in [Duration.zero] + delays {
            if delay > .zero {
                try await Task.sleep(for: delay)
            }
            do {
                switch try await writer.forkReadiness(of: fork) {
                case .ready(let ready): return ready
                case .creating:         continue
                case .failed:           throw CodeHostError.actionRejected
                }
            } catch let error as CodeHostError where error == .actionRejected || error == .missingScope || error == .invalidToken {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                Log.print.notice("[CodeFork] Readiness read failed: \(CodeHostError.from(error).category, privacy: .public)")
            }
        }
        Log.print.notice("[CodeFork] Fork still creating after the last poll")
        return fork
    }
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

/// Create, edit, comment, close / reopen (plan phase 5). Writes need a
/// token with issue write access: GitHub classic `public_repo` / `repo`,
/// fine-grained "Issues: Read and write"; GitLab `api`; Azure DevOps "Work
/// Items: Read & write". A 403 (Azure DevOps: 401) is `.missingScope`
/// ("This token only reads"). The screens don't probe up front: the first
/// refused write tells (`CodeHostWriteAccessCache.issues`).
protocol CodeIssueWriting: Sendable {
    var host: CodeHostKind { get }

    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess

    /// Creates `draft` (Azure DevOps: a work item of `draft.workItemType`,
    /// "Bug" when `nil`) and returns it as the host stored it.
    func createIssue(_ draft: CodeIssueDraft, in repository: CodeRepository) async throws -> CodeIssue

    /// Changes what `edit` sets (title, body, labels, assignees, state with
    /// its close reason) and returns the issue as it is now. Azure DevOps
    /// moves the work item to its process's closed / new state.
    func editIssue(number: Int, _ edit: CodeIssueEdit, in repository: CodeRepository) async throws -> CodeIssue

    func addIssueComment(_ body: String, number: Int, in repository: CodeRepository) async throws -> CodeIssueComment

    /// The labels a new issue can take (one page); Azure DevOps tags are
    /// free text: none offered.
    func issueLabels(in repository: CodeRepository) async throws -> [CodeLabel]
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

/// Mark read / done (plan phase 6): GitHub `PATCH /notifications/threads/{id}`
/// and `PUT /notifications`, GitLab `POST /todos/:id/mark_as_done` and
/// `POST /todos/mark_as_done`. Azure DevOps has no read state (an item leaves
/// Pending when the viewer acts on it) and never conforms. A token that
/// can't write gets `.missingScope` (GitLab `read_api`).
protocol CodeInboxWriting: Sendable {
    var host: CodeHostKind { get }

    func markRead(_ item: CodeInboxItem) async throws
    func markAllRead() async throws
}

/// Mute a thread: no more notifications for it (GitHub only:
/// `PUT /notifications/threads/{id}/subscription` with `ignored`).
protocol CodeInboxMuting: Sendable {
    var host: CodeHostKind { get }

    func mute(_ item: CodeInboxItem) async throws
}

extension CodeHostKind {

    /// The inbox has a read state (mark read, read all, unread dots):
    /// GitHub and GitLab, not Azure DevOps.
    var inboxHasReadState: Bool { self != .azureDevOps }

    /// A thread can be muted (GitHub).
    var supportsInboxMute: Bool { self == .github }
}

/// A repository by its full path, for a feed item naming one the account
/// doesn't list (a fork's home, a watched repository of another owner).
protocol CodeRepositoryLookup: Sendable {
    var host: CodeHostKind { get }

    /// The repository at `path` ("owner/name", "group/sub/name",
    /// "organization/project/repository"); `.notFound` when the token can't
    /// see it.
    func repository(path: String) async throws -> CodeRepository
}

/// A release by the host's id (GitHub notifications name a release by id).
protocol CodeReleaseLookup: Sendable {
    var host: CodeHostKind { get }

    /// The release `id`; `nil` when it's gone.
    func release(id: String, in repository: CodeRepository) async throws -> CodeRelease?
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
