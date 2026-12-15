import XCTest
import StackProtocols
@testable import StackConnect

/// The Feed (plan `code-repositories-and-feed.md`, phase 6) over the fake
/// data mode's providers and a scripted one: Activity grouping and chips,
/// host differences (GitLab To-Do chips, Azure DevOps Pending without
/// Activity), classic vs fine-grained GitHub tokens, the tap routing table
/// (every event kind and inbox reason → its route), mark read on tap, read
/// all, mute, the read-only path; the Push screen; the bell; the PR detail's
/// and run detail's focus parameters. No network.
@MainActor
final class CodeFeedViewModelTests: XCTestCase {

    private let clock = FakeClock(now: Date())
    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var notifications: NotificationCenter!
    private var accessCache: CodeHostWriteAccessCache!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        notifications = NotificationCenter()
        accessCache = CodeHostWriteAccessCache(notificationCenter: notifications)
        FakeCodeInboxWriteStore.shared.reset()
    }

    override func tearDown() async throws {
        FakeCodeInboxWriteStore.shared.reset()
        storage = nil
        keychain = nil
        analytics = nil
        notifications = nil
        accessCache = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private final class SpyNavigator: CodeFeedNavigating {
        var routes: [HomeRoute] = []
        var urls: [URL] = []
        func show(_ route: HomeRoute) { routes.append(route) }
        func openWeb(_ url: URL) { urls.append(url) }
    }

    private func account(_ host: CodeHostKind, token: String = FakeCodeHostCatalog.placeholderToken) -> AccountModel {
        let provider: ProviderType = host == .github ? .github : host == .gitlab ? .gitlab : .azureDevOps
        let account = CodeHostFixtures.account(provider, id: "acc-\(host.rawValue)")
        CodeHostCredentials(host: host, token: token, instanceURL: host == .gitlab ? URL(string: "https://gitlab.com") : nil,
                            organization: host == .azureDevOps ? FakeCodeHostCatalog.azureOrganization : nil)
            .save(accountId: account.id, keychain: keychain)
        return account
    }

    private func makeFeed(_ account: AccountModel, providers: (any CodeHostProviderMaking)? = nil,
                          issues: Bool = true) -> CodeFeedViewModel {
        CodeFeedViewModel(account: account, storage: storage, keychain: keychain, analytics: analytics,
                          providers: providers ?? FakeCodeHostProviderFactory(clock: clock),
                          featureFlags: .testing([.codeBrowsing: true, .codeFeed: true, .codeIssues: issues]),
                          accessCache: accessCache, notificationCenter: notifications)
    }

    private func event(_ sut: CodeFeedViewModel, _ suffix: String) throws -> CodeFeedEvent {
        try XCTUnwrap(sut.uiState.events.first { $0.id.hasSuffix(".feed.\(suffix)") }, suffix)
    }

    private func inboxItem(_ sut: CodeFeedViewModel, _ suffix: String) throws -> CodeInboxItem {
        try XCTUnwrap(sut.uiState.inboxItems.first { $0.id.hasSuffix(".inbox.\(suffix)") }, suffix)
    }

    private func route(opening event: CodeFeedEvent, in sut: CodeFeedViewModel) async throws -> HomeRoute {
        let navigator = SpyNavigator()
        await sut.open(event, navigator: navigator)
        return try XCTUnwrap(navigator.routes.first, "No route for \(event.kind)")
    }

    private func route(opening item: CodeInboxItem, in sut: CodeFeedViewModel) async throws -> HomeRoute {
        let navigator = SpyNavigator()
        await sut.open(item, navigator: navigator)
        return try XCTUnwrap(navigator.routes.first, "No route for \(item.reason)")
    }

    // MARK: - Loading per host

    func testGitHubLoadsActivityByDayAndTheUnreadInbox() async {
        let sut = makeFeed(account(.github))
        var posted: [Int] = []
        let token = notifications.addObserver(forName: .codeInboxDidChange, object: nil, queue: nil) { note in
            if let count = note.userInfo?["unread"] as? Int { posted.append(count) }
        }
        defer { notifications.removeObserver(token) }

        await sut.load()

        let state = sut.uiState
        XCTAssertEqual(state.tab, .activity)
        XCTAssertTrue(state.showsActivity)
        XCTAssertFalse(state.events.isEmpty)
        XCTAssertEqual(state.days.flatMap(\.events).count, state.events.count)
        XCTAssertEqual(state.days.map(\.start), state.days.map(\.start).sorted(by: >), "Newest day first")
        XCTAssertEqual(state.inboxChips, [.unread, .participating, .all])
        XCTAssertEqual(state.unreadCount, 4)
        XCTAssertEqual(state.inboxBadgeCount, 4)
        XCTAssertEqual(posted.last, 4, "The bell follows")
        XCTAssertEqual(state.activityFilters, CodeFeedActivityFilter.allCases)
    }

    func testActivityChipsFilterTheEvents() async {
        let sut = makeFeed(account(.github))
        await sut.load()

        sut.selectActivityFilter(.pullRequests)
        let pulls = sut.uiState.days.flatMap(\.events)
        XCTAssertTrue(pulls.allSatisfy { $0.category == .pullRequests || $0.kind == .push })
        XCTAssertTrue(pulls.contains { $0.kind == .push }, "Pushes ride with pull requests (board)")

        sut.selectActivityFilter(.releases)
        XCTAssertTrue(sut.uiState.days.flatMap(\.events).allSatisfy { $0.category == .releases })

        sut.selectActivityFilter(.starsAndForks)
        XCTAssertEqual(Set(sut.uiState.days.flatMap(\.events).map(\.kind)), [.star, .fork])
    }

    func testGitLabReadsStarredProjectsAndShowsToDoChips() async {
        let sut = makeFeed(account(.gitlab))
        await sut.load()

        XCTAssertFalse(sut.uiState.hasNoActivityProjects, "Starred projects feed the Activity")
        XCTAssertFalse(sut.uiState.events.isEmpty)
        XCTAssertEqual(sut.uiState.inboxChips, [.unread, .all])
        XCTAssertFalse(sut.uiState.activityFilters.contains(.starsAndForks))
        XCTAssertEqual(sut.uiState.unreadCount, 4)
    }

    func testAzureDevOpsHasOnlyPendingWithoutReadState() async throws {
        let sut = makeFeed(account(.azureDevOps))
        await sut.load()

        XCTAssertEqual(sut.uiState.tab, .inbox)
        XCTAssertFalse(sut.uiState.showsActivity)
        XCTAssertTrue(sut.uiState.events.isEmpty)
        XCTAssertEqual(sut.uiState.inboxChips, [.all, .review, .myPullRequests, .workItems, .builds])
        XCTAssertEqual(sut.uiState.unreadCount, 4, "Every pending item counts")
        XCTAssertFalse(sut.uiState.canReadAll, "No read state")

        await sut.selectInboxChip(.builds)
        XCTAssertEqual(sut.uiState.shownInbox.map(\.subjectKind), [.run])
        await sut.selectInboxChip(.review)
        XCTAssertTrue(sut.uiState.shownInbox.allSatisfy { $0.reason == .reviewRequested })
        sut.selectTab(.activity)
        XCTAssertEqual(sut.uiState.tab, .inbox, "No Activity tab")
    }

    // MARK: - Classic vs fine-grained

    func testFineGrainedGitHubTokenGetsNoNotificationsButActivity() async {
        let sut = makeFeed(account(.github, token: "github_pat_11ABC"))
        await sut.load()

        XCTAssertTrue(sut.uiState.isInboxUnavailable)
        XCTAssertTrue(sut.uiState.inboxItems.isEmpty)
        XCTAssertEqual(sut.uiState.inboxBadgeCount, 0)
        XCTAssertFalse(sut.uiState.canReadAll)
        XCTAssertFalse(sut.uiState.events.isEmpty, "Activity still works")
    }

    func testGitHubInboxRefusedIsUnavailableNotAnError() async {
        let provider = MockFeedProvider(host: .github)
        provider.inboxError = .missingScope
        let sut = makeFeed(account(.github, token: "ghp_classic"), providers: MockIssueProviderFactory(provider: provider))
        await sut.load()

        XCTAssertTrue(sut.uiState.isInboxUnavailable)
        XCTAssertNil(sut.uiState.inboxError)
    }

    func testGitLabInboxErrorIsShown() async {
        let provider = MockFeedProvider(host: .gitlab)
        provider.inboxError = .server(statusCode: 500)
        let sut = makeFeed(account(.gitlab), providers: MockIssueProviderFactory(provider: provider))
        await sut.load()

        XCTAssertFalse(sut.uiState.isInboxUnavailable)
        XCTAssertNotNil(sut.uiState.inboxError)
    }

    // MARK: - Routing table

    func testActivityRoutesPerEventKind() async throws {
        let sut = makeFeed(account(.github))
        await sut.load()
        let primary = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock).first?.repository)

        guard case .codePullRequestDetail(let pull, let repository, _, let focus) = try await route(opening: event(sut, "merged"), in: sut) else {
            return XCTFail("merged")
        }
        XCTAssertEqual(pull.number, 40)
        XCTAssertEqual(repository.id, primary.id)
        XCTAssertEqual(focus, .none)

        guard case .codePullRequestDetail(_, _, _, let commentFocus) = try await route(opening: event(sut, "comment"), in: sut) else {
            return XCTFail("comment")
        }
        XCTAssertEqual(commentFocus.commentId, "issue.9002", "Scrolled to the comment")

        guard case .codeReleaseDetail(let release, _, _) = try await route(opening: event(sut, "release"), in: sut) else {
            return XCTFail("release")
        }
        XCTAssertEqual(release.tagName, FakeCodeBrowsingCatalog.releaseTag)

        guard case .codePush(let reference, _, _) = try await route(opening: event(sut, "push"), in: sut) else { return XCTFail("push") }
        XCTAssertEqual(reference.commitCount, 3)

        guard case .codeIssueDetail(let number, _, _, _) = try await route(opening: event(sut, "issue"), in: sut) else {
            return XCTFail("issue")
        }
        XCTAssertEqual(number, FakeCodeDiscoveryCatalog.taskIssueNumber)

        guard case .codeRepositoryDetail(let starred, _) = try await route(opening: event(sut, "star"), in: sut) else {
            return XCTFail("star")
        }
        XCTAssertEqual(starred.id, primary.id, "A star: your repository's home")

        guard case .codeRepositoryDetail(let fork, _) = try await route(opening: event(sut, "fork"), in: sut) else {
            return XCTFail("fork")
        }
        XCTAssertEqual(fork.fullPath, "trail-dev/trailhead-ios", "A fork: the fork's home")

        guard case .codeCommits(_, _, let ref) = try await route(opening: event(sut, "tag"), in: sut) else {
            return XCTFail("tag without a release")
        }
        XCTAssertEqual(ref, .tag(FakeCodeHostCatalog.newTag))

        guard case .codeRepositoryDetail = try await route(opening: event(sut, "branch"), in: sut) else { return XCTFail("branch") }
    }

    func testIssueTapWithoutTheIssuesFlagOpensTheHost() async throws {
        let sut = makeFeed(account(.github), issues: false)
        await sut.load()
        let navigator = SpyNavigator()

        await sut.open(try event(sut, "issue"), navigator: navigator)

        XCTAssertTrue(navigator.routes.isEmpty)
        XCTAssertEqual(navigator.urls.count, 1, "The issue on its host")
    }

    func testInboxRoutesPerReason() async throws {
        let sut = makeFeed(account(.github))
        await sut.load()
        await sut.selectInboxChip(.all)

        guard case .codePullRequestDetail(let pull, _, _, let focus) = try await route(opening: inboxItem(sut, "review"), in: sut) else {
            return XCTFail("review requested")
        }
        XCTAssertEqual(pull.number, FakeCodeDiscoveryCatalog.reviewRequestedPullRequest)
        XCTAssertTrue(focus.opensReview, "With the review sheet open")

        guard case .pipelineRunDetail(let run, let repository, _, let jobId) = try await route(opening: inboxItem(sut, "ci"), in: sut) else {
            return XCTFail("CI failed")
        }
        XCTAssertEqual(run.id, FakeCodeHostCatalog.failedRunId)
        XCTAssertEqual(repository.fullPath, "northwind-labs/ledger-pocket")
        XCTAssertEqual(jobId, FakeCodeHostCatalog.failedJobId, "The failing job open")

        guard case .codePullRequestDetail(_, _, _, let mention) = try await route(opening: inboxItem(sut, "mention"), in: sut) else {
            return XCTFail("mention")
        }
        XCTAssertNotNil(mention.commentId)
        XCTAssertFalse(mention.opensReview)

        guard case .codeReleaseDetail = try await route(opening: inboxItem(sut, "release"), in: sut) else { return XCTFail("release") }
        guard case .codeIssueDetail = try await route(opening: inboxItem(sut, "assigned"), in: sut) else { return XCTFail("issue") }
    }

    func testCIFailedWithoutARunOpensTheFailedRuns() async throws {
        let sut = makeFeed(account(.gitlab))
        await sut.load()

        guard case .codeRuns(_, _, let scope, let filter) = try await route(opening: inboxItem(sut, "ci"), in: sut) else {
            return XCTFail("CI failed")
        }
        XCTAssertEqual(scope, .repository)
        XCTAssertEqual(filter, .failed)
    }

    func testAnUnknownRepositoryFallsBackToTheWebPage() async {
        let provider = MockFeedProvider(host: .github)
        let sut = makeFeed(account(.github, token: "ghp_classic"), providers: MockIssueProviderFactory(provider: provider))
        await sut.load()
        let navigator = SpyNavigator()
        let item = CodeInboxItem(id: "9", repositoryPath: "gone/away", title: "x", reason: .mention, subjectKind: .pullRequest,
                                 isUnread: false, updatedAt: nil, target: .pullRequest(number: 1),
                                 webURL: URL(string: "https://github.com/gone/away/pull/1"))

        await sut.open(item, navigator: navigator)

        XCTAssertTrue(navigator.routes.isEmpty)
        XCTAssertEqual(navigator.urls, [URL(string: "https://github.com/gone/away/pull/1")!])
    }

    // MARK: - Writes

    func testTappingAnUnreadNotificationMarksItRead() async throws {
        let sut = makeFeed(account(.github))
        await sut.load()
        let review = try inboxItem(sut, "review")

        _ = try await route(opening: review, in: sut)

        XCTAssertEqual(sut.uiState.unreadCount, 3)
        XCTAssertFalse(try inboxItem(sut, "review").isUnread)
        XCTAssertFalse(sut.uiState.shownInbox.contains { $0.id == review.id }, "Gone from Unread")
        let stored = try await FakeCodeHostProvider(host: .github, clock: clock).inbox(filter: .all, viewer: nil, repositories: [])
        XCTAssertFalse(try XCTUnwrap(stored.first { $0.id == review.id }).isUnread, "Read on the host")
    }

    func testTappingOnAReadOnlyTokenKeepsItUnreadSilently() async throws {
        let sut = makeFeed(account(.gitlab))
        await sut.load()

        _ = try await route(opening: inboxItem(sut, "review"), in: sut)

        XCTAssertTrue(try inboxItem(sut, "review").isUnread)
        XCTAssertEqual(sut.uiState.unreadCount, 4)
        XCTAssertFalse(sut.uiState.readOnlyFlow.isShowingSheet, "No sheet for a tap")
    }

    func testReadAllClearsTheCount() async {
        let sut = makeFeed(account(.github))
        await sut.load()
        XCTAssertFalse(sut.uiState.canReadAll, "Only on the inbox tab")
        sut.selectTab(.inbox)
        XCTAssertTrue(sut.uiState.canReadAll)

        await sut.markAllRead()

        XCTAssertEqual(sut.uiState.unreadCount, 0)
        XCTAssertTrue(sut.uiState.inboxItems.allSatisfy { !$0.isUnread })
        XCTAssertFalse(sut.uiState.canReadAll)
        XCTAssertEqual(sut.uiState.toast?.text, CodeFeedCopy.allRead)
    }

    func testMarkAllDoneWithAReadOnlyGitLabTokenAsksForANewToken() async {
        let sut = makeFeed(account(.gitlab))
        await sut.load()
        sut.selectTab(.inbox)

        await sut.markAllRead()

        XCTAssertTrue(sut.uiState.readOnlyFlow.isShowingSheet)
        XCTAssertEqual(sut.uiState.unreadCount, 4, "Rolled back")
        XCTAssertTrue(sut.uiState.inboxItems.contains { $0.isUnread })
    }

    func testSwipeMarkReadAndMute() async throws {
        let sut = makeFeed(account(.github))
        await sut.load()

        await sut.markRead(try inboxItem(sut, "ci"))
        XCTAssertEqual(sut.uiState.unreadCount, 3)
        XCTAssertEqual(sut.uiState.toast?.text, CodeFeedCopy.markedRead)

        let mention = try inboxItem(sut, "mention")
        await sut.mute(mention)
        XCTAssertFalse(sut.uiState.inboxItems.contains { $0.id == mention.id })
        XCTAssertEqual(sut.uiState.unreadCount, 2)
        let stored = try await FakeCodeHostProvider(host: .github, clock: clock).inbox(filter: .all, viewer: nil, repositories: [])
        XCTAssertFalse(stored.contains { $0.id == mention.id }, "Muted on the host")
    }

    // MARK: - Push

    func testPushDetailListsTheCommitsWithTheHeadCI() async throws {
        let account = account(.github)
        let sut = makeFeed(account)
        await sut.load()
        let pushEvent = try event(sut, "push")
        guard case .push(let reference) = pushEvent.target else { return XCTFail("push") }
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock).first?.repository)
        let push = CodePushViewModel(reference: reference, repository: repository, account: account, keychain: keychain,
                                     analytics: analytics, providers: FakeCodeHostProviderFactory(clock: clock))

        await push.load()

        XCTAssertEqual(push.uiState.commits.count, 3)
        XCTAssertNil(push.uiState.error)
        XCTAssertTrue(push.uiState.hasLoadedChecks)
        XCTAssertTrue(push.uiState.hasLoadedStatuses)
        XCTAssertTrue(String(push.uiState.headline.characters).contains("pushed 3 commits to"))
        XCTAssertNotNil(push.uiState.range)
        XCTAssertEqual(push.uiState.ci(of: push.uiState.commits[0]) == .unknown, false)
    }

    // MARK: - Bell

    func testBellCountsUnreadAndFollowsTheFeed() async {
        let account = account(.github)
        let bell = CodeFeedBellViewModel(account: account, storage: storage, keychain: keychain,
                                         providers: FakeCodeHostProviderFactory(clock: clock), notificationCenter: notifications)
        await bell.refresh()
        XCTAssertEqual(bell.unreadCount, 4)

        notifications.post(name: .codeInboxDidChange, object: account.id, userInfo: ["unread": 0])
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(bell.unreadCount, 0)

        notifications.post(name: .codeInboxDidChange, object: "another", userInfo: ["unread": 9])
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(bell.unreadCount, 0, "Another account's change")

        await bell.refresh()
        XCTAssertEqual(bell.unreadCount, 0, "Not read again within the minimum interval")
    }

    func testBellShowsNoCountForAFineGrainedToken() async {
        let bell = CodeFeedBellViewModel(account: account(.github, token: "github_pat_x"), storage: storage, keychain: keychain,
                                         providers: FakeCodeHostProviderFactory(clock: clock), notificationCenter: notifications)
        await bell.refresh()
        XCTAssertNil(bell.unreadCount)
    }

    // MARK: - Focus parameters

    func testPullRequestFocusOpensTheConversationOnTheComment() async throws {
        let account = account(.github)
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock).first?.repository)
        let pull = CodePullRequest(number: FakeCodeHostCatalog.commentedPullRequest, title: "Bump", author: nil, createdAt: nil,
                                   webURL: nil, isDraft: false, sourceBranch: nil, targetBranch: nil)
        let sut = CodePullRequestDetailViewModel(pull: pull, repository: repository, account: account,
                                                 focus: CodePullRequestDetailFocus(commentId: "issue.9002", opensReview: true),
                                                 storage: storage, keychain: keychain, analytics: analytics,
                                                 providers: FakeCodeHostProviderFactory(clock: clock))
        XCTAssertEqual(sut.uiState.tab, .conversation)
        XCTAssertTrue(sut.uiState.opensReviewOnArrival)

        await sut.load()

        XCTAssertNotNil(sut.uiState.focusedItemId, "The comment is in the conversation")
        sut.focusDidScroll()
        XCTAssertNil(sut.uiState.focusedItemId)
        sut.reviewDidOpenOnArrival()
        XCTAssertFalse(sut.uiState.opensReviewOnArrival)
    }

    func testRunDetailOpensTheGivenJob() async throws {
        let account = account(.github)
        let factory = FakeCodeHostProviderFactory(clock: clock)
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock)
            .first { $0.repository.fullPath == "northwind-labs/ledger-pocket" }?.repository)
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let found = try await provider.pipelineRun(id: FakeCodeHostCatalog.failedRunId, in: repository)
        let run = try XCTUnwrap(found)
        let sut = PipelineRunDetailViewModel(run: run, repository: repository, account: account, initialJobId: "810002-job-lint",
                                             keychain: keychain, analytics: analytics, providers: factory)

        await sut.load()

        XCTAssertEqual(sut.uiState.selectedJobId, "810002-job-lint", "The given job, not the failing one")
    }
}

// MARK: - Scripted feed provider

/// A provider with a scripted inbox and empty everything else.
final class MockFeedProvider: CodeHostProviding, CodeInboxReading, CodeActivityFeedReading, @unchecked Sendable {

    let host: CodeHostKind
    var inboxError: CodeHostError?
    var inboxItems: [CodeInboxItem] = []

    init(host: CodeHostKind) {
        self.host = host
    }

    func inbox(filter: CodeInboxFilter, viewer: CodeHostUser?, repositories: [CodeRepository]) async throws -> [CodeInboxItem] {
        if let inboxError { throw inboxError }
        return inboxItems
    }

    func activityFeed(viewer: CodeHostUser, repositories: [CodeRepository]) async throws -> [CodeFeedEvent] { [] }

    func currentUser() async throws -> CodeHostUser { CodeHostUser(login: "octocat") }
    func repositories() async throws -> [CodeRepository] { [] }
    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? { nil }
    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] { [] }
    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount { .page(count: 0) }
    func tags(in repository: CodeRepository) async throws -> [CodeTag] { [] }
    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] { [] }
    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun] { [] }
    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun? { nil }
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] { [] }
    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String? { nil }
    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment] { [] }
    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent] { [] }
}
