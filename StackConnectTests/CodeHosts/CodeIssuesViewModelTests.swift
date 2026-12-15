import XCTest
import Combine
import StackProtocols
@testable import StackConnect

/// Issues / Work items (plan `code-repositories-and-feed.md`, phase 5): the
/// list's chips, counts and paging, the detail's optimistic task toggles
/// with rollback, close / reopen, comments and the read-only path, the New
/// Issue sheet's validation, success and read-only banner, the repository
/// home's Issues row and menu order, and the fake data mode's writes. No
/// network.
@MainActor
final class CodeIssuesViewModelTests: XCTestCase {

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
        FakeCodeIssueWriteStore.shared.reset()
    }

    override func tearDown() async throws {
        FakeCodeIssueWriteStore.shared.reset()
        storage = nil
        keychain = nil
        analytics = nil
        notifications = nil
        accessCache = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func account(_ host: CodeHostKind) -> AccountModel {
        let provider: ProviderType
        switch host {
        case .github:      provider = .github
        case .gitlab:      provider = .gitlab
        case .azureDevOps: provider = .azureDevOps
        }
        let account = CodeHostFixtures.account(provider, id: "acc-\(host.rawValue)")
        CodeHostCredentials(host: host, token: "t", organization: host == .azureDevOps ? "org" : nil)
            .save(accountId: account.id, keychain: keychain)
        return account
    }

    private func repository(_ host: CodeHostKind) -> CodeRepository {
        switch host {
        case .azureDevOps:
            return CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "org/Mobile/Trailhead", name: "Trailhead",
                                  defaultBranch: "main", webURL: nil, visibility: .private, lastActivityAt: nil, summary: nil)
        case .github, .gitlab:
            return CodeHostFixtures.repository(host, path: "octocat/hello", id: "1", branch: "main")
        }
    }

    private func actions(_ name: AnalyticsAction) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.parameters[AnalyticsParameterKey.actionName] == .string(name.rawValue) }
    }

    private func makeList(_ provider: any CodeHostProviding, host: CodeHostKind = .github) -> CodeIssuesViewModel {
        CodeIssuesViewModel(repository: repository(host), account: account(host), storage: storage, keychain: keychain,
                            analytics: analytics, providers: MockIssueProviderFactory(provider: provider),
                            notificationCenter: notifications)
    }

    private func makeDetail(_ provider: any CodeHostProviding, host: CodeHostKind = .github, number: Int = 117,
                            issue: CodeIssue? = nil, flags: FeatureFlags = .testing([:])) -> CodeIssueDetailViewModel {
        CodeIssueDetailViewModel(repository: repository(host), account: account(host), number: number, issue: issue, storage: storage,
                                 keychain: keychain, analytics: analytics, providers: MockIssueProviderFactory(provider: provider),
                                 featureFlags: flags, accessCache: accessCache, notificationCenter: notifications)
    }

    private func makeNewIssue(_ provider: any CodeHostProviding, host: CodeHostKind = .github) -> CodeNewIssueViewModel {
        CodeNewIssueViewModel(repository: repository(host), account: account(host), storage: storage, keychain: keychain,
                              analytics: analytics, providers: MockIssueProviderFactory(provider: provider), accessCache: accessCache,
                              notificationCenter: notifications)
    }

    // MARK: - List

    func testListReadsEveryChipAndCountsThem() async {
        let provider = MockIssueProvider(host: .github)
        provider.pages = [
            MockIssueProvider.key(.open, cursor: nil): CodeIssueFixtures.page([117, 112, 101], next: "2"),
            MockIssueProvider.key(.assignedToMe, cursor: nil): CodeIssueFixtures.page([117]),
            MockIssueProvider.key(.mine, cursor: nil): CodeIssueFixtures.page([117, 112]),
            MockIssueProvider.key(.closed, cursor: nil): CodeIssueFixtures.page([90], state: .closed)
        ]
        let sut = makeList(provider)

        await sut.load()

        let state = sut.uiState
        XCTAssertEqual(state.filter, .open)
        XCTAssertEqual(state.issues.map(\.number), [117, 112, 101])
        XCTAssertEqual(state.count(of: .open), "3+", "More pages: a lower bound")
        XCTAssertEqual(state.count(of: .assignedToMe), "1")
        XCTAssertEqual(state.count(of: .mine), "2")
        XCTAssertEqual(state.count(of: .closed), "1")
        XCTAssertEqual(CodeIssuesCopy.filterTitle(.open, count: state.count(of: .open)), "Open · 3+")
        XCTAssertEqual(Set(provider.calls), Set(CodeIssueFilter.filters(for: .github).map { "issues:\(MockIssueProvider.key($0, cursor: nil))" }))

        sut.setFilter(.closed)
        XCTAssertEqual(sut.uiState.issues.map(\.number), [90], "A chip shows its own page, no new call")
        XCTAssertEqual(provider.calls.count, 4)
    }

    func testListPagesTheSelectedChip() async {
        let provider = MockIssueProvider(host: .github)
        provider.pages = [
            MockIssueProvider.key(.open, cursor: nil): CodeIssueFixtures.page([1, 2], next: "2"),
            MockIssueProvider.key(.open, cursor: "2"): CodeIssueFixtures.page([2, 3])
        ]
        let sut = makeList(provider)
        await sut.load()

        await sut.loadMoreIfNeeded(after: CodeIssueFixtures.issue(1))
        XCTAssertFalse(provider.calls.contains("issues:open|2"), "Only after the last row")
        await sut.loadMoreIfNeeded(after: CodeIssueFixtures.issue(2))

        XCTAssertEqual(sut.uiState.issues.map(\.number), [1, 2, 3], "Duplicates dropped")
        XCTAssertFalse(sut.uiState.hasMore)
        XCTAssertEqual(sut.uiState.count(of: .open), "3")
    }

    func testListFailedPageOffersRetryAndAFailedChipShowsItsError() async {
        let provider = MockIssueProvider(host: .github)
        provider.pages = [
            MockIssueProvider.key(.open, cursor: nil): CodeIssueFixtures.page([1], next: "2"),
            MockIssueProvider.key(.open, cursor: "2"): .failure(.server(statusCode: 500)),
            MockIssueProvider.key(.closed, cursor: nil): .failure(.missingScope)
        ]
        let sut = makeList(provider)
        await sut.load()

        await sut.loadMore()
        XCTAssertNotNil(sut.uiState.loadMoreError)
        XCTAssertEqual(sut.uiState.issues.map(\.number), [1])

        sut.setFilter(.closed)
        XCTAssertNotNil(sut.uiState.error)
        XCTAssertNil(sut.uiState.count(of: .closed), "No count for a chip that failed")
        XCTAssertNil(sut.uiState.loadMoreError, "Another chip, a fresh start")
    }

    func testListEmptyChipAndRefreshIsTracked() async {
        let sut = makeList(MockIssueProvider(host: .gitlab), host: .gitlab)
        await sut.refresh()

        XCTAssertTrue(sut.uiState.issues.isEmpty)
        XCTAssertTrue(sut.uiState.page.hasLoaded)
        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.count(of: .open), "0")
        XCTAssertEqual(actions(.refresh).last?.parameters[AnalyticsParameterKey.screenName], .string(AnalyticsScreen.codeIssues.rawValue))
    }

    func testListReloadsWhenAnIssueOfThisRepositoryChanges() async {
        let provider = MockIssueProvider(host: .github)
        provider.pages = [MockIssueProvider.key(.open, cursor: nil): CodeIssueFixtures.page([1])]
        let sut = makeList(provider)
        await sut.load()
        provider.pages[MockIssueProvider.key(.open, cursor: nil)] = CodeIssueFixtures.page([2, 1])

        notifications.post(name: .codeIssuesDidChange, object: "other:repo")
        notifications.post(name: .codeIssuesDidChange, object: repository(.github).id)
        try? await Task.sleep(for: .milliseconds(50))
        await sut.reloadTask?.value

        XCTAssertEqual(sut.uiState.issues.map(\.number), [2, 1])
        XCTAssertEqual(provider.calls.filter { $0 == "issues:open|-" }.count, 2, "Only this repository's change reloads")
    }

    func testAzureWorkItemRowsShowTypeStateAndAssignee() async throws {
        let clock = FakeClock(now: Date())
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .azureDevOps, clock: clock).first?.repository)
        let list = CodeIssuesViewModel(repository: repository, account: account(.azureDevOps), storage: storage, keychain: keychain,
                                       analytics: analytics,
                                       providers: MockIssueProviderFactory(provider: FakeCodeHostProvider(host: .azureDevOps, clock: clock)),
                                       notificationCenter: notifications)
        await list.load()

        let bug = try XCTUnwrap(list.uiState.issues.first { $0.number == 4821 })
        XCTAssertEqual(bug.workItem?.type, "Bug")
        XCTAssertTrue(CodeIssueRow.meta(of: bug, host: .azureDevOps).hasPrefix("Bug 4821 · Active · Jordan Avery"),
                      CodeIssueRow.meta(of: bug, host: .azureDevOps))
        XCTAssertEqual(CodeIssuesCopy.title(.azureDevOps), "Work Items")
    }

    /// The prototype's Work items chips: Assigned to Me (selected) / Active /
    /// New / Resolved, each counted from the process state; a resolved work
    /// item assigned to you leaves Assigned to Me.
    func testAzureWorkItemChipsFollowTheProcessStates() async throws {
        let clock = FakeClock(now: Date())
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .azureDevOps, clock: clock).first?.repository)
        let list = CodeIssuesViewModel(repository: repository, account: account(.azureDevOps), storage: storage, keychain: keychain,
                                       analytics: analytics,
                                       providers: MockIssueProviderFactory(provider: FakeCodeHostProvider(host: .azureDevOps, clock: clock)),
                                       notificationCenter: notifications)
        XCTAssertEqual(list.uiState.filters, [.assignedToMe, .active, .new, .resolved])
        XCTAssertEqual(list.uiState.filter, .assignedToMe)
        await list.load()

        XCTAssertEqual(Set(list.uiState.issues.map(\.number)), [4821, 4790], "Assigned to you, not resolved")
        XCTAssertEqual(list.uiState.count(of: .active), "2")
        XCTAssertEqual(list.uiState.count(of: .new), "2")
        XCTAssertEqual(list.uiState.count(of: .resolved), "3", "Resolved, and the closed ones")
        XCTAssertNil(list.uiState.count(of: .closed), "No GitHub chips on Azure DevOps")
        list.setFilter(.resolved)
        XCTAssertTrue(list.uiState.issues.contains { $0.number == 4655 }, "The resolved bug")
        XCTAssertEqual(CodeIssuesCopy.filterTitle(.resolved, count: "3"), "Resolved · 3")
    }

    func testGitHubAndGitLabKeepTheFourIssueChips() {
        XCTAssertEqual(CodeIssueFilter.filters(for: .github), [.open, .assignedToMe, .mine, .closed])
        XCTAssertEqual(CodeIssueFilter.filters(for: .gitlab), [.open, .assignedToMe, .mine, .closed])
    }

    func testGitHubRowMetaShowsNumberAuthorAndTasks() {
        var issue = CodeIssueFixtures.issue(117, author: "r1b2ns", body: "- [ ] a\n- [ ] b\n- [ ] c\n- [ ] d\n- [ ] e")
        issue.updatedAt = nil
        XCTAssertEqual(CodeIssueRow.meta(of: issue, host: .github), "#117 · r1b2ns · 0/5 tasks")
        issue.body = nil
        issue.commentCount = 2
        XCTAssertEqual(CodeIssueRow.meta(of: issue, host: .github), "#117 · r1b2ns · 2 comments")
    }

    // MARK: - Detail: tasks

    func testDetailLoadsTheIssueAndItsComments() async {
        let provider = MockIssueProvider(host: .github)
        provider.detailResult = .success(CodeIssueFixtures.issue(117, body: CodeIssueFixtures.taskBody))
        provider.commentsResult = .success([CodeIssueComment(id: "c1", author: "lukas", body: "Hi", createdAt: nil, webURL: nil)])
        let sut = makeDetail(provider, issue: CodeIssueFixtures.issue(117, title: "From the row"))
        XCTAssertEqual(sut.uiState.issue?.title, "From the row", "The row shows until the detail answers")

        await sut.load()

        XCTAssertEqual(sut.uiState.issue?.taskProgress, CodeTaskProgress(completed: 1, total: 3))
        XCTAssertEqual(sut.uiState.comments?.map(\.id), ["c1"])
        XCTAssertTrue(sut.uiState.canToggleTasks)
        XCTAssertTrue(sut.uiState.offersNotPlanned)
        XCTAssertFalse(sut.uiState.showsProject, "No project row without the projects flag")
    }

    func testToggleTaskIsOptimisticThenSavesTheBody() async throws {
        let provider = MockIssueProvider(host: .github)
        provider.detailResult = .success(CodeIssueFixtures.issue(117, body: CodeIssueFixtures.taskBody))
        let gate = AsyncGate()
        provider.writeGate = gate
        let sut = makeDetail(provider)
        await sut.load()

        sut.toggleTask(0)
        XCTAssertEqual(sut.uiState.issue?.taskProgress, CodeTaskProgress(completed: 2, total: 3), "Checked at once")
        XCTAssertTrue(sut.uiState.isSavingTasks)
        sut.toggleTask(1)
        await gate.open()
        await sut.writeTask?.value

        XCTAssertFalse(sut.uiState.isSavingTasks)
        XCTAssertEqual(provider.edits.count, 1, "A second toggle waits for the first")
        XCTAssertEqual(provider.edits.first?.body, "## Scope\n\n- [x] One\n- [ ] Two\n- [x] Three")
        XCTAssertNil(provider.edits.first?.state)
        XCTAssertEqual(sut.uiState.issue?.taskProgress, CodeTaskProgress(completed: 2, total: 3))
        let event = try XCTUnwrap(actions(.toggleIssueTask).last)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.enabled], .bool(true))
    }

    func testToggleTaskRollsBackWhenTheHostRefuses() async {
        let provider = MockIssueProvider(host: .gitlab)
        var issue = CodeIssueFixtures.issue(12, body: CodeIssueFixtures.taskBody)
        issue.hostTaskProgress = CodeTaskProgress(completed: 1, total: 3)
        provider.detailResult = .success(issue)
        provider.editResult = .failure(.server(statusCode: 500))
        let sut = makeDetail(provider, host: .gitlab, number: 12)
        await sut.load()

        sut.toggleTask(2)
        XCTAssertEqual(sut.uiState.issue?.taskProgress, CodeTaskProgress(completed: 0, total: 3))
        await sut.writeTask?.value

        XCTAssertEqual(sut.uiState.issue?.body, CodeIssueFixtures.taskBody, "Back as it was")
        XCTAssertEqual(sut.uiState.issue?.taskProgress, CodeTaskProgress(completed: 1, total: 3))
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertFalse(sut.uiState.offersNotPlanned, "GitLab has no close reason")
    }

    func testToggleTaskOnAReadOnlyTokenRollsBackAndShowsTheSheet() async {
        let provider = MockIssueProvider(host: .github)
        provider.detailResult = .success(CodeIssueFixtures.issue(117, body: CodeIssueFixtures.taskBody))
        provider.editResult = .failure(.missingScope)
        let sut = makeDetail(provider)
        await sut.load()

        sut.toggleTask(0)
        await sut.writeTask?.value

        XCTAssertEqual(sut.uiState.issue?.body, CodeIssueFixtures.taskBody)
        XCTAssertTrue(sut.uiState.tokenFlow.isShowingSheet)
        XCTAssertNil(sut.uiState.errorMessage)

        // Known read-only now: the next write shows the sheet without a call.
        sut.closeReadOnlySheet(updateToken: false)
        sut.readOnlySheetDidDismiss()
        sut.close(.completed)
        XCTAssertTrue(sut.uiState.tokenFlow.isShowingSheet)
        XCTAssertEqual(provider.edits.count, 1)
        XCTAssertTrue(actions(.closeIssue).isEmpty, "Refused before any call")

        // A new token asks the host again.
        sut.tokenUpdateDidFinish()
        sut.close(.completed)
        await sut.writeTask?.value
        XCTAssertEqual(provider.edits.count, 2)
    }

    func testAzureTasksAreReadOnly() async {
        let provider = MockIssueProvider(host: .azureDevOps)
        provider.detailResult = .success(CodeIssueFixtures.issue(4790, body: CodeIssueFixtures.taskBody))
        let sut = makeDetail(provider, host: .azureDevOps, number: 4790)
        await sut.load()

        sut.toggleTask(0)

        XCTAssertFalse(sut.uiState.canToggleTasks)
        XCTAssertEqual(sut.uiState.issue?.body, CodeIssueFixtures.taskBody)
        XCTAssertTrue(provider.edits.isEmpty)
    }

    // MARK: - Detail: state and comments

    func testCloseAsNotPlannedThenReopen() async throws {
        let provider = MockIssueProvider(host: .github)
        var issue = CodeIssueFixtures.issue(117)
        issue.subIssues = [CodeIssueReference(number: 118, title: "Spike", state: .closed)]
        provider.detailResult = .success(issue)
        let sut = makeDetail(provider)
        await sut.load()

        sut.close(.notPlanned)
        XCTAssertTrue(sut.uiState.isChangingState)
        await sut.writeTask?.value

        XCTAssertEqual(provider.edits.last?.state, .closed)
        XCTAssertEqual(provider.edits.last?.closeReason, .notPlanned)
        XCTAssertEqual(sut.uiState.issue?.state, .closed)
        XCTAssertEqual(sut.uiState.issue?.closeReason, .notPlanned)
        XCTAssertEqual(sut.uiState.issue?.subIssues.map(\.number), [118], "Kept from the detail")
        XCTAssertEqual(actions(.closeIssue).last?.parameters[AnalyticsParameterKey.closeReason], .string("not_planned"))

        sut.reopen()
        await sut.writeTask?.value
        XCTAssertEqual(provider.edits.last?.state, .open)
        XCTAssertNil(provider.edits.last?.closeReason)
        XCTAssertEqual(sut.uiState.issue?.state, .open)
        XCTAssertEqual(actions(.reopenIssue).last?.parameters[AnalyticsParameterKey.result], .string("success"))
    }

    func testAzureCloseSendsNoReason() async {
        let provider = MockIssueProvider(host: .azureDevOps)
        provider.detailResult = .success(CodeIssueFixtures.issue(4790))
        let sut = makeDetail(provider, host: .azureDevOps, number: 4790)
        await sut.load()

        sut.close(.completed)
        await sut.writeTask?.value

        XCTAssertEqual(provider.edits.last?.state, .closed)
        XCTAssertNil(provider.edits.last?.closeReason)
    }

    func testCommentIsAppendedAndTellsTheList() async {
        let provider = MockIssueProvider(host: .github)
        var issue = CodeIssueFixtures.issue(117)
        issue.commentCount = 0
        provider.detailResult = .success(issue)
        let sut = makeDetail(provider)
        await sut.load()
        let repositoryId = repository(.github).id
        let changed = expectation(forNotification: .codeIssuesDidChange, object: nil, notificationCenter: notifications) { note in
            note.object as? String == repositoryId
        }

        let sent = await sut.sendComment("  Looks good  ")

        await fulfillment(of: [changed], timeout: 1)
        XCTAssertTrue(sent)
        XCTAssertEqual(sut.uiState.comments?.map(\.body), ["Looks good"])
        XCTAssertEqual(sut.uiState.issue?.commentCount, 1)
        XCTAssertNotNil(sut.uiState.toast)
        let empty = await sut.sendComment("   ")
        XCTAssertFalse(empty)
        XCTAssertEqual(provider.calls.filter { $0 == "comment:117" }.count, 1)
    }

    func testCommentFailureKeepsTheText() async {
        let provider = MockIssueProvider(host: .github)
        provider.detailResult = .success(CodeIssueFixtures.issue(117))
        provider.commentResult = .failure(.server(statusCode: 502))
        let sut = makeDetail(provider)
        await sut.load()

        let sent = await sut.sendComment("Hello")

        XCTAssertFalse(sent, "The field keeps the text")
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertEqual(sut.uiState.comments?.count, 0)
    }

    func testDetailFailureShowsTheError() async {
        let provider = MockIssueProvider(host: .github)
        provider.detailResult = .failure(.notFound)
        let sut = makeDetail(provider)

        await sut.load()

        XCTAssertNil(sut.uiState.issue)
        XCTAssertNotNil(sut.uiState.error)
    }

    // MARK: - New issue

    func testNewIssueNeedsATitleAndCreates() async throws {
        let provider = MockIssueProvider(host: .github)
        provider.labelsResult = .success([CodeLabel(name: "bug", colorHex: "ff0000"), CodeLabel(name: "docs", colorHex: nil)])
        let sut = makeNewIssue(provider)
        await sut.load()

        XCTAssertEqual(sut.uiState.labelOptions.map(\.name), ["bug", "docs"])
        XCTAssertEqual(sut.uiState.viewerName, "octocat")
        XCTAssertFalse(sut.uiState.canCreate)
        sut.setTitle("   ")
        XCTAssertFalse(sut.uiState.canCreate, "A blank title")
        await sut.create()
        XCTAssertTrue(provider.drafts.isEmpty)

        sut.setTitle(" Kyoto sync crashes ")
        sut.setBody("## Problem")
        sut.insert(.taskList)
        sut.insert(.bold)
        sut.toggleLabel("bug")
        sut.toggleLabel("docs")
        sut.toggleLabel("docs")
        sut.setAssignToMe(true)
        XCTAssertTrue(sut.uiState.canCreate)
        await sut.create()

        let draft = try XCTUnwrap(provider.drafts.first)
        XCTAssertEqual(draft.title, "Kyoto sync crashes")
        XCTAssertEqual(draft.body, "## Problem\n- [ ] Task **bold**")
        XCTAssertEqual(draft.labels, ["bug"])
        XCTAssertEqual(draft.assignees, ["octocat"])
        XCTAssertNil(draft.workItemType)
        XCTAssertEqual(sut.uiState.created?.number, 118)
        XCTAssertFalse(sut.uiState.canCreate, "Created once")
        XCTAssertEqual(CodeIssuesCopy.created(try XCTUnwrap(sut.uiState.created), host: .github), "Issue #118 Created")
        XCTAssertEqual(actions(.createIssue).last?.parameters[AnalyticsParameterKey.result], .string("success"))
    }

    func testMarkdownToolsAppendOnTheirOwnLineOrAfterASpace() {
        XCTAssertEqual(CodeMarkdownTool.bold.applied(to: ""), "**bold**")
        XCTAssertEqual(CodeMarkdownTool.code.applied(to: "Use"), "Use `code`")
        XCTAssertEqual(CodeMarkdownTool.taskList.applied(to: "Steps\n"), "Steps\n- [ ] Task")
        XCTAssertEqual(CodeMarkdownTool.taskList.applied(to: "Steps"), "Steps\n- [ ] Task")
    }

    func testNewIssueOnAReadOnlyTokenShowsTheBanner() async {
        let provider = MockIssueProvider(host: .gitlab)
        provider.createResult = .failure(.missingScope)
        let sut = makeNewIssue(provider, host: .gitlab)
        sut.setTitle("Crash")

        await sut.create()

        XCTAssertTrue(sut.uiState.isReadOnly)
        XCTAssertFalse(sut.uiState.canCreate)
        XCTAssertNil(sut.uiState.created)
        XCTAssertNil(sut.uiState.errorMessage)

        // The next sheet knows at once.
        let again = makeNewIssue(provider, host: .gitlab)
        XCTAssertTrue(again.uiState.isReadOnly)

        // "Update Token", then the wizard closes: Create works again.
        sut.updateToken()
        XCTAssertTrue(sut.uiState.tokenFlow.isShowingTokenUpdate)
        sut.tokenUpdateDidFinish()
        XCTAssertFalse(sut.uiState.isReadOnly)
        XCTAssertTrue(sut.uiState.canCreate)
    }

    func testNewIssueFailureShowsTheAlertAndKeepsTheForm() async {
        let provider = MockIssueProvider(host: .github)
        provider.createResult = .failure(.server(statusCode: 500))
        let sut = makeNewIssue(provider)
        sut.setTitle("Crash")

        await sut.create()

        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertNil(sut.uiState.created)
        XCTAssertTrue(sut.uiState.canCreate, "Try again")
    }

    func testNewAzureWorkItemTakesItsTypeAndNoLabels() async throws {
        let provider = MockIssueProvider(host: .azureDevOps)
        let sut = makeNewIssue(provider, host: .azureDevOps)
        await sut.load()

        XCTAssertFalse(sut.uiState.offersLabels)
        XCTAssertFalse(provider.calls.contains("labels"))
        XCTAssertEqual(sut.uiState.workItemTypes, ["Bug", "User Story", "Task", "Feature"])
        XCTAssertEqual(sut.uiState.workItemType, "Bug")
        sut.setWorkItemType("Epic")
        XCTAssertEqual(sut.uiState.workItemType, "Bug", "Only the offered types")
        sut.setWorkItemType("User Story")
        sut.setTitle("Banner")
        await sut.create()

        XCTAssertEqual(try XCTUnwrap(provider.drafts.first).workItemType, "User Story")
    }

    // MARK: - Repository home

    func testHomeMenuFollowsTheBoardWithIssuesBehindTheFlag() {
        func home(_ host: CodeHostKind, issues: Bool) -> CodeRepositoryHomeViewModel {
            CodeRepositoryHomeViewModel(repository: repository(host), account: account(host), storage: storage, keychain: keychain,
                                        analytics: analytics, providers: MockIssueProviderFactory(provider: MockIssueProvider(host: host)),
                                        featureFlags: .testing([.codeBrowsing: true, .codeIssues: issues]),
                                        accessCache: CodeHostWriteAccessCache(notificationCenter: notifications),
                                        discoveryAccessCache: CodeHostWriteAccessCache(notificationCenter: notifications),
                                        notificationCenter: notifications, flagChanges: Empty().eraseToAnyPublisher())
        }
        XCTAssertEqual(home(.github, issues: true).uiState.menuItems,
                       [.pullRequests, .issues, .runs, .releases, .commits, .branches, .tags, .contributors])
        XCTAssertEqual(home(.github, issues: false).uiState.menuItems,
                       [.pullRequests, .runs, .releases, .commits, .branches, .tags, .contributors])
        XCTAssertEqual(home(.azureDevOps, issues: true).uiState.menuItems, [.pullRequests, .issues, .runs, .commits, .branches, .tags])
        XCTAssertTrue(CodeRepositoryMenuItem.issues.isNew)
    }

    func testHomeCountsOpenIssuesAndRecountsAfterAChange() async {
        let provider = MockIssueProvider(host: .github)
        provider.pages = [MockIssueProvider.key(.open, cursor: nil): CodeIssueFixtures.page([1, 2, 3])]
        let sut = CodeRepositoryHomeViewModel(repository: repository(.github), account: account(.github), storage: storage,
                                              keychain: keychain, analytics: analytics,
                                              providers: MockIssueProviderFactory(provider: provider),
                                              featureFlags: .testing([.codeBrowsing: true, .codeIssues: true]),
                                              accessCache: CodeHostWriteAccessCache(notificationCenter: notifications),
                                              discoveryAccessCache: CodeHostWriteAccessCache(notificationCenter: notifications),
                                              notificationCenter: notifications, flagChanges: Empty().eraseToAnyPublisher())

        await sut.load()
        XCTAssertEqual(sut.uiState.openIssueCount?.text, "3")

        provider.pages[MockIssueProvider.key(.open, cursor: nil)] = CodeIssueFixtures.page([1, 2], next: "2")
        notifications.post(name: .codeIssuesDidChange, object: repository(.github).id)
        try? await Task.sleep(for: .milliseconds(50))
        await sut.issueCountTask?.value
        XCTAssertEqual(sut.uiState.openIssueCount?.text, "2+")
    }

    func testHomeDoesntReadIssuesWithTheFlagOff() async {
        let provider = MockIssueProvider(host: .github)
        let sut = CodeRepositoryHomeViewModel(repository: repository(.github), account: account(.github), storage: storage,
                                              keychain: keychain, analytics: analytics,
                                              providers: MockIssueProviderFactory(provider: provider),
                                              featureFlags: .testing([.codeBrowsing: true, .codeIssues: false]),
                                              accessCache: CodeHostWriteAccessCache(notificationCenter: notifications),
                                              discoveryAccessCache: CodeHostWriteAccessCache(notificationCenter: notifications),
                                              notificationCenter: notifications, flagChanges: Empty().eraseToAnyPublisher())

        await sut.load()

        XCTAssertNil(sut.uiState.openIssueCount)
        XCTAssertFalse(provider.calls.contains { $0.hasPrefix("issues:") })
    }

    // MARK: - Fake data

    func testFakeCreateEditCommentAndReadOnlyGitLab() async throws {
        let clock = FakeClock(now: Date())
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock).first?.repository)

        let created = try await provider.createIssue(CodeIssueDraft(title: "New one", body: "- [ ] a", labels: ["bug"]), in: repository)
        XCTAssertEqual(created.number, 120, "After the catalog's issues and sub-issues")
        XCTAssertEqual(created.labels.first?.colorHex, "ff3b30")
        let open = try await provider.issues(in: repository, filter: .open, viewer: nil, cursor: nil).items
        XCTAssertTrue(open.contains { $0.number == 120 })

        _ = try await provider.editIssue(number: FakeCodeDiscoveryCatalog.taskIssueNumber,
                                         CodeIssueEdit(state: .closed, closeReason: .notPlanned), in: repository)
        let closed = try await provider.issues(in: repository, filter: .closed, viewer: nil, cursor: nil).items
        XCTAssertEqual(closed.first { $0.number == FakeCodeDiscoveryCatalog.taskIssueNumber }?.closeReason, .notPlanned)

        let before = try await provider.issueComments(number: FakeCodeDiscoveryCatalog.taskIssueNumber, in: repository).count
        _ = try await provider.addIssueComment("Hi", number: FakeCodeDiscoveryCatalog.taskIssueNumber, in: repository)
        let after = try await provider.issueComments(number: FakeCodeDiscoveryCatalog.taskIssueNumber, in: repository)
        XCTAssertEqual(after.count, before + 1)
        XCTAssertEqual(after.last?.body, "Hi")

        let subIssue = try await provider.issueDetail(number: 118, in: repository)
        XCTAssertEqual(subIssue.title, "Spike: park service API", "A sub-issue opens")

        let gitlab = FakeCodeHostProvider(host: .gitlab, clock: clock)
        let gitlabRepository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .gitlab, clock: clock).first?.repository)
        do {
            _ = try await gitlab.createIssue(CodeIssueDraft(title: "x", body: ""), in: gitlabRepository)
            XCTFail("GitLab's fake token only reads")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }
}
