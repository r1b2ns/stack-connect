import XCTest
import SwiftUI
import StackProtocols
@testable import StackConnect

/// Pull request reviews, phase 5 (Merge board): the methods offered and
/// their defaults per host, the readiness list and every blocked state with
/// its reason, the read-only token, a moved head, a merge (merged state,
/// detail read again, open lists updated) and failures keeping the sheet.
@MainActor
final class CodePullRequestMergeTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var reader: MockCodePullRequestReader!
    private var writer: MockCodePullRequestWriter!
    private var factory: MockCodePullRequestProviderFactory!
    private var accessCache: CodeHostWriteAccessCache!
    private var center: NotificationCenter!

    private let account = CodeHostFixtures.account(.github, id: "gh-1")

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        reader = MockCodePullRequestReader()
        writer = MockCodePullRequestWriter()
        factory = MockCodePullRequestProviderFactory(provider: MockCodeHostProvider(host: .github), browser: MockCodeHostBrowser(),
                                                     reader: reader, writer: writer)
        accessCache = CodeHostWriteAccessCache(notificationCenter: NotificationCenter())
        center = NotificationCenter()
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        reader = nil
        writer = nil
        factory = nil
        accessCache = nil
        center = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func repository(_ host: CodeHostKind = .github) -> CodeRepository {
        switch host {
        case .github:      return CodeHostFixtures.repository(.github, path: "octo/hello", id: "1", branch: "main")
        case .gitlab:      return CodeHostFixtures.repository(.gitlab, path: "octo/mobile/hello", id: "2", branch: "main")
        case .azureDevOps: return CodeHostFixtures.repository(.azureDevOps, path: "octo/Mobile/Hello", id: "3", branch: "main")
        }
    }

    private func detail(_ number: Int = 47, methods: [CodeMergeMethod] = [.merge, .squash, .rebase],
                        defaultMethod: CodeMergeMethod? = .squash, mergeability: CodePullRequestMergeability = .mergeable,
                        deletesBranch: Bool = false, fork: Bool = false, state: CodePullRequestState = .open,
                        headSHA: String? = "head-sha") -> CodePullRequestDetail {
        var detail = CodePullRequestFixtures.detail(number, state: state, headSHA: headSHA)
        detail.title = "fix(today): card opens the detail"
        detail.sourceBranch = "fix/today-card"
        detail.allowedMergeMethods = methods
        detail.defaultMergeMethod = defaultMethod
        detail.mergeability = mergeability
        detail.deletesSourceBranchByDefault = deletesBranch
        detail.isFromFork = fork
        return detail
    }

    private func makeSUT(_ detail: CodePullRequestDetail? = nil, host: CodeHostKind = .github) -> CodePullRequestMergeViewModel {
        CodePullRequestMergeViewModel(detail: detail ?? self.detail(), repository: repository(host), account: account, keychain: keychain,
                                      analytics: analytics, providers: factory, accessCache: accessCache, notificationCenter: center)
    }

    private func state(_ detail: CodePullRequestDetail, host: CodeHostKind = .github) -> CodePullRequestMergeUiState {
        CodePullRequestMergeUiState(repository: repository(host), account: account, detail: detail)
    }

    private func mergeCalls() -> [CodeMergeOptions] {
        writer.calls.compactMap { if case .merge(let options) = $0 { return options } else { return nil } }
    }

    // MARK: - Methods and defaults

    func testOffersOnlyTheRepositorysMethodsStartingWithItsDefault() {
        let sut = makeSUT(detail(methods: [.merge, .squash, .rebase], defaultMethod: .squash))
        XCTAssertEqual(sut.uiState.methods, [.merge, .squash, .rebase])
        XCTAssertEqual(sut.uiState.sheet.method, .squash)

        let onlyRebase = makeSUT(detail(methods: [.rebase], defaultMethod: .merge))
        XCTAssertEqual(onlyRebase.uiState.methods, [.rebase])
        XCTAssertEqual(onlyRebase.uiState.sheet.method, .rebase, "A default the repository doesn't allow isn't offered")

        onlyRebase.selectMethod(.squash)
        XCTAssertEqual(onlyRebase.uiState.sheet.method, .rebase, "Not allowed: ignored")

        let azure = makeSUT(detail(methods: [.merge, .squash, .rebase, .rebaseMerge], defaultMethod: .squash), host: .azureDevOps)
        XCTAssertEqual(azure.uiState.methods.count, 4)
        XCTAssertEqual(CodeMergeCopy.methodTitle(.rebaseMerge, host: .azureDevOps), "Semi-Linear")
        XCTAssertEqual(CodeMergeCopy.methodTitle(.merge, host: .github), "Merge Commit")
    }

    func testEachHostsDefaultTitleAndMessage() {
        let github = state(detail(defaultMethod: .squash))
        XCTAssertEqual(github.sheet.title, "fix(today): card opens the detail (#47)")
        XCTAssertEqual(github.sheet.message, "")
        XCTAssertTrue(github.takesTitle)
        XCTAssertEqual(CodeMergeDefaults.title(for: .merge, detail: detail(), repository: repository()),
                       "Merge pull request #47 from octo/fix/today-card")
        XCTAssertEqual(CodeMergeDefaults.message(for: .merge, detail: detail(), repository: repository()), "fix(today): card opens the detail")
        XCTAssertEqual(CodeMergeDefaults.title(for: .merge, detail: detail(fork: true), repository: repository()), "",
                       "A fork's branch owner isn't known: no made-up title")
        XCTAssertNil(CodeMergeDefaults.title(for: .rebase, detail: detail(), repository: repository()))

        let gitlab = state(detail(methods: [.merge, .squash], defaultMethod: .merge), host: .gitlab)
        XCTAssertFalse(gitlab.takesTitle, "GitLab takes a message only")
        XCTAssertEqual(gitlab.sheet.message,
                       "Merge branch 'fix/today-card' into 'main'\n\nfix(today): card opens the detail\n\nSee merge request octo/mobile/hello!47")
        XCTAssertEqual(CodeMergeDefaults.message(for: .squash, detail: detail(), repository: repository(.gitlab)),
                       "fix(today): card opens the detail")

        let azure = state(detail(defaultMethod: .squash), host: .azureDevOps)
        XCTAssertEqual(azure.sheet.message, "Merged PR 47: fix(today): card opens the detail")
        XCTAssertNil(CodeMergeDefaults.message(for: .rebase, detail: detail(), repository: repository(.azureDevOps)))
        XCTAssertNil(CodeMergeDefaults.message(for: .fastForward, detail: detail(), repository: repository(.gitlab)))
    }

    func testPickingAMethodRefreshesOnlyUntouchedFieldsAndIsTracked() {
        let sut = makeSUT(detail(defaultMethod: .squash))
        sut.setMessage("Keep this body")

        sut.selectMethod(.merge)

        XCTAssertEqual(sut.uiState.sheet.title, "Merge pull request #47 from octo/fix/today-card")
        XCTAssertEqual(sut.uiState.sheet.message, "Keep this body", "Edited: kept")
        let taps = analytics.taps(of: .mergeMethod)
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(taps.first?.parameters[AnalyticsParameterKey.method], .string("merge"))
        XCTAssertEqual(taps.first?.parameters[AnalyticsParameterKey.screenName], .string("code_pull_request_merge"))

        sut.selectMethod(.rebase)
        XCTAssertFalse(sut.uiState.takesTitle)
        XCTAssertFalse(sut.uiState.takesMessage)
        XCTAssertEqual(sut.uiState.options.title, nil)
        XCTAssertEqual(sut.uiState.options.message, nil, "Rebase writes no commit message")
    }

    func testTheTitleAndMessageAreSentOnlyWhenEdited() {
        let sut = makeSUT(detail(defaultMethod: .squash))
        XCTAssertNil(sut.uiState.options.title, "The host's own default applies")
        XCTAssertNil(sut.uiState.options.message)
        XCTAssertEqual(sut.uiState.options.expectedHeadSHA, "head-sha")

        sut.setTitle("fix: card")
        sut.setMessage("Body")

        XCTAssertEqual(sut.uiState.options.title, "fix: card")
        XCTAssertEqual(sut.uiState.options.message, "Body")
    }

    func testDeleteBranchFollowsTheHostAndIsTracked() {
        let sut = makeSUT(detail(deletesBranch: false))
        XCTAssertFalse(sut.uiState.sheet.deleteSourceBranch)

        sut.setDeleteSourceBranch(true)

        XCTAssertTrue(sut.uiState.options.deleteSourceBranch)
        XCTAssertEqual(analytics.taps(of: .deleteBranch).first?.parameters[AnalyticsParameterKey.enabled], .bool(true))

        let managed = makeSUT(detail(deletesBranch: true))
        XCTAssertTrue(managed.uiState.sheet.deleteSourceBranch, "Defaults to the host's setting")
        XCTAssertTrue(managed.uiState.isDeletionHostManaged)
        managed.setDeleteSourceBranch(false)
        XCTAssertTrue(managed.uiState.options.deleteSourceBranch, "GitHub deletes it anyway: the switch stays on")

        let gitlab = makeSUT(detail(deletesBranch: true), host: .gitlab)
        XCTAssertFalse(gitlab.uiState.isDeletionHostManaged)
        gitlab.setDeleteSourceBranch(false)
        XCTAssertFalse(gitlab.uiState.options.deleteSourceBranch)

        let fork = makeSUT(detail(fork: true))
        fork.setDeleteSourceBranch(true)
        XCTAssertFalse(fork.uiState.canDeleteSourceBranch)
        XCTAssertFalse(fork.uiState.options.deleteSourceBranch, "A fork's branch isn't ours to delete")
    }

    // MARK: - Readiness and blocks

    func testAMergeablePullRequestIsAllGreen() {
        var state = state(detail())
        state.checks = CodeCommitChecks(runs: [], status: .succeeded)
        state.reviewers = [CodePullRequestFixtures.reviewer("diego-s", .approved),
                           CodePullRequestFixtures.reviewer("me", .approved, viewer: true)]

        XCTAssertEqual(state.readiness.map(\.mark), [.ok, .ok, .ok, .ok])
        XCTAssertEqual(state.readiness[1].kind, .approvals(approvers: ["diego-s", "You"]))
        XCTAssertFalse(state.isBlocked)
        XCTAssertTrue(state.canMerge)
        XCTAssertNil(CodeMergeCopy.blockedReason(state.blocks, host: .github, source: "a", target: "main"))
    }

    func testEveryBlockedStateDisablesMergeWithItsReason() {
        let cases: [(CodePullRequestMergeBlock, CodeMergeReadinessItem.Kind, CodeMergeReadinessItem.Mark, String)] = [
            (.checksFailing, .checksFailing, .blocking, "Merging opens up once the required checks pass."),
            (.checksPending, .checksPending, .warning, "Required checks are still running. Merging opens up once they pass."),
            (.changesRequested, .changesRequested, .blocking, "A reviewer requested changes. Merging opens up once they approve."),
            (.conflicts, .conflicts, .blocking, "Resolve the conflicts on GitHub or in your editor and push again."),
            (.behindTarget, .behindTarget, .warning, "Update fix/today-card with main before merging."),
            (.draft, .draft, .blocking, "This pull request is a draft. Mark it as ready for review on GitHub before merging."),
            (.unresolvedThreads, .unresolvedThreads, .blocking, "Resolve every thread before merging.")
        ]
        for (block, kind, mark, reason) in cases {
            let sut = makeSUT(detail(mergeability: .blocked([block])))
            XCTAssertTrue(sut.uiState.isBlocked, "\(block)")
            XCTAssertFalse(sut.uiState.canMerge, "\(block)")
            XCTAssertTrue(sut.uiState.readiness.contains(CodeMergeReadinessItem(kind: kind, mark: mark)), "\(block)")
            XCTAssertEqual(CodeMergeCopy.blockedReason(sut.uiState.blocks, host: .github, source: "fix/today-card", target: "main"), reason)
        }

        let missing = state(detail(mergeability: .blocked([.approvalsMissing(2)])))
        XCTAssertTrue(missing.readiness.contains(CodeMergeReadinessItem(kind: .approvalsMissing(2), mark: .blocking)))
        let policy = state(detail(mergeability: .blocked([.policy("Work item linking")])), host: .azureDevOps)
        XCTAssertTrue(policy.readiness.contains(CodeMergeReadinessItem(kind: .policy("Work item linking"), mark: .blocking)))
        XCTAssertNotNil(CodeMergeCopy.blockedReason(policy.blocks, host: .azureDevOps, source: "a", target: "main"))
        XCTAssertEqual(CodeMergeCopy.reason(for: .draft, host: .gitlab, source: "a", target: "main"),
                       "This merge request is a draft. Mark it as ready on GitLab before merging.")
    }

    func testABlockedMergeIsNotSent() async {
        let sut = makeSUT(detail(mergeability: .blocked([.checksFailing, .changesRequested])))
        await sut.present()

        await sut.merge()

        XCTAssertTrue(mergeCalls().isEmpty)
        XCTAssertTrue(analytics.taps(of: .confirmMerge).isEmpty)
        XCTAssertEqual(CodeMergeCopy.blockedReason(sut.uiState.blocks, host: .github, source: "a", target: "main")?
            .components(separatedBy: "\n").count, 2, "One line per block")
    }

    func testAnUnknownMergeabilityLetsTheCallDecide() async {
        writer.error = CodePullRequestWriteError.actionRejected(hostMessage: "Base branch was modified.")
        let sut = makeSUT(detail(mergeability: .unknown))

        XCTAssertEqual(sut.uiState.readiness, [CodeMergeReadinessItem(kind: .unknown, mark: .unknown)])
        XCTAssertTrue(sut.uiState.canMerge)
        await sut.present()
        await sut.merge()

        XCTAssertEqual(mergeCalls().count, 1)
        XCTAssertEqual(sut.uiState.sheet.errorMessage, CodeReviewCopy.message(for: .actionRejected(hostMessage: "Base branch was modified."),
                                                                                 host: .github))
        XCTAssertTrue(sut.uiState.sheet.isPresented, "The sheet stays")
    }

    func testMergeShowsOnlyOnOpenPullRequests() {
        XCTAssertTrue(state(detail(state: .open)).canShowMerge)
        XCTAssertTrue(state(detail(state: .draft)).canShowMerge, "A draft explains why it's blocked")
        XCTAssertFalse(state(detail(state: .merged)).canShowMerge)
        XCTAssertFalse(state(detail(state: .closed)).canShowMerge)
    }

    // MARK: - Read-only token

    func testAKnownReadOnlyTokenKeepsMergeOnAndOpensTheReadOnlySheet() async {
        writer.access = .readOnly
        let sut = makeSUT()

        await sut.present()

        XCTAssertTrue(sut.uiState.isKnownReadOnly)
        XCTAssertTrue(sut.uiState.canMerge, "Merge stays on and explains")
        XCTAssertEqual(analytics.taps(of: .merge).first?.parameters[AnalyticsParameterKey.screenName], .string("code_pull_request_detail"))

        await sut.merge()

        XCTAssertTrue(mergeCalls().isEmpty, "No call with a read-only token")
        XCTAssertTrue(sut.uiState.sheet.tokenFlow.isShowingSheet)
        XCTAssertEqual(analytics.results(of: .mergePullRequest), [.failure])
        XCTAssertEqual(CodeWritePurpose.merge.writePermission(.gitlab), "api")
    }

    func testA403MarksTheTokenReadOnlyAndOpensTheSheet() async {
        writer.error = CodeHostError.missingScope
        let sut = makeSUT()
        await sut.present()

        await sut.merge()

        XCTAssertTrue(sut.uiState.sheet.tokenFlow.isShowingSheet)
        XCTAssertTrue(sut.uiState.isKnownReadOnly)
        XCTAssertEqual(accessCache.access(accountId: account.id, repositoryId: repository().id), .readOnly)
        XCTAssertNil(sut.uiState.sheet.result)
    }

    // MARK: - Head moved

    func testANewPushOffersReloadAndKeepsTheFields() async {
        writer.error = CodePullRequestWriteError.headChanged
        var reloads = 0
        let sut = makeSUT()
        sut.onReloadPullRequest = { reloads += 1 }
        await sut.present()
        sut.setTitle("fix: my title")

        await sut.merge()

        XCTAssertEqual(sut.uiState.sheet.errorMessage, "New commits were pushed. Reload and review them before merging.")
        XCTAssertTrue(sut.uiState.sheet.offersReload)
        XCTAssertEqual(sut.uiState.sheet.title, "fix: my title")
        XCTAssertTrue(sut.uiState.sheet.isPresented)
        XCTAssertEqual(analytics.actions(of: .mergePullRequest).last?.parameters[AnalyticsParameterKey.errorCode], .string("head_changed"))

        await sut.reloadAfterHeadChange()

        XCTAssertEqual(reloads, 1)
        XCTAssertNil(sut.uiState.sheet.errorMessage)
        XCTAssertFalse(sut.uiState.sheet.offersReload)

        var moved = detail(headSHA: "new-head")
        moved.allowedMergeMethods = [.merge]
        sut.update(detail: moved)
        XCTAssertEqual(sut.uiState.options.expectedHeadSHA, "new-head")
        XCTAssertEqual(sut.uiState.sheet.method, .merge, "A method no longer allowed falls back")
        XCTAssertEqual(sut.uiState.sheet.title, "fix: my title", "Edited title kept")
    }

    // MARK: - Merged

    func testAMergeShowsTheMergedStateTellsTheListsAndReadsThePullRequestAgain() async {
        var posted: [CodePullRequestMergedEvent] = []
        let observer = center.addObserver(forName: .codePullRequestMerged, object: nil, queue: nil) { notification in
            if let event = CodePullRequestMergedEvent(notification) { posted.append(event) }
        }
        defer { center.removeObserver(observer) }
        var reloads = 0
        let sut = makeSUT(detail(defaultMethod: .squash))
        sut.onReloadPullRequest = { reloads += 1 }
        await sut.present()
        sut.setDeleteSourceBranch(true)

        await sut.merge()
        await sut.mergeRefresh?.value

        XCTAssertEqual(mergeCalls(), [CodeMergeOptions(method: .squash, deleteSourceBranch: true, expectedHeadSHA: "head-sha")])
        let result = sut.uiState.sheet.result
        XCTAssertEqual(result, CodeMergeResult(number: 47, host: .github, targetBranch: "main", sourceBranch: "fix/today-card",
                                               deletedSourceBranch: true))
        XCTAssertFalse(sut.uiState.canMerge, "Merged once")
        XCTAssertEqual(posted, [CodePullRequestMergedEvent(accountId: account.id, repositoryId: repository().id, number: 47)])
        XCTAssertEqual(reloads, 1)
        XCTAssertEqual(analytics.taps(of: .confirmMerge).first?.parameters[AnalyticsParameterKey.method], .string("squash"))
        let action = analytics.actions(of: .mergePullRequest).last
        XCTAssertEqual(analytics.results(of: .mergePullRequest), [.success])
        XCTAssertEqual(action?.parameters[AnalyticsParameterKey.method], .string("squash"))
        XCTAssertEqual(action?.parameters[AnalyticsParameterKey.kind], .string("github"))
        if let result {
            XCTAssertEqual(CodeMergeCopy.doneTitle(result), "Pull Request #47 Merged")
            XCTAssertEqual(CodeMergeCopy.doneMessage(result), "Merged into main. The branch fix/today-card was deleted.")
        }
        XCTAssertEqual(CodeMergeCopy.backToList(.gitlab), "Back to Merge Requests")
    }

    func testFailuresKeepTheSheetAndWhatWasTyped() async {
        for error: Error in [CodeHostError.offline, CodeHostError.actionRejected, CodeHostError.server(statusCode: 500)] {
            writer.error = error
            let sut = makeSUT()
            await sut.present()
            sut.setTitle("typed title")
            sut.setMessage("typed body")
            sut.setDeleteSourceBranch(true)

            await sut.merge()

            XCTAssertTrue(sut.uiState.sheet.isPresented, "\(error)")
            XCTAssertNotNil(sut.uiState.sheet.errorMessage, "\(error)")
            XCTAssertFalse(sut.uiState.sheet.offersReload)
            XCTAssertFalse(sut.uiState.sheet.isMerging)
            XCTAssertNil(sut.uiState.sheet.result)
            XCTAssertEqual(sut.uiState.sheet.title, "typed title")
            XCTAssertEqual(sut.uiState.sheet.message, "typed body")
            XCTAssertTrue(sut.uiState.sheet.deleteSourceBranch)
            XCTAssertTrue(sut.uiState.canMerge, "Try again")

            sut.dismiss()
            await sut.present()
            XCTAssertEqual(sut.uiState.sheet.title, "typed title", "Closing and reopening keeps it too")
        }
    }

    func testWithoutCredentialsNothingIsSent() async {
        keychain = MockKeyStorable()
        let sut = makeSUT()
        await sut.present()

        await sut.merge()

        XCTAssertTrue(mergeCalls().isEmpty)
        XCTAssertNotNil(sut.uiState.sheet.errorMessage)
    }

    // MARK: - Detail, list and home

    func testTheDetailReadsThePullRequestAgainAfterAMerge() async throws {
        let storage = MockPersistentStorable()
        reader.detailResult = .success(detail(48, defaultMethod: .squash))
        let sut = CodePullRequestDetailViewModel(pull: CodePullRequestFixtures.pull(48), repository: repository(), account: account,
                                                 storage: storage, keychain: keychain, analytics: analytics, providers: factory,
                                                 accessCache: accessCache, notificationCenter: center)
        await sut.load()
        let merge = try XCTUnwrap(sut.merge)
        XCTAssertTrue(merge.uiState.canShowMerge)
        reader.detailResult = .success(detail(48, state: .merged))

        await merge.present()
        await merge.merge()
        await merge.mergeRefresh?.value

        XCTAssertEqual(reader.detailCalls, [48, 48])
        XCTAssertEqual(sut.uiState.state, .merged)
        XCTAssertFalse(merge.uiState.canShowMerge, "Merge leaves the detail's bar")
    }

    func testTheOpenListDropsAMergedPullRequestAndTheHomeCountsOneLess() async {
        let provider = MockCodeHostProvider(host: .github, user: .success(CodeHostUser(login: "me")))
        let factory = MockCodePullRequestProviderFactory(provider: provider, browser: MockCodeHostBrowser(), reader: reader, writer: writer)
        provider.pullRequests[repository().id] = .success([CodePullRequestFixtures.pull(48), CodePullRequestFixtures.pull(47)])
        let list = CodePullRequestListViewModel(repository: repository(), account: account, storage: MockPersistentStorable(),
                                                keychain: keychain, analytics: analytics, providers: factory,
                                                featureFlags: .testing([.codeBrowsing: true]), notificationCenter: center)
        let home = CodeRepositoryHomeViewModel(repository: repository(), account: account, storage: MockPersistentStorable(),
                                               keychain: keychain, analytics: analytics, providers: factory, notificationCenter: center)
        await list.load()
        await home.load()
        XCTAssertEqual(home.uiState.pullRequestCount?.count, 2)

        list.didMerge(CodePullRequestMergedEvent(accountId: "other", repositoryId: repository().id, number: 47))
        list.didMerge(CodePullRequestMergedEvent(accountId: account.id, repositoryId: "9", number: 47))
        XCTAssertEqual(list.uiState.pullRequests.map(\.number), [48, 47], "Another account's or repository's merge")

        center.post(name: .codePullRequestMerged,
                    object: CodePullRequestMergedEvent(accountId: account.id, repositoryId: repository().id, number: 47))
        for _ in 0..<100 where list.uiState.pullRequests.count == 2 || home.uiState.pullRequestCount?.count == 2 {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(list.uiState.pullRequests.map(\.number), [48])
        XCTAssertNil(list.uiState.reviewSummaries[47])
        XCTAssertEqual(home.uiState.pullRequestCount?.count, 1)
    }

    func testALowerBoundCountIsLeftAlone() async {
        let provider = MockCodeHostProvider(host: .github)
        let factory = MockCodePullRequestProviderFactory(provider: provider, browser: MockCodeHostBrowser(), reader: reader, writer: writer)
        provider.pullRequestCounts[repository().id] = .success(CodePullRequestCount(count: 100, isLowerBound: true))
        let home = CodeRepositoryHomeViewModel(repository: repository(), account: account, storage: MockPersistentStorable(),
                                               keychain: keychain, analytics: analytics, providers: factory, notificationCenter: center)
        await home.load()

        home.didMerge(CodePullRequestMergedEvent(accountId: account.id, repositoryId: repository().id, number: 47))

        XCTAssertEqual(home.uiState.pullRequestCount, CodePullRequestCount(count: 100, isLowerBound: true))
    }

    // MARK: - Analytics names

    func testAnalyticsNames() {
        XCTAssertEqual(AnalyticsScreen.codePullRequestMerge.rawValue, "code_pull_request_merge")
        let buttons: [AnalyticsButton] = [.merge, .mergeMethod, .deleteBranch, .confirmMerge]
        XCTAssertEqual(buttons.map(\.rawValue), ["merge", "merge_method", "delete_branch", "confirm_merge"])
        XCTAssertEqual(AnalyticsAction.mergePullRequest.rawValue, "merge_pull_request")
        XCTAssertEqual(AnalyticsParameterKey.method, "method")
        XCTAssertEqual(CodeMergeMethod.allCases.map(\.analyticsValue), ["merge", "squash", "rebase", "rebase_merge", "fast_forward"])
        for raw in buttons.map(\.rawValue) + ["code_pull_request_merge", "merge_pull_request"] {
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
    }
}

/// The phase 4 check's fixes, each with its regression test.
@MainActor
final class CodePullRequestReviewFixesTests: XCTestCase {

    func testYourOwnCommentsReadYou() {
        let own = CodeReviewComment(id: "1", author: "r1b2ns", body: "Hi", createdAt: nil, isViewer: true)
        let other = CodeReviewComment(id: "2", author: "diego-s", body: "Hi", createdAt: nil)
        let unknown = CodeReviewComment(id: "3", author: nil, body: "Hi", createdAt: nil)

        XCTAssertEqual(CodeReviewCommentView.authorName(of: own), "You")
        XCTAssertEqual(CodeReviewCommentView.authorName(of: other), "diego-s")
        XCTAssertEqual(CodeReviewCommentView.authorName(of: unknown), CodePullRequestCopy.someone)
    }

    func testAReviewWithoutASummaryShowsItsVerdictAsALine() {
        XCTAssertEqual(CodeReviewCommentView.verdictLine(verdict: .changesRequested, body: ""), .changesRequested)
        XCTAssertEqual(CodeReviewCommentView.verdictLine(verdict: .approved, body: "  \n"), .approved)
        XCTAssertNil(CodeReviewCommentView.verdictLine(verdict: .changesRequested, body: "Please page"), "A body keeps the badge")
        XCTAssertNil(CodeReviewCommentView.verdictLine(verdict: nil, body: ""))
        XCTAssertEqual(CodePullRequestCopy.verdictLine(.changesRequested, host: .github).text, "Requested changes")
        XCTAssertEqual(CodePullRequestCopy.verdictLine(.changesRequested, host: .github).systemImage, "exclamationmark.circle.fill")
        XCTAssertEqual(CodePullRequestCopy.verdictLine(.approved, host: .github).text, "Approved these changes")
    }

    func testTheSentStateMatchesTheVerdict() {
        XCTAssertEqual(CodeReviewPalette.sentSymbol(.comment), "text.bubble.fill")
        XCTAssertEqual(CodeReviewPalette.sentSymbol(.approve), "checkmark")
        XCTAssertEqual(CodeReviewPalette.sentSymbol(.requestChanges), "exclamationmark")
        XCTAssertNotEqual(CodeReviewPalette.tint(.approve), CodeReviewPalette.tint(.requestChanges))
    }

    func testGitLabSaysMergeRequest() {
        XCTAssertEqual(CodeReviewCopy.summaryPlaceholder(.gitlab), "Leave a general comment on the merge request")
        XCTAssertEqual(CodeReviewCopy.summaryPlaceholder(.github), "Leave a general comment on the pull request")
        XCTAssertEqual(CodeReviewCopy.generalCommentPlaceholder(.gitlab), "Comment on the merge request")
        XCTAssertEqual(CodeReviewCopy.verdictHelp(.approve, host: .gitlab, isAvailable: false),
                       "You can\u{2019}t approve your own merge request.")
        XCTAssertEqual(CodeMergeCopy.sheetTitle("!47"), "Merge \u{00B7} !47")
        XCTAssertEqual(CodeWritePurpose.merge.writePermission(.github), "Pull requests + Contents: Read and write")
        XCTAssertEqual(CodeWritePurpose.merge.writePermission(.azureDevOps), "Code: Read & write")
    }

    func testDisabledActionsUseAReadableGrey() {
        func rgb(_ color: Color, _ style: UIUserInterfaceStyle) -> (CGFloat, CGFloat, CGFloat) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return (r, g, b)
        }
        func luminance(_ c: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
            func channel(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(c.0) + 0.7152 * channel(c.1) + 0.0722 * channel(c.2)
        }
        for style in [UIUserInterfaceStyle.light, .dark] {
            let fill = luminance(rgb(StackActionButtonLabel.disabledFill, style))
            let title = luminance(rgb(StackActionButtonLabel.disabledTitle, style))
            let ratio = (max(fill, title) + 0.05) / (min(fill, title) + 0.05)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(style.rawValue)")
        }
    }

    func testAccessibilityTextSizesMoveTheRepositoryExtrasBelowTheName() {
        typealias Row = CodeRepositoryRow<EmptyView>
        XCTAssertEqual(Row.ExtrasPlacement.placement(for: .large), .trailing)
        XCTAssertEqual(Row.ExtrasPlacement.placement(for: .xxxLarge), .trailing)
        XCTAssertEqual(Row.ExtrasPlacement.placement(for: .accessibility1), .below)
        XCTAssertEqual(Row.ExtrasPlacement.placement(for: .accessibility5), .below)
    }

    func testDeletingAnAccountForgetsWhenItsCommentsWereRead() async throws {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        try await storage.save(account, id: account.id)
        let store = PullRequestCommentsReadStore(storage: storage)
        await store.markOpened("gh-1.octo/hello.48", at: Date(timeIntervalSince1970: 1))
        await store.markOpened("gh-10.octo/hello.48", at: Date(timeIntervalSince1970: 2))

        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain)

        let deleted = await store.lastOpened("gh-1.octo/hello.48")
        let kept = await store.lastOpened("gh-10.octo/hello.48")
        XCTAssertNil(deleted)
        XCTAssertEqual(kept, Date(timeIntervalSince1970: 2), "An account whose id starts the same keeps its own")
    }

    func testOverlappingDraftWritesKeepEveryComment() async {
        let storage = MockPersistentStorable()
        let key = CodePullRequestKey(accountId: "acc", repository: CodeHostFixtures.repository(path: "o/r"), number: 1)
        let position = CodeReviewLinePosition(path: "a.swift", oldLine: nil, newLine: 1, side: .new)

        await withTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask {
                    let comment = CodeReviewDraftComment(id: "\(index)", position: position, body: "c\(index)",
                                                         createdAt: Date(timeIntervalSince1970: 1))
                    await CodeReviewDraftStore(storage: storage).addComment(comment, to: key)
                }
            }
        }

        let draft = await CodeReviewDraftStore(storage: storage).draft(for: key)
        XCTAssertEqual(Set(draft.comments.map(\.id)), Set((0..<20).map(String.init)), "No read-modify-write lost")
    }
}
