import XCTest
@testable import StackConnect

/// The activity parts of the code host sync (plan `today.md` §10 phase 3):
/// pull request comments and events read since the previous sync (the last
/// 3 days at first), merged with the stored ones and capped; a failing part
/// keeps its previous data; snapshots written before phase 3 still decode.
@MainActor
final class CodeHostActivitySyncTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var provider: MockCodeHostProvider!
    private var projects: ProjectStore!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    private let account = CodeHostFixtures.account(.github, id: "code.1")
    private let hello = CodeHostFixtures.repository(.github, path: "octo/hello", id: "hello")

    override func setUp() async throws {
        storage = MockPersistentStorable()
        provider = MockCodeHostProvider(host: .github, user: .success(CodeHostUser(login: "octocat")))
        projects = ProjectStore(storage: storage, notificationCenter: NotificationCenter())
        now = Date(timeIntervalSince1970: 1_800_000_000)
        try await storage.save(account, id: account.id)
        let cache = CodeRepositoryListCache(accountId: account.id, repositories: [hello], fetchedAt: now.addingTimeInterval(-3600))
        try await storage.save(cache, id: CodeRepositoryListCache.storageId(accountId: account.id))
    }

    private func makeSUT() -> CodeHostAccountSync {
        let clock = now
        return CodeHostAccountSync(account: account, provider: provider, storage: storage, projects: projects, now: { clock })
    }

    private func stored() async throws -> CodeHostRepositorySnapshot {
        let value = try await storage.fetch(CodeHostRepositorySnapshot.self,
                                            id: CodeHostRepositorySnapshot.storageId(accountId: account.id, repositoryId: hello.id))
        return try XCTUnwrap(value)
    }

    private func comment(_ id: String, pull: Int = 7, minutesAgo: Double) -> CodeComment {
        CodeComment(id: id, pullRequestNumber: pull, author: "ana", body: "Body \(id)", filePath: nil, line: nil,
                    createdAt: now.addingTimeInterval(-minutesAgo * 60), webURL: nil)
    }

    private func event(_ id: String, _ kind: CodeActivityKind = .push, number: Int? = nil, title: String? = nil,
                       minutesAgo: Double) -> CodeActivityEvent {
        CodeActivityEvent(id: id, kind: kind, actor: "ana", ref: "main", title: title, number: number,
                          date: now.addingTimeInterval(-minutesAgo * 60), webURL: nil)
    }

    // MARK: - Storing

    func testAFirstSyncReadsTheLastThreeDaysAndStoresCommentsAndEvents() async throws {
        provider.pullRequests[hello.id] = .success([CodeHostFixtures.pull(7), CodeHostFixtures.pull(8)])
        provider.commentsByRepository[hello.id] = .success([comment("c2", minutesAgo: 5), comment("c1", minutesAgo: 50)])
        provider.eventsByRepository[hello.id] = .success([event("e1", .merge, number: 7, minutesAgo: 20), event("e2", minutesAgo: 10)])

        let change = await makeSUT().run()

        XCTAssertTrue(change.failedAccountIds.isEmpty)
        XCTAssertEqual(provider.commentsSince[hello.id], now.addingTimeInterval(-CodeHostAccountSync.activityWindow))
        XCTAssertEqual(provider.eventsSince[hello.id], now.addingTimeInterval(-CodeHostAccountSync.activityWindow))
        XCTAssertEqual(provider.commentsPullRequests[hello.id], [7, 8], "the fresh open pull requests (Azure DevOps reads their threads)")
        let snapshot = try await stored()
        XCTAssertEqual(snapshot.comments?.map(\.id), ["c2", "c1"])
        XCTAssertEqual(snapshot.events?.map(\.id), ["e2", "e1"], "newest first")
        XCTAssertEqual(snapshot.events?.last?.title, "PR 7", "a missing title filled from the pull requests")
        XCTAssertEqual(snapshot.commentsFetchedAt, now)
        XCTAssertEqual(snapshot.eventsFetchedAt, now)
    }

    func testTheNextSyncReadsSinceThePreviousOneMinusTheOverlapAndMerges() async throws {
        provider.commentsByRepository[hello.id] = .success([comment("c1", minutesAgo: 30)])
        provider.eventsByRepository[hello.id] = .success([event("e1", minutesAgo: 30)])
        _ = await makeSUT().run()
        let firstSync = now
        now = now.addingTimeInterval(2 * 3600)
        var edited = comment("c1", minutesAgo: 150)
        edited.body = "Edited"
        provider.commentsByRepository[hello.id] = .success([comment("c3", minutesAgo: 1), edited])
        provider.eventsByRepository[hello.id] = .success([event("e2", minutesAgo: 1)])

        _ = await makeSUT().run()

        let since = firstSync.addingTimeInterval(-CodeHostAccountSync.activityOverlap)
        XCTAssertEqual(provider.commentsSince[hello.id], since)
        XCTAssertEqual(provider.eventsSince[hello.id], since)
        let snapshot = try await stored()
        XCTAssertEqual(snapshot.comments?.map(\.id), ["c3", "c1"])
        XCTAssertEqual(snapshot.comments?.last?.body, "Edited", "the fresh copy wins")
        XCTAssertEqual(snapshot.events?.map(\.id), ["e2", "e1"], "the stored events stay")
    }

    func testAMergedPullRequestKeepsItsTitleFromThePreviousSync() async throws {
        provider.pullRequests[hello.id] = .success([CodeHostFixtures.pull(7)])
        _ = await makeSUT().run()
        provider.pullRequests[hello.id] = .success([])
        provider.eventsByRepository[hello.id] = .success([event("e1", .merge, number: 7, minutesAgo: 1)])

        _ = await makeSUT().run()

        let snapshot = try await stored()
        XCTAssertEqual(snapshot.events?.first?.title, "PR 7")
        XCTAssertEqual(snapshot.pullRequestTitle(7), "PR 7", "from the merge event once it left the open list")
    }

    func testOnlyTheNewestAreKept() async throws {
        provider.eventsByRepository[hello.id] = .success((0..<70).map { event("e\($0)", minutesAgo: Double($0)) })
        provider.commentsByRepository[hello.id] = .success((0..<70).map { comment("c\($0)", minutesAgo: Double($0)) })

        _ = await makeSUT().run()

        let snapshot = try await stored()
        XCTAssertEqual(snapshot.events?.count, CodeHostAccountSync.activityCap)
        XCTAssertEqual(snapshot.events?.first?.id, "e0")
        XCTAssertEqual(snapshot.events?.last?.id, "e49")
        XCTAssertEqual(snapshot.comments?.count, CodeHostAccountSync.activityCap)
    }

    // MARK: - Failures

    func testAFailingPartKeepsItsPreviousDataAndWhereItReadFrom() async throws {
        provider.commentsByRepository[hello.id] = .success([comment("c1", minutesAgo: 30)])
        provider.eventsByRepository[hello.id] = .success([event("e1", minutesAgo: 30)])
        _ = await makeSUT().run()
        let firstSync = now
        now = now.addingTimeInterval(3600)
        provider.commentsByRepository[hello.id] = .failure(.missingScope)
        provider.eventsByRepository[hello.id] = .success([event("e2", minutesAgo: 1)])

        let change = await makeSUT().run()

        XCTAssertTrue(change.failedAccountIds.isEmpty, "one part failing fails nothing")
        let snapshot = try await stored()
        XCTAssertEqual(snapshot.comments?.map(\.id), ["c1"])
        XCTAssertEqual(snapshot.commentsFetchedAt, firstSync, "read again from the last success next time")
        XCTAssertEqual(snapshot.events?.map(\.id), ["e2", "e1"])
        XCTAssertEqual(snapshot.eventsFetchedAt, now)
    }

    func testAnAccountWideFailureInActivityFailsTheAccountAndKeepsTheStoredData() async throws {
        provider.eventsByRepository[hello.id] = .success([event("e1", minutesAgo: 30)])
        _ = await makeSUT().run()
        provider.eventsByRepository[hello.id] = .failure(.invalidToken)

        let change = await makeSUT().run()

        XCTAssertEqual(change.failedAccountIds, [account.id])
        let snapshot = try await stored()
        XCTAssertEqual(snapshot.events?.map(\.id), ["e1"])
    }

    func testActivitySinceIsTheWindowAtMost() {
        let longAgo = now.addingTimeInterval(-10 * 24 * 3600)
        let recently = now.addingTimeInterval(-3600)

        XCTAssertEqual(CodeHostAccountSync.activitySince(previousFetchedAt: nil, now: now),
                       now.addingTimeInterval(-CodeHostAccountSync.activityWindow))
        XCTAssertEqual(CodeHostAccountSync.activitySince(previousFetchedAt: longAgo, now: now),
                       now.addingTimeInterval(-CodeHostAccountSync.activityWindow))
        XCTAssertEqual(CodeHostAccountSync.activitySince(previousFetchedAt: recently, now: now),
                       recently.addingTimeInterval(-CodeHostAccountSync.activityOverlap))
    }

    // MARK: - Compatibility

    func testASnapshotStoredBeforePhaseThreeStillDecodes() throws {
        let json = #"""
        {"accountId":"code.1",
         "repository":{"host":"github","externalId":"1","fullPath":"octo/hello","name":"hello","visibility":"private"},
         "runs":[],"pullRequests":[],"tags":[],"tagsFirstSeenAt":{},"fetchedAt":800000000}
        """#

        let snapshot = try JSONDecoder().decode(CodeHostRepositorySnapshot.self, from: Data(json.utf8))

        XCTAssertNil(snapshot.comments)
        XCTAssertNil(snapshot.events)
        XCTAssertNil(snapshot.commentsFetchedAt)
        XCTAssertEqual(snapshot.repository.fullPath, "octo/hello")
    }

    func testCommentsAndEventsRoundTrip() throws {
        var snapshot = CodeHostRepositorySnapshot(accountId: "a", repository: hello, runs: [], pullRequests: [], tags: [],
                                                  tagsFirstSeenAt: [:], fetchedAt: now)
        snapshot.comments = [CodeComment(id: "review.1", pullRequestNumber: 3, author: "ana", body: "x", filePath: "a.swift",
                                         line: 2, createdAt: now, webURL: URL(string: "https://example.com/c"))]
        snapshot.events = [CodeActivityEvent(id: "1", kind: .release, actor: nil, ref: "v1", title: "One", number: nil,
                                             date: now, webURL: nil, commitCount: 4)]

        let decoded = try JSONDecoder().decode(CodeHostRepositorySnapshot.self, from: JSONEncoder().encode(snapshot))

        XCTAssertEqual(decoded, snapshot)
    }
}
