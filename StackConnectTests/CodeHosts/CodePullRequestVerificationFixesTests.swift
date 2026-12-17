import XCTest
import SwiftUI
import StackProtocols
@testable import StackConnect

/// Pull request reviews, phase 6 (verification): the fixes found while
/// checking the feature, each with its regression test — GitLab's "!48" on
/// the list rows, Azure DevOps' "Rejected", the repository list counting a
/// merge, and "No checks on this pull request" in the merge sheet.
@MainActor
final class CodePullRequestVerificationFixesTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        storage = MockPersistentStorable()
        center = NotificationCenter()
    }

    override func tearDown() async throws {
        keychain = nil
        storage = nil
        center = nil
        try await super.tearDown()
    }

    // MARK: - 1. The host's reference on the rows

    func testRowsWriteTheNumberAsTheirHostDoes() {
        let pull = CodePullRequestFixtures.pull(48, author: "ana-lima")

        XCTAssertTrue(CodePullRequestRowLabel.detail(pull, host: .gitlab).hasPrefix("!48 · ana-lima"),
                      "GitLab rows read !48, as the detail's header")
        XCTAssertTrue(CodePullRequestRowLabel.detail(pull, host: .github).hasPrefix("#48 · ana-lima"))
        XCTAssertTrue(CodePullRequestRowLabel.detail(pull, host: .azureDevOps).hasPrefix("!48 · ana-lima"), "Azure DevOps rows read !48")
        XCTAssertFalse(CodePullRequestRowLabel.detail(pull, host: .gitlab).contains("#48"))
    }

    // MARK: - 2. Azure DevOps' verdict words

    func testAzureCallsARejectVoteRejected() {
        XCTAssertEqual(CodePullRequestCopy.verdict(.changesRequested, host: .azureDevOps).title, "Rejected")
        XCTAssertEqual(CodePullRequestCopy.verdict(.changesRequested, host: .azureDevOps).color, .red)
        XCTAssertEqual(CodePullRequestCopy.verdictLine(.changesRequested, host: .azureDevOps).text, "Rejected")
        XCTAssertEqual(CodePullRequestCopy.verdictLine(.changesRequested, host: .azureDevOps).systemImage, "exclamationmark.circle.fill")
        XCTAssertEqual(CodeReviewCommentView.Badge.verdict(.changesRequested, host: .azureDevOps).title, "Rejected")

        // Azure DevOps' other votes keep their own names.
        XCTAssertEqual(CodePullRequestCopy.verdict(.approvedWithSuggestions, host: .azureDevOps).title, "Approved with Suggestions")
        XCTAssertEqual(CodePullRequestCopy.verdict(.waitingForAuthor, host: .azureDevOps).title, "Waiting for Author")
        XCTAssertEqual(CodePullRequestCopy.verdictLine(.approvedWithSuggestions, host: .azureDevOps).text, "Approved with suggestions")
        XCTAssertEqual(CodePullRequestCopy.verdictLine(.waitingForAuthor, host: .azureDevOps).text, "Waiting for the author")
        XCTAssertEqual(CodePullRequestCopy.verdict(.approved, host: .azureDevOps).title, "Approved")
    }

    func testGitHubAndGitLabKeepRequestedChanges() {
        for host in [CodeHostKind.github, .gitlab] {
            XCTAssertEqual(CodePullRequestCopy.verdict(.changesRequested, host: host).title, "Changes Requested", "\(host)")
            XCTAssertEqual(CodePullRequestCopy.verdictLine(.changesRequested, host: host).text, "Requested changes", "\(host)")
            XCTAssertEqual(CodeReviewCommentView.Badge.verdict(.changesRequested, host: host).title, "Changes Requested", "\(host)")
        }
    }

    // MARK: - 3. The repository list counts a merge

    private func storedAccount() async throws -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        try await storage.save(account, id: account.id)
        return account
    }

    private func makeList(account: AccountModel, provider: MockCodeHostProvider) -> CodeRepositoryListViewModel {
        CodeRepositoryListViewModel(account: account, storage: storage, keychain: keychain, analytics: MockAnalyticsTracker(),
                                    providers: MockCodeHostProviderFactory(provider: provider), statusProvider: MockAccountStatusProvider(),
                                    notificationCenter: center)
    }

    private func cachedCount(accountId: String, repositoryId: String) async throws -> Int? {
        let cache = try await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: accountId))
        return cache?.summaries[repositoryId]?.openPullRequestCount
    }

    func testTheRepositoryListCountsOneLessAfterAMergeAndCachesIt() async throws {
        let account = try await storedAccount()
        let provider = MockCodeHostProvider(host: .github)
        let repository = CodeHostFixtures.repository(path: "o/r")
        provider.pullRequestCounts[repository.id] = .success(CodePullRequestCount(count: 3, isLowerBound: false))
        let sut = makeList(account: account, provider: provider)
        await sut.loadSummaryIfNeeded(for: repository)
        XCTAssertEqual(sut.uiState.summaries[repository.id]?.openPullRequestCount, 3)

        center.post(name: .codePullRequestMerged,
                    object: CodePullRequestMergedEvent(accountId: account.id, repositoryId: repository.id, number: 47))
        for _ in 0..<100 {
            if try await cachedCount(accountId: account.id, repositoryId: repository.id) == 2 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(sut.uiState.summaries[repository.id]?.openPullRequestCountText, "2")
        let cached = try await cachedCount(accountId: account.id, repositoryId: repository.id)
        XCTAssertEqual(cached, 2, "The next opening shows the lower count too")
    }

    func testTheRepositoryListLeavesALowerBoundAndOtherAccountsAlone() async throws {
        let account = try await storedAccount()
        let provider = MockCodeHostProvider(host: .github)
        let repository = CodeHostFixtures.repository(path: "o/r")
        let other = CodeHostFixtures.repository(path: "o/other", id: "2")
        provider.pullRequestCounts[repository.id] = .success(CodePullRequestCount(count: 100, isLowerBound: true))
        provider.pullRequestCounts[other.id] = .success(CodePullRequestCount(count: 1, isLowerBound: false))
        let sut = makeList(account: account, provider: provider)
        await sut.loadSummaryIfNeeded(for: repository)
        await sut.loadSummaryIfNeeded(for: other)

        await sut.didMerge(CodePullRequestMergedEvent(accountId: account.id, repositoryId: repository.id, number: 47))
        await sut.didMerge(CodePullRequestMergedEvent(accountId: "another", repositoryId: other.id, number: 9))
        await sut.didMerge(CodePullRequestMergedEvent(accountId: account.id, repositoryId: "unknown", number: 9))

        XCTAssertEqual(sut.uiState.summaries[repository.id]?.openPullRequestCountText, "100+")
        XCTAssertEqual(sut.uiState.summaries[other.id]?.openPullRequestCount, 1)

        await sut.didMerge(CodePullRequestMergedEvent(accountId: account.id, repositoryId: other.id, number: 9))
        await sut.didMerge(CodePullRequestMergedEvent(accountId: account.id, repositoryId: other.id, number: 8))
        XCTAssertEqual(sut.uiState.summaries[other.id]?.openPullRequestCount, 0, "Never below zero")
    }

    // MARK: - 4. No checks at all

    /// #47, mergeable (the fixture's mergeability is unknown: one "the host
    /// decides" line then).
    private func mergeableDetail() -> CodePullRequestDetail {
        var detail = CodePullRequestFixtures.detail(47)
        detail.mergeability = .mergeable
        return detail
    }

    private func mergeState(host: CodeHostKind, checks: CodeCommitChecks? = nil, hasNoChecks: Bool) -> CodePullRequestMergeUiState {
        var state = CodePullRequestMergeUiState(repository: CodeHostFixtures.repository(host, path: "o/r"),
                                                account: CodeHostFixtures.account(.github, id: "gh-1"),
                                                detail: mergeableDetail())
        state.checks = checks
        state.hasNoChecks = hasNoChecks
        return state
    }

    func testAPullRequestWithoutChecksSaysSoWithANeutralMark() {
        let state = mergeState(host: .github, hasNoChecks: true)
        let item = state.readiness[0]

        XCTAssertEqual(item, CodeMergeReadinessItem(kind: .noChecks, mark: .neutral))
        XCTAssertEqual(CodeMergeCopy.readiness(item, host: .github, source: "a", target: "main").detail, "No checks on this pull request.")
        XCTAssertEqual(CodeMergeCopy.readiness(item, host: .gitlab, source: "a", target: "main").detail, "No checks on this merge request.")
        XCTAssertEqual(CodeMergeCopy.readiness(item, host: .azureDevOps, source: "a", target: "main").detail, "No checks on this pull request.")
        XCTAssertEqual(CodePullRequestMergeSheet<CodePullRequestMergeViewModel>.mark(.neutral), .neutral)
        XCTAssertEqual(CodeMergeCopy.markLabel(.neutral), "Nothing to check")
        XCTAssertFalse(state.isBlocked, "No checks don't hold the merge")
    }

    func testUnknownChecksKeepTheOldLine() {
        let unknown = mergeState(host: .github, hasNoChecks: false)
        XCTAssertEqual(unknown.readiness[0], CodeMergeReadinessItem(kind: .checks(nil), mark: .ok))
        XCTAssertEqual(CodeMergeCopy.readiness(unknown.readiness[0], host: .github, source: "a", target: "main").detail,
                       "No required check is failing.")

        let green = mergeState(host: .github, checks: CodeCommitChecks(runs: [], status: .succeeded), hasNoChecks: false)
        XCTAssertEqual(green.readiness[0], CodeMergeReadinessItem(kind: .checks(.succeeded), mark: .ok))
    }

    func testReadingChecksTellsNoneFromUnknown() async {
        let repository = CodeHostFixtures.repository(.github, path: "o/r")
        let detail = CodePullRequestFixtures.detail(47)
        let reader = MockCodePullRequestReader()
        let browser = MockCodeHostBrowser()

        reader.checksResult = .success([])
        browser.statusesResult = .success([:])
        let none = await CodePullRequestDetailViewModel.checks(of: detail, in: repository, reader: reader, browser: browser)
        XCTAssertEqual(none, .empty)

        browser.statusesResult = .failure(.offline)
        let statusFailed = await CodePullRequestDetailViewModel.checks(of: detail, in: repository, reader: reader, browser: browser)
        XCTAssertEqual(statusFailed, .unknown)

        reader.checksResult = .failure(.offline)
        browser.statusesResult = .success([:])
        let runsFailed = await CodePullRequestDetailViewModel.checks(of: detail, in: repository, reader: reader, browser: browser)
        XCTAssertEqual(runsFailed, .unknown)

        reader.checksResult = .success([])
        let noBrowser = await CodePullRequestDetailViewModel.checks(of: detail, in: repository, reader: reader, browser: nil)
        XCTAssertEqual(noBrowser, .unknown)

        browser.statusesResult = .success(["head-sha": .succeeded])
        let status = await CodePullRequestDetailViewModel.checks(of: detail, in: repository, reader: reader, browser: browser)
        XCTAssertEqual(status, .checks(CodeCommitChecks(runs: [], status: .succeeded)))
    }

    func testTheDetailTellsTheMergeSheetThereAreNoChecks() async throws {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        let reader = MockCodePullRequestReader()
        reader.detailResult = .success(mergeableDetail())
        reader.checksResult = .success([])
        let browser = MockCodeHostBrowser()
        browser.statusesResult = .success([:])
        let factory = MockCodePullRequestProviderFactory(provider: MockCodeHostProvider(host: .github), browser: browser,
                                                         reader: reader, writer: MockCodePullRequestWriter())
        let sut = CodePullRequestDetailViewModel(pull: CodePullRequestFixtures.pull(47), repository: CodeHostFixtures.repository(path: "o/r"),
                                                 account: account, storage: storage, keychain: keychain, analytics: MockAnalyticsTracker(),
                                                 providers: factory, accessCache: CodeHostWriteAccessCache(notificationCenter: NotificationCenter()),
                                                 notificationCenter: center)

        await sut.load()

        XCTAssertTrue(sut.uiState.hasNoChecks)
        XCTAssertNil(sut.uiState.checks, "No checks card")
        let merge = try XCTUnwrap(sut.merge)
        XCTAssertTrue(merge.uiState.hasNoChecks)
        XCTAssertEqual(merge.uiState.readiness.first, CodeMergeReadinessItem(kind: .noChecks, mark: .neutral))
    }

    // MARK: - Merge sheet copy without an assumed gender

    /// Regression: "quando ele aprovar" assumed the reviewer is a man.
    func testTheChangesRequestedReasonDoesNotAssumeTheReviewersGender() throws {
        func value(_ locale: String) throws -> String {
            let path = try XCTUnwrap(Bundle.main.path(forResource: locale, ofType: "lproj"), locale)
            let bundle = try XCTUnwrap(Bundle(path: path))
            return String(localized: "code.merge.reason.changesRequested", bundle: bundle)
        }
        XCTAssertEqual(try value("pt-BR"), "Um revisor pediu mudanças. O merge fica liberado quando o revisor aprovar.")
        XCTAssertEqual(try value("pt-PT"), "Um revisor pediu alterações. O merge fica disponível quando o revisor aprovar.")
        XCTAssertFalse(try value("de").contains("sobald er "))
        XCTAssertFalse(try value("ru").contains("его"))
    }
}
