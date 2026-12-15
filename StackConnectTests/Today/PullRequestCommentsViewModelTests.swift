import XCTest
@testable import StackConnect

/// The PR comments screen (plan `today.md` §8, board 3) from stored data:
/// the header, its status and checks, the comments written since the
/// previous opening, and "Open in …".
@MainActor
final class PullRequestCommentsViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let account = CodeHostFixtures.account(.github, id: "code.1")
    private let repository = CodeHostFixtures.repository(.github, path: "octo/hello", id: "hello")

    override func setUp() async throws {
        storage = MockPersistentStorable()
    }

    private func target(_ number: Int = 7, title: String? = "From the card") -> TodayPullRequestTarget {
        TodayPullRequestTarget(repository: repository, accountId: account.id, number: number, title: title)
    }

    private func comment(_ id: String, pull: Int = 7, minutesAgo: Double, path: String? = nil, author: String = "ana") -> CodeComment {
        CodeComment(id: id, pullRequestNumber: pull, author: author, body: "Body \(id)", filePath: path, line: path == nil ? nil : 4,
                    createdAt: now.addingTimeInterval(-minutesAgo * 60), webURL: URL(string: "https://github.com/octo/hello/pull/\(pull)#\(id)"))
    }

    private func run(_ id: String, branch: String, minutesAgo: Double, _ conclusion: CodePipelineConclusion = .succeeded) -> CodePipelineRun {
        CodePipelineRun(id: id, name: "CI", branch: branch, commitSHA: nil, state: .completed, conclusion: conclusion,
                        rawStatus: "success", startedAt: now.addingTimeInterval(-minutesAgo * 60), finishedAt: nil, webURL: nil)
    }

    private func seed(pulls: [CodePullRequest] = [], comments: [CodeComment] = [], events: [CodeActivityEvent] = [],
                      runs: [CodePipelineRun] = [], user: CodeHostUser? = nil) async throws {
        let snapshot = CodeHostRepositorySnapshot(accountId: account.id, repository: repository, runs: runs, pullRequests: pulls,
                                                  tags: [], tagsFirstSeenAt: [:], fetchedAt: now, comments: comments, events: events)
        try await storage.save(snapshot, id: snapshot.storageId)
        if let user {
            let accountSnapshot = CodeHostAccountSnapshot(accountId: account.id, user: user, watchedRepositoryIds: [repository.id])
            try await storage.save(accountSnapshot, id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        }
    }

    private func makeSUT(_ target: TodayPullRequestTarget? = nil, at date: Date? = nil) -> PullRequestCommentsViewModel {
        let clock = date ?? now
        return PullRequestCommentsViewModel(target: target ?? self.target(), account: account, storage: storage, now: { clock })
    }

    // MARK: - Header

    func testTheHeaderShowsTheStoredPullRequestItsStatusAndTheSourceBranchsChecks() async throws {
        var pull = CodeHostFixtures.pull(7)
        pull.sourceBranch = "feature/x"
        pull.requestedReviewers = ["octocat"]
        try await seed(pulls: [pull],
                       runs: [run("old", branch: "feature/x", minutesAgo: 60, .failed), run("new", branch: "feature/x", minutesAgo: 5),
                              run("main", branch: "main", minutesAgo: 1)],
                       user: CodeHostUser(login: "octocat"))
        let sut = makeSUT()

        await sut.load()

        let state = sut.uiState
        XCTAssertTrue(state.hasLoaded)
        XCTAssertEqual(state.title, "PR 7", "the stored title over the card's")
        XCTAssertEqual(state.reference, "#7")
        XCTAssertEqual(state.status, .open)
        XCTAssertTrue(state.awaitsYourReview)
        XCTAssertEqual(state.latestRun?.id, "new", "the newest run of the source branch")
        XCTAssertEqual(state.webURL?.absoluteString, "https://example.com/pull/7")
    }

    func testADraftAndAMergedPullRequest() async throws {
        try await seed(pulls: [CodeHostFixtures.pull(7, draft: true)])
        let draft = makeSUT()
        await draft.load()
        XCTAssertEqual(draft.uiState.status, .draft)

        let merge = CodeActivityEvent(id: "m", kind: .merge, actor: "bo", ref: "main", title: "Merged title", number: 9,
                                      date: now, webURL: URL(string: "https://github.com/octo/hello/pull/9"))
        try await seed(events: [merge])
        let merged = makeSUT(target(9, title: nil))
        await merged.load()

        XCTAssertEqual(merged.uiState.status, .merged)
        XCTAssertNil(merged.uiState.pullRequest)
        XCTAssertNil(merged.uiState.latestRun)
        XCTAssertEqual(merged.uiState.title, "Merged title", "from the merge event once it left the open list")
        XCTAssertEqual(merged.uiState.webURL?.absoluteString, "https://github.com/octo/hello/pull/9")
    }

    func testAnUnknownPullRequestKeepsTheCardsTitleAndOpensTheRepository() async throws {
        try await seed()
        let sut = makeSUT(target(5))

        await sut.load()

        XCTAssertNil(sut.uiState.status)
        XCTAssertEqual(sut.uiState.title, "From the card")
        XCTAssertTrue(sut.uiState.isEmpty)
        XCTAssertEqual(sut.uiState.webURL, repository.webURL)
    }

    // MARK: - Comments

    func testAtTheFirstOpeningEveryCommentIsNew() async throws {
        try await seed(comments: [comment("c1", minutesAgo: 30), comment("other", pull: 8, minutesAgo: 1),
                                  comment("c2", minutesAgo: 5, path: "Sources/App.swift")])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.newComments.map(\.id), ["c2", "c1"], "this pull request's only, newest first")
        XCTAssertTrue(sut.uiState.earlierComments.isEmpty)
        XCTAssertEqual(sut.uiState.newComments.first?.location, "Sources/App.swift:4")
    }

    func testCommentsAfterThePreviousOpeningAreNewAndAReloadKeepsThem() async throws {
        try await seed(comments: [comment("c1", minutesAgo: 120)])
        let first = makeSUT(at: now.addingTimeInterval(-60 * 60))
        await first.load()
        try await seed(comments: [comment("c2", minutesAgo: 10), comment("c1", minutesAgo: 120)])
        let sut = makeSUT()

        await sut.load()
        await sut.load()

        XCTAssertEqual(sut.uiState.newComments.map(\.id), ["c2"])
        XCTAssertEqual(sut.uiState.earlierComments.map(\.id), ["c1"])
        let stored = await PullRequestCommentsReadStore(storage: storage).lastOpened(target().readKey)
        XCTAssertEqual(stored, now, "this opening is remembered")
    }

    /// Regression: the token's user's own comments counted as new.
    func testYourOwnCommentsAreNeverNew() async throws {
        try await seed(comments: [comment("c1", minutesAgo: 120)])
        let first = makeSUT(at: now.addingTimeInterval(-60 * 60))
        await first.load()
        try await seed(comments: [comment("mine", minutesAgo: 5, author: "OctoCat"), comment("theirs", minutesAgo: 10),
                                  comment("c1", minutesAgo: 120)],
                       user: CodeHostUser(login: "octocat"))
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.newComments.map(\.id), ["theirs"])
        XCTAssertEqual(sut.uiState.earlierComments.map(\.id), ["mine", "c1"], "yours stay with the earlier ones, newest first")
    }

    func testAtTheFirstOpeningYourOwnCommentsAreNotNew() async throws {
        try await seed(comments: [comment("mine", minutesAgo: 5, author: "octocat"), comment("theirs", minutesAgo: 30)],
                       user: CodeHostUser(login: "octocat"))
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.newComments.map(\.id), ["theirs"])
        XCTAssertEqual(sut.uiState.earlierComments.map(\.id), ["mine"])
    }

    func testTheReadStateForgetsTheLeastRecentlyOpened() {
        var state = PullRequestCommentsReadState()
        for index in 0..<(PullRequestCommentsReadState.cap + 3) {
            state.markOpened("pr.\(index)", at: now.addingTimeInterval(Double(index)))
        }

        XCTAssertEqual(state.lastOpenedAt.count, PullRequestCommentsReadState.cap)
        XCTAssertNil(state.lastOpenedAt["pr.0"])
        XCTAssertNotNil(state.lastOpenedAt["pr.\(PullRequestCommentsReadState.cap + 2)"])
    }

    func testGitLabWritesMergeRequestsWithAnExclamationMark() {
        XCTAssertEqual(CodeHostKind.gitlab.pullRequestReference(42), "!42")
        XCTAssertEqual(CodeHostKind.azureDevOps.pullRequestReference(42), "!42", "Azure DevOps writes !42 too (prototype)")
        XCTAssertEqual(CodeHostKind.github.pullRequestReference(42), "#42")
    }
}
