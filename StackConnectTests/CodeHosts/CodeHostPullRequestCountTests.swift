import XCTest
import StackProtocols
@testable import StackConnect

/// Open pull / merge request counts from one page per host ("100+" when
/// there are more), the repository list's bounded, rate-limit-aware row
/// loads, and its cache never outliving a deleted account.
@MainActor
final class CodeHostPullRequestCountTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() async throws {
        transport = nil
        try await super.tearDown()
    }

    private func pullsJSON(_ count: Int, gitlab: Bool = false) -> String {
        let items = (0..<count).map { index in
            gitlab ? #"{"iid":\#(index),"title":"MR"}"# : #"{"number":\#(index),"title":"PR"}"#
        }
        return "[" + items.joined(separator: ",") + "]"
    }

    // MARK: - Providers: one page only

    func testGitHubCountsOnePageAndShowsALowerBoundWhenThereIsMore() async throws {
        transport.on("/repos/o/r/pulls", headers: ["Link": #"<https://api.github.com/repos/o/r/pulls?page=2>; rel="next""#], body: pullsJSON(100))
        let sut = GitHubCodeHostProvider(token: "t", transport: transport)

        let count = try await sut.openPullRequestCount(in: CodeHostFixtures.repository(path: "o/r"))

        XCTAssertEqual(count, CodePullRequestCount(count: 100, isLowerBound: true))
        XCTAssertEqual(count.text, "100+")
        XCTAssertEqual(transport.requests.count, 1, "never the other pages")
        XCTAssertEqual(transport.requests.first?.queryValue("per_page"), "100")
        XCTAssertEqual(transport.requests.first?.queryValue("state"), "open")
    }

    func testGitHubSmallPageIsExact() async throws {
        transport.on("/repos/o/r/pulls", body: pullsJSON(3))
        let sut = GitHubCodeHostProvider(token: "t", transport: transport)

        let count = try await sut.openPullRequestCount(in: CodeHostFixtures.repository(path: "o/r"))

        XCTAssertEqual(count, CodePullRequestCount(count: 3, isLowerBound: false))
        XCTAssertEqual(count.text, "3")
    }

    func testGitLabUsesXTotalWhenPresent() async throws {
        transport.on("/api/v4/projects/42/merge_requests", headers: ["X-Total": "250", "X-Next-Page": "2"], body: pullsJSON(100, gitlab: true))
        let sut = GitLabCodeHostProvider(token: "t", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)

        let count = try await sut.openPullRequestCount(in: CodeHostFixtures.repository(.gitlab, id: "42"))

        XCTAssertEqual(count, CodePullRequestCount(count: 250, isLowerBound: false))
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests.first?.queryValue("state"), "opened")
    }

    func testGitLabWithoutXTotalIsALowerBoundWhenThereIsANextPage() async throws {
        transport.on("/api/v4/projects/42/merge_requests", headers: ["X-Next-Page": "2"], body: pullsJSON(100, gitlab: true))
        let sut = GitLabCodeHostProvider(token: "t", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)

        let count = try await sut.openPullRequestCount(in: CodeHostFixtures.repository(.gitlab, id: "42"))

        XCTAssertEqual(count, CodePullRequestCount(count: 100, isLowerBound: true))
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testAzureReadsTopHundredOnce() async throws {
        let items = (0..<100).map { #"{"pullRequestId":\#($0),"title":"PR"}"# }.joined(separator: ",")
        transport.on("/northwind/Mobile/_apis/git/repositories/guid/pullrequests", body: #"{"value":[\#(items)]}"#)
        let sut = AzureDevOpsCodeHostProvider(token: "t", organization: "northwind", transport: transport)
        let repository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/Trailhead", id: "guid")

        let count = try await sut.openPullRequestCount(in: repository)

        XCTAssertEqual(count, CodePullRequestCount(count: 100, isLowerBound: true))
        XCTAssertEqual(transport.requests.first?.queryValue("$top"), "100")
        XCTAssertEqual(transport.requests.count, 1)
    }

    // MARK: - CI summary service

    func testTheCISummaryCountsWithoutListingEveryPullRequest() async throws {
        let provider = MockCodeHostProvider(host: .github)
        let repository = CodeHostFixtures.repository(path: "o/r")
        provider.pullRequestCounts[repository.id] = .success(CodePullRequestCount(count: 100, isLowerBound: true))
        let account = CodeHostFixtures.account(.github)
        let sut = CodeCISummaryService(providers: FixedCodeHostProviderResolver(provider: provider))

        let summary = try await sut.summary(of: repository, account: account)

        XCTAssertEqual(summary.openPullRequestCount, 100)
        XCTAssertEqual(summary.openPullRequestCountIsLowerBound, true)
        XCTAssertEqual(provider.openPullRequestsCalls, 0)
        XCTAssertEqual(provider.pullRequestCountCalls, 1)
    }

    func testTheCIWidgetShowsALowerBound() {
        let rows = [CodeCIRepositoryRow]()
        XCTAssertFalse(CodeCIOverview.build(rows).openPullRequestCountIsLowerBound)
        XCTAssertEqual(CodeCIOverview.openRequestsText(100, host: .github, isLowerBound: true),
                       String(localized: "\(100)+ open pull requests"))
        XCTAssertEqual(CodeCIOverview.openRequestsText(100, host: .gitlab, isLowerBound: true),
                       String(localized: "\(100)+ open merge requests"))
        XCTAssertEqual(CodeRepositorySummary(latestRun: nil, openPullRequestCount: 100, loadedAt: Date(),
                                             openPullRequestCountIsLowerBound: true).openPullRequestCountText, "100+")
        XCTAssertEqual(CodeRepositorySummary(latestRun: nil, openPullRequestCount: 7, loadedAt: Date()).openPullRequestCountText, "7")
    }

    // MARK: - Repository list rows

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!

    private func makeList(provider: MockCodeHostProvider, account: AccountModel) -> CodeRepositoryListViewModel {
        CodeRepositoryListViewModel(account: account, storage: storage, keychain: keychain, analytics: MockAnalyticsTracker(),
                                    providers: MockCodeHostProviderFactory(provider: provider), statusProvider: MockAccountStatusProvider())
    }

    private func storedAccount() async throws -> AccountModel {
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        try await storage.save(account, id: account.id)
        return account
    }

    func testRowSummariesUseTheCountAndKeepTheLowerBound() async throws {
        let account = try await storedAccount()
        let provider = MockCodeHostProvider(host: .github)
        let repository = CodeHostFixtures.repository(path: "o/r")
        provider.pullRequestCounts[repository.id] = .success(CodePullRequestCount(count: 100, isLowerBound: true))
        let sut = makeList(provider: provider, account: account)

        await sut.loadSummaryIfNeeded(for: repository)

        XCTAssertEqual(sut.uiState.summaries[repository.id]?.openPullRequestCountText, "100+")
        XCTAssertEqual(provider.openPullRequestsCalls, 0, "never every pull request for a row")
    }

    func testAtMostFourRowsLoadAtOnce() async throws {
        let account = try await storedAccount()
        let provider = MockCodeHostProvider(host: .github)
        provider.runDelayNanoseconds = 30_000_000
        let repositories = (0..<12).map { CodeHostFixtures.repository(path: "o/r\($0)", id: "\($0)") }
        let sut = makeList(provider: provider, account: account)

        await withTaskGroup(of: Void.self) { group in
            for repository in repositories {
                group.addTask { await sut.loadSummaryIfNeeded(for: repository) }
            }
        }

        XCTAssertEqual(provider.runCalls, 12, "every row loads in the end")
        XCTAssertLessThanOrEqual(provider.maxInFlightRuns, CodeRepositoryListViewModel.maxConcurrentSummaryLoads)
        XCTAssertEqual(sut.uiState.summaries.count, 12)
        XCTAssertTrue(sut.uiState.loadingSummaryIds.isEmpty)
    }

    func testARateLimitStopsFurtherRowRequests() async throws {
        let account = try await storedAccount()
        let provider = MockCodeHostProvider(host: .github)
        let first = CodeHostFixtures.repository(path: "o/one", id: "1")
        let second = CodeHostFixtures.repository(path: "o/two", id: "2")
        provider.runs[first.id] = .failure(.rateLimited(retryAfter: 60))
        provider.pullRequestCounts[first.id] = .failure(.rateLimited(retryAfter: 60))
        let sut = makeList(provider: provider, account: account)

        await sut.loadSummaryIfNeeded(for: first)
        await sut.loadSummaryIfNeeded(for: second)

        XCTAssertTrue(sut.isSummaryRateLimited)
        XCTAssertEqual(provider.runCalls, 1, "no request after the host said to slow down")
        XCTAssertEqual(provider.pullRequestCountCalls, 1)
        XCTAssertNil(sut.uiState.summaries[second.id])
    }

    // MARK: - Cache after account deletion

    func testALateAnswerDoesNotRecreateTheCacheOfADeletedAccount() async throws {
        let account = try await storedAccount()
        let provider = MockCodeHostProvider(host: .github)
        let repository = CodeHostFixtures.repository(path: "o/r")
        provider.repositoriesResult = .success([repository])
        let sut = makeList(provider: provider, account: account)
        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: MockKeyStorable())

        await sut.load()
        await sut.loadSummaryIfNeeded(for: repository)

        let cache = try await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: account.id))
        XCTAssertNil(cache, "coderepos.<id> stays deleted")
    }

    func testTheCacheIsSavedWhileTheAccountExists() async throws {
        let account = try await storedAccount()
        let provider = MockCodeHostProvider(host: .github)
        let repository = CodeHostFixtures.repository(path: "o/r")
        provider.repositoriesResult = .success([repository])
        let sut = makeList(provider: provider, account: account)

        await sut.load()

        let cache = try await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: account.id))
        XCTAssertEqual(cache?.repositories, [repository])
    }
}

/// Hands out one provider for every account.
@MainActor
private struct FixedCodeHostProviderResolver: CodeHostProviderResolving {
    let provider: MockCodeHostProvider

    func provider(for account: AccountModel) -> (any CodeHostProviding)? {
        provider
    }
}
