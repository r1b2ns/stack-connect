import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeFeedViewModelProtocol: ObservableObject {
    var uiState: CodeFeedUiState { get set }
    /// First appearance only: the Activity (GitHub, GitLab) and the inbox.
    func load() async
    /// Pull to refresh: both again, honoring the host's poll interval.
    func refresh() async
    func selectTab(_ tab: CodeFeedTab)
    func selectActivityFilter(_ filter: CodeFeedActivityFilter)
    /// An inbox chip: the inbox again when the host query changes.
    func selectInboxChip(_ chip: CodeFeedInboxChip) async
    /// An Activity row: its destination (plan tap map).
    func open(_ event: CodeFeedEvent, navigator: CodeFeedNavigating) async
    /// An inbox row: its destination, and the thread marked read where the
    /// host keeps a read state.
    func open(_ item: CodeInboxItem, navigator: CodeFeedNavigating) async
    /// The swipe's Mark as Read / Done.
    func markRead(_ item: CodeInboxItem) async
    /// "Read All" / "Mark All Done".
    func markAllRead() async
    /// The swipe's Mute (GitHub).
    func mute(_ item: CodeInboxItem) async
    /// "Update Token" on the unavailable card (fine-grained GitHub token).
    func updateToken()
    /// The read-only sheet's buttons and the token wizard.
    func closeReadOnlySheet(updateToken: Bool)
    func readOnlySheetDidDismiss()
    func tokenUpdateDidFinish() async
}

/// Where a feed tap goes: `HomeCoordinator` pushes the route, the
/// environment's `openURL` opens a web page.
@MainActor
protocol CodeFeedNavigating {
    func show(_ route: HomeRoute)
    func openWeb(_ url: URL)
}

extension Notification.Name {
    /// The inbox's unread count changed (read, read all, mute, a reload):
    /// `object` is the account id, `userInfo["unread"]` the count. The
    /// repository list's bell follows it.
    static let codeInboxDidChange = Notification.Name("CodeInboxDidChange")
}

// MARK: - Tabs and chips

enum CodeFeedTab: String, CaseIterable, Hashable, Sendable {
    case activity
    case inbox
}

/// The Activity chips (Feed board): All, Pull requests (with pushes, as on
/// the board), Releases, Stars and forks.
enum CodeFeedActivityFilter: String, CaseIterable, Hashable, Sendable {
    case all
    case pullRequests
    case releases
    case starsAndForks

    func matches(_ event: CodeFeedEvent) -> Bool {
        switch self {
        case .all:           return true
        case .pullRequests:  return event.category == .pullRequests || event.kind == .push
        case .releases:      return event.category == .releases
        case .starsAndForks: return event.category == .starsAndForks
        }
    }
}

/// The inbox chips, per host (Feed board): GitHub Unread · Participating ·
/// All; GitLab Pending · All; Azure DevOps All · Review · My PRs · Work items
/// · Builds (filtered on device).
enum CodeFeedInboxChip: String, CaseIterable, Hashable, Sendable {
    case unread
    case participating
    case all
    case review
    case myPullRequests
    case workItems
    case builds

    static func chips(for host: CodeHostKind) -> [CodeFeedInboxChip] {
        switch host {
        case .github:      return [.unread, .participating, .all]
        case .gitlab:      return [.unread, .all]
        case .azureDevOps: return [.all, .review, .myPullRequests, .workItems, .builds]
        }
    }

    /// What the host is asked for.
    var query: CodeInboxFilter {
        switch self {
        case .unread:        return .unread
        case .participating: return .participating
        case .all, .review, .myPullRequests, .workItems, .builds: return .all
        }
    }

    func matches(_ item: CodeInboxItem) -> Bool {
        switch self {
        case .unread:         return item.isUnread
        case .participating:  return item.reason.isParticipating
        case .all:            return true
        case .review:         return item.reason == .reviewRequested
        case .myPullRequests: return item.reason == .author
        case .workItems:      return item.subjectKind == .issue
        case .builds:         return item.subjectKind == .run
        }
    }
}

// MARK: - UiState

struct CodeFeedUiState {
    var account: AccountModel
    let host: CodeHostKind
    var tab: CodeFeedTab
    var activityFilter: CodeFeedActivityFilter = .all
    var inboxChip: CodeFeedInboxChip

    var events: [CodeFeedEvent] = []
    var isLoadingActivity = false
    var hasLoadedActivity = false
    var activityError: String?
    /// GitLab: no favorite or starred project to read events from.
    var hasNoActivityProjects = false

    /// The items of the chip's host query, newest first.
    var inboxItems: [CodeInboxItem] = []
    var isLoadingInbox = false
    var hasLoadedInbox = false
    var inboxError: String?
    /// GitHub with a fine-grained token: notifications can't be read.
    var isInboxUnavailable = false
    /// The unread items (GitHub, GitLab) or every pending item (Azure
    /// DevOps); `nil` until known.
    var unreadCount: Int?

    /// The item whose destination is being read (its row shows a spinner).
    var openingId: String?
    var toast: ToastMessage?
    /// "This token only reads" (mark read with a token that can't) and the
    /// token wizard (also the unavailable card's Update Token).
    var readOnlyFlow = CodeReadOnlyTokenFlow()

    init(account: AccountModel, host: CodeHostKind) {
        self.account = account
        self.host = host
        self.tab = host.supports(.activityFeed) ? .activity : .inbox
        self.inboxChip = CodeFeedInboxChip.chips(for: host).first ?? .all
    }

    /// Azure DevOps has no Activity: only Pending, no segmented control.
    var showsActivity: Bool { host.supports(.activityFeed) }

    var activityFilters: [CodeFeedActivityFilter] {
        host == .github ? CodeFeedActivityFilter.allCases : CodeFeedActivityFilter.allCases.filter { $0 != .starsAndForks }
    }

    var inboxChips: [CodeFeedInboxChip] { CodeFeedInboxChip.chips(for: host) }

    /// The Activity under the chip, by day, newest first.
    var days: [CodeFeedGrouping.Day] {
        CodeFeedGrouping.byDay(events.filter(activityFilter.matches))
    }

    /// The inbox under the chip.
    var shownInbox: [CodeInboxItem] {
        inboxItems.filter(inboxChip.matches)
    }

    /// "Read All" / "Mark All Done": the inbox tab, a host with a read state,
    /// something unread.
    var canReadAll: Bool {
        tab == .inbox && host.inboxHasReadState && !isInboxUnavailable && (unreadCount ?? 0) > 0
    }

    /// The badge on the inbox segment.
    var inboxBadgeCount: Int {
        isInboxUnavailable ? 0 : (unreadCount ?? 0)
    }
}

// MARK: - Implementation

/// The Feed (plan `code-repositories-and-feed.md`, phase 6, Feed board),
/// opened from the bell of an account's repository list (flag `codeFeed`):
/// Activity (GitHub received events; GitLab the events of favorite and
/// starred projects; none on Azure DevOps) and the inbox (GitHub
/// Notifications, GitLab To-Do, Azure DevOps Pending). Foreground only: read
/// on appear and pull to refresh (GitHub's `ETag` / `X-Poll-Interval` are
/// honored by the adapter). A tap opens what the plan's tap map says,
/// through the coordinator, and marks the thread read.
@MainActor
final class CodeFeedViewModel: CodeFeedViewModelProtocol {

    @Published var uiState: CodeFeedUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let featureFlags: FeatureFlags
    private let accessCache: CodeHostWriteAccessCache
    private let notificationCenter: NotificationCenter
    private var viewer: CodeHostUser?
    /// The account's repositories (the list's cache, else the host) and the
    /// GitLab starred ones: what a feed path resolves to, and the projects
    /// GitLab's Activity and Azure DevOps' Pending read.
    private var knownRepositories: [CodeRepository]?
    private var activityRepositories: [CodeRepository] = []
    /// Repositories looked up by path this screen's life.
    private var lookedUp: [String: CodeRepository] = [:]
    /// Bumped by every inbox load: answers of an older one are dropped.
    private var inboxGeneration = 0

    init(
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        featureFlags: FeatureFlags = .shared,
        accessCache: CodeHostWriteAccessCache? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.uiState = CodeFeedUiState(account: account, host: account.providerType.codeHost ?? .github)
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.featureFlags = featureFlags
        self.accessCache = accessCache ?? .inbox
        self.notificationCenter = notificationCenter
    }

    private var host: CodeHostKind { uiState.host }
    private var account: AccountModel { uiState.account }

    // MARK: - Load

    func load() async {
        guard !uiState.hasLoadedInbox, !uiState.isLoadingInbox else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        let failed = uiState.activityError != nil || uiState.inboxError != nil
        analytics.track(.action(.refresh, on: .codeFeed, result: failed ? .failure : .success))
    }

    private func performLoad() async {
        await loadContext()
        async let activity: Void = loadActivity()
        async let inbox: Void = loadInbox()
        _ = await (activity, inbox)
    }

    /// The viewer and the repositories, once.
    private func loadContext() async {
        if viewer == nil {
            viewer = await CodeHostTokenUser.load(account: account, storage: storage, keychain: keychain, providers: providers)
        }
        guard knownRepositories == nil else { return }
        var repositories = await CodeRepositoryListCache.stored(accountId: account.id, storage: storage)?.repositories ?? []
        if repositories.isEmpty, let provider = providers.makeProvider(for: account, keychain: keychain) {
            repositories = (try? await provider.repositories()) ?? []
        }
        repositories = repositories.filter(account.allowsRepository)
        var activity: [CodeRepository] = []
        if host == .gitlab {
            // GitLab's Activity: the favorites, then the starred projects.
            let annotations = (try? await CodeRepositoryAnnotationStore(storage: storage).annotations(accountId: account.id)) ?? [:]
            activity = repositories.filter { annotations[$0.id]?.isFavorite == true }
            if let starring = providers.makeCapability((any CodeRepositoryStarring).self, for: account, keychain: keychain),
               let starred = try? await starring.starredRepositories() {
                for item in starred where !activity.contains(where: { $0.id == item.repository.id }) {
                    activity.append(item.repository)
                }
                for item in starred where !repositories.contains(where: { $0.id == item.repository.id }) {
                    repositories.append(item.repository)
                }
            }
        }
        knownRepositories = repositories
        activityRepositories = activity
    }

    private func loadActivity() async {
        guard uiState.showsActivity else { return }
        guard let reader = providers.makeCapability((any CodeActivityFeedReading).self, for: account, keychain: keychain) else {
            uiState.activityError = CodeBrowsingCopy.noCredentials
            uiState.hasLoadedActivity = true
            return
        }
        if host == .gitlab, activityRepositories.isEmpty {
            uiState.hasNoActivityProjects = true
            uiState.events = []
            uiState.hasLoadedActivity = true
            return
        }
        uiState.hasNoActivityProjects = false
        uiState.isLoadingActivity = true
        defer {
            uiState.isLoadingActivity = false
            uiState.hasLoadedActivity = true
        }
        do {
            let viewer = viewer ?? CodeHostUser(login: "")
            uiState.events = try await reader.activityFeed(viewer: viewer, repositories: activityRepositories)
            uiState.activityError = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeFeed] Activity failed: \(codeHostError.category, privacy: .public)")
            uiState.activityError = codeHostError.message(host: host)
        }
    }

    private func loadInbox() async {
        // GitHub notifications refuse fine-grained tokens: no call at all.
        if let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain), credentials.isGitHubFineGrainedToken {
            markInboxUnavailable()
            return
        }
        guard let reader = providers.makeCapability((any CodeInboxReading).self, for: account, keychain: keychain) else {
            uiState.inboxError = CodeBrowsingCopy.noCredentials
            uiState.hasLoadedInbox = true
            return
        }
        inboxGeneration += 1
        let generation = inboxGeneration
        let chip = uiState.inboxChip
        uiState.isLoadingInbox = true
        defer {
            if generation == inboxGeneration {
                uiState.isLoadingInbox = false
                uiState.hasLoadedInbox = true
            }
        }
        do {
            let items = try await reader.inbox(filter: chip.query, viewer: viewer, repositories: knownRepositories ?? [])
            guard generation == inboxGeneration else { return }
            uiState.inboxItems = items
            uiState.inboxError = nil
            uiState.isInboxUnavailable = false
            switch chip.query {
            case .unread:
                setUnreadCount(items.filter(\.isUnread).count)
            case .all:
                setUnreadCount(host.inboxHasReadState ? items.filter(\.isUnread).count : items.count)
            case .participating:
                break
            }
        } catch {
            guard generation == inboxGeneration else { return }
            let codeHostError = CodeHostError.from(error)
            if host == .github, codeHostError == .missingScope {
                markInboxUnavailable()
                return
            }
            Log.print.error("[CodeFeed] Inbox failed: \(codeHostError.category, privacy: .public)")
            uiState.inboxError = codeHostError.message(host: host)
        }
    }

    private func markInboxUnavailable() {
        Log.print.notice("[CodeFeed] Notifications unavailable with this token")
        uiState.isInboxUnavailable = true
        uiState.inboxItems = []
        uiState.inboxError = nil
        uiState.hasLoadedInbox = true
        setUnreadCount(0)
    }

    private func setUnreadCount(_ count: Int) {
        uiState.unreadCount = count
        notificationCenter.post(name: .codeInboxDidChange, object: account.id, userInfo: ["unread": count])
    }

    // MARK: - Chips

    func selectTab(_ tab: CodeFeedTab) {
        guard tab != uiState.tab, tab == .inbox || uiState.showsActivity else { return }
        uiState.tab = tab
        analytics.track(.buttonTap(.codeFeedTab, on: .codeFeed, parameters: [AnalyticsParameterKey.tab: .string(tab.rawValue)]))
    }

    func selectActivityFilter(_ filter: CodeFeedActivityFilter) {
        guard filter != uiState.activityFilter else { return }
        uiState.activityFilter = filter
        analytics.track(.buttonTap(.codeFeedFilter, on: .codeFeed, parameters: [AnalyticsParameterKey.kind: .string(filter.rawValue)]))
    }

    func selectInboxChip(_ chip: CodeFeedInboxChip) async {
        guard chip != uiState.inboxChip else { return }
        let previous = uiState.inboxChip
        uiState.inboxChip = chip
        analytics.track(.buttonTap(.codeFeedFilter, on: .codeFeed, parameters: [AnalyticsParameterKey.kind: .string(chip.rawValue)]))
        guard chip.query != previous.query, !uiState.isInboxUnavailable else { return }
        await loadInbox()
    }

    // MARK: - Open

    func open(_ event: CodeFeedEvent, navigator: CodeFeedNavigating) async {
        analytics.track(.buttonTap(.codeFeedEvent, on: .codeFeed, parameters: [AnalyticsParameterKey.kind: .string(event.kind.rawValue)]))
        // A fork's home is the fork's, not the forked repository's.
        let path: String
        if case .repository(let target) = event.target { path = target } else { path = event.repositoryPath }
        await open(id: event.id, target: event.target, repositoryPath: path, title: event.excerpt, webURL: event.webURL, navigator: navigator)
    }

    func open(_ item: CodeInboxItem, navigator: CodeFeedNavigating) async {
        analytics.track(.buttonTap(.codeInboxItem, on: .codeFeed, parameters: [AnalyticsParameterKey.kind: .string(item.reason.rawValue)]))
        // Read alongside the navigation (the row shows it read at once).
        var marking: Task<Void, Never>?
        if item.isUnread, item.canMarkRead, host.inboxHasReadState {
            marking = Task { await markReadOnTap(item) }
        }
        await open(id: item.id, target: item.target, repositoryPath: item.repositoryPath, title: item.title, webURL: item.webURL,
                   navigator: navigator)
        await marking?.value
    }

    private func open(id: String, target: CodeFeedTarget, repositoryPath: String, title: String?, webURL: URL?,
                      navigator: CodeFeedNavigating) async {
        guard uiState.openingId == nil else { return }
        if case .web(let url) = target {
            navigator.openWeb(url)
            return
        }
        uiState.openingId = id
        defer { uiState.openingId = nil }
        do {
            let repository = try await repository(at: repositoryPath)
            switch try await destination(of: target, in: repository, title: title) {
            case .route(let route): navigator.show(route)
            case .web(let url):     navigator.openWeb(url)
            }
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeFeed] Opening an item failed: \(codeHostError.category, privacy: .public)")
            if let url = CodeHostWebURL.sanitized(webURL) {
                navigator.openWeb(url)
            } else {
                uiState.toast = ToastMessage(CodeFeedCopy.openFailed, icon: "exclamationmark.triangle.fill")
            }
        }
    }

    /// Where a tap goes once its repository is known.
    enum Destination: Equatable {
        case route(HomeRoute)
        case web(URL)
    }

    /// The plan's tap map: pull requests open their detail (scrolled to the
    /// comment, or with the review sheet), issues their detail, releases the
    /// Release screen (a tag without one: its commits), a push the Push
    /// screen, a failed run its detail with the failing job (no run id: the
    /// Runs list on Failed), a commit its detail, a star / fork the
    /// repository's home.
    func destination(of target: CodeFeedTarget, in repository: CodeRepository, title: String?) async throws -> Destination {
        switch target {
        case .pullRequest(let number, let commentId, let opensReview):
            let pull = CodePullRequest(number: number, title: title ?? host.pullRequestReference(number), author: nil, createdAt: nil,
                                       webURL: nil, isDraft: false, sourceBranch: nil, targetBranch: nil)
            return .route(.codePullRequestDetail(pull: pull, repository: repository, account: account,
                                                 focus: CodePullRequestDetailFocus(commentId: commentId, opensReview: opensReview)))
        case .issue(let number, _):
            guard featureFlags.allowsCodeIssues else { throw CodeHostError.notFound }
            return .route(.codeIssueDetail(number: number, issue: nil, repository: repository, account: account))
        case .release(let tag, let id):
            return .route(try await releaseRoute(tag: tag, id: id, in: repository))
        case .push(let reference):
            return .route(.codePush(reference: reference, repository: repository, account: account))
        case .run(let runId, let jobId):
            guard let runId else {
                return .route(.codeRuns(repository: repository, account: account, scope: .repository, filter: .failed))
            }
            guard let provider = providers.makeProvider(for: account, keychain: keychain),
                  let run = try await provider.pipelineRun(id: runId, in: repository) else { throw CodeHostError.notFound }
            return .route(.pipelineRunDetail(run: run, repository: repository, account: account, jobId: jobId))
        case .commit(let sha):
            let commit = CodeCommit(sha: sha, title: title ?? String(sha.prefix(7)), author: nil, date: nil, webURL: nil)
            return .route(.codeCommitDetail(commit: commit, repository: repository, account: account, branch: nil))
        case .repository:
            return .route(.codeRepositoryDetail(repository: repository, account: account))
        case .web(let url):
            return .web(url)
        }
    }

    private func releaseRoute(tag: String?, id: String?, in repository: CodeRepository) async throws -> HomeRoute {
        if let tag, let reader = providers.makeCapability((any CodeReleaseReading).self, for: account, keychain: keychain) {
            if let release = try await reader.release(tag: tag, in: repository) {
                return .codeReleaseDetail(release: release, repository: repository, account: account)
            }
            // A tag without a release: its commits.
            return .codeCommits(repository: repository, account: account, ref: .tag(tag))
        }
        if let id, let lookup = providers.makeCapability((any CodeReleaseLookup).self, for: account, keychain: keychain),
           let release = try await lookup.release(id: id, in: repository) {
            return .codeReleaseDetail(release: release, repository: repository, account: account)
        }
        return .codeReleases(repository: repository, account: account)
    }

    /// The repository at `path`: the account's, else looked up on the host.
    private func repository(at path: String) async throws -> CodeRepository {
        let wanted = CodeRepository.comparableId("\(host.rawValue):\(path)")
        if let known = (knownRepositories ?? []).first(where: { CodeRepository.comparableId($0.id) == wanted }) {
            return known
        }
        if let found = lookedUp[wanted] { return found }
        guard let lookup = providers.makeCapability((any CodeRepositoryLookup).self, for: account, keychain: keychain) else {
            throw CodeHostError.notFound
        }
        let repository = try await lookup.repository(path: path)
        lookedUp[wanted] = repository
        return repository
    }

    // MARK: - Writes

    /// A tap: read at once on screen; the call best effort (a token that
    /// only reads keeps it unread, without a sheet).
    private func markReadOnTap(_ item: CodeInboxItem) async {
        guard !isKnownReadOnly else { return }
        setRead(item.id)
        if await write(.markInboxRead, { try await $0.markRead(item) }) != .succeeded {
            setUnread(item)
        }
    }

    func markRead(_ item: CodeInboxItem) async {
        guard item.isUnread, item.canMarkRead, host.inboxHasReadState else { return }
        if isKnownReadOnly {
            trackReadOnly(.markInboxRead)
            uiState.readOnlyFlow.showSheet()
            return
        }
        setRead(item.id)
        switch await write(.markInboxRead, { try await $0.markRead(item) }) {
        case .succeeded:
            uiState.toast = ToastMessage(CodeFeedCopy.markedRead)
        case .needsWriteAccess:
            setUnread(item)
            uiState.readOnlyFlow.showSheet()
        case .failed:
            setUnread(item)
            uiState.toast = ToastMessage(CodeFeedCopy.writeFailed, icon: "exclamationmark.triangle.fill")
        }
    }

    func markAllRead() async {
        guard uiState.canReadAll else { return }
        if isKnownReadOnly {
            trackReadOnly(.markAllInboxRead)
            uiState.readOnlyFlow.showSheet()
            return
        }
        let before = uiState.inboxItems
        let unreadBefore = uiState.unreadCount ?? 0
        uiState.inboxItems = before.map { item in
            var item = item
            item.isUnread = false
            return item
        }
        setUnreadCount(0)
        switch await write(.markAllInboxRead, { try await $0.markAllRead() }) {
        case .succeeded:
            uiState.toast = ToastMessage(CodeFeedCopy.allRead)
        case .needsWriteAccess:
            uiState.inboxItems = before
            setUnreadCount(unreadBefore)
            uiState.readOnlyFlow.showSheet()
        case .failed:
            uiState.inboxItems = before
            setUnreadCount(unreadBefore)
            uiState.toast = ToastMessage(CodeFeedCopy.writeFailed, icon: "exclamationmark.triangle.fill")
        }
    }

    func mute(_ item: CodeInboxItem) async {
        guard host.supportsInboxMute,
              let muter = providers.makeCapability((any CodeInboxMuting).self, for: account, keychain: keychain) else { return }
        let parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(host.providerType.rawValue)]
        let before = uiState.inboxItems
        let wasUnread = item.isUnread
        uiState.inboxItems.removeAll { $0.id == item.id }
        if wasUnread { setUnreadCount(max(0, (uiState.unreadCount ?? 1) - 1)) }
        do {
            try await muter.mute(item)
            analytics.track(.action(.muteInboxThread, on: .codeFeed, result: .success, parameters: parameters))
            uiState.toast = ToastMessage(CodeFeedCopy.muted, icon: "bell.slash.fill")
        } catch {
            let codeHostError = CodeHostError.from(error)
            analytics.track(.action(.muteInboxThread, on: .codeFeed, result: .failure,
                                    parameters: parameters.merging(codeHostError.analyticsFailure.parameters) { _, new in new }))
            Log.print.error("[CodeFeed] Mute failed: \(codeHostError.category, privacy: .public)")
            uiState.inboxItems = before
            if wasUnread { setUnreadCount((uiState.unreadCount ?? 0) + 1) }
            if codeHostError == .missingScope {
                accessCache.markReadOnly(accountId: account.id)
                uiState.readOnlyFlow.showSheet()
            } else {
                uiState.toast = ToastMessage(CodeFeedCopy.writeFailed, icon: "exclamationmark.triangle.fill")
            }
        }
    }

    private enum WriteOutcome: Equatable {
        case succeeded
        case needsWriteAccess
        case failed
    }

    private var isKnownReadOnly: Bool {
        accessCache.access(accountId: account.id, repositoryId: "") == .readOnly
    }

    /// One inbox write, tracked; a 403 marks the account read-only.
    private func write(_ action: AnalyticsAction, _ body: @Sendable (any CodeInboxWriting) async throws -> Void) async -> WriteOutcome {
        let parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(host.providerType.rawValue)]
        guard let writer = providers.makeCapability((any CodeInboxWriting).self, for: account, keychain: keychain) else {
            analytics.track(.action(action, on: .codeFeed, result: .failure,
                                    parameters: parameters.merging(AnalyticsFailure(category: .invalidCredentials).parameters) { _, new in new }))
            return .failed
        }
        do {
            try await body(writer)
            analytics.track(.action(action, on: .codeFeed, result: .success, parameters: parameters))
            return .succeeded
        } catch {
            let codeHostError = CodeHostError.from(error)
            analytics.track(.action(action, on: .codeFeed, result: .failure,
                                    parameters: parameters.merging(codeHostError.analyticsFailure.parameters) { _, new in new }))
            Log.print.error("[CodeFeed] \(action.rawValue, privacy: .public) failed: \(codeHostError.category, privacy: .public)")
            if codeHostError == .missingScope {
                accessCache.markReadOnly(accountId: account.id)
                return .needsWriteAccess
            }
            return .failed
        }
    }

    private func trackReadOnly(_ action: AnalyticsAction) {
        let parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(host.providerType.rawValue)]
        analytics.track(.action(action, on: .codeFeed, result: .failure,
                                parameters: parameters.merging(AnalyticsFailure(category: .forbidden, errorCode: "read_only").parameters) { _, new in new }))
    }

    private func setRead(_ id: String) {
        guard let index = uiState.inboxItems.firstIndex(where: { $0.id == id }), uiState.inboxItems[index].isUnread else { return }
        uiState.inboxItems[index].isUnread = false
        setUnreadCount(max(0, (uiState.unreadCount ?? 1) - 1))
    }

    private func setUnread(_ item: CodeInboxItem) {
        guard let index = uiState.inboxItems.firstIndex(where: { $0.id == item.id }), !uiState.inboxItems[index].isUnread else { return }
        uiState.inboxItems[index].isUnread = true
        setUnreadCount((uiState.unreadCount ?? 0) + 1)
    }

    // MARK: - Token

    func updateToken() {
        analytics.track(.buttonTap(.updateToken, on: .codeFeed))
        uiState.readOnlyFlow.updateToken()
    }

    func closeReadOnlySheet(updateToken: Bool) {
        uiState.readOnlyFlow.closeSheet(updateToken: updateToken)
    }

    func readOnlySheetDidDismiss() {
        uiState.readOnlyFlow.sheetDidDismiss()
    }

    func tokenUpdateDidFinish() async {
        uiState.readOnlyFlow.tokenUpdateDidFinish()
        accessCache.remove(accountId: account.id)
        if let stored: AccountModel = try? await storage.fetch(AccountModel.self, id: account.id) {
            uiState.account = stored
        }
        viewer = nil
        await performLoad()
    }
}

extension CodeHostCredentials {

    /// A GitHub fine-grained personal access token (`github_pat_…`): the
    /// notifications API refuses it.
    var isGitHubFineGrainedToken: Bool {
        host == .github && token.hasPrefix("github_pat_")
    }
}
