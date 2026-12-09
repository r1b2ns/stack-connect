import XCTest
@testable import StackConnect

/// Today's phase 3 cards from the stored code host snapshots (plan `today.md`
/// §5, §9): pull request comments grouped per pull request, pushes folded
/// per author and branch, merges, tags and releases; dedupe across accounts
/// and with the stored tags; "new" after the last opening; and how they
/// read.
@MainActor
final class CodeHostActivityTodayProviderTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private let flagsOn = FeatureFlags.testing([.today: true, .githubAccounts: true, .gitlabAccounts: true])
    private let repository = CodeHostFixtures.repository(.github, path: "octo/hello")

    override func setUp() async throws {
        storage = MockPersistentStorable()
    }

    private func comment(_ id: String, pull: Int, author: String = "ana", minutesAgo: Double, body: String = "Looks good") -> CodeComment {
        CodeComment(id: id, pullRequestNumber: pull, author: author, body: body, filePath: nil, line: nil,
                    createdAt: F.now.addingTimeInterval(-minutesAgo * 60), webURL: nil)
    }

    private func event(_ id: String, _ kind: CodeActivityKind, actor: String? = "ana", ref: String? = "main", title: String? = nil,
                       number: Int? = nil, minutesAgo: Double, commits: Int? = nil) -> CodeActivityEvent {
        CodeActivityEvent(id: id, kind: kind, actor: actor, ref: ref, title: title, number: number,
                          date: F.now.addingTimeInterval(-minutesAgo * 60), webURL: nil, commitCount: commits)
    }

    private func snapshot(accountId: String = "gh", repository: CodeRepository? = nil, pulls: [CodePullRequest] = [],
                          tags: [CodeTag] = [], firstSeen: [String: Date] = [:],
                          comments: [CodeComment]? = nil, events: [CodeActivityEvent]? = nil) -> CodeHostRepositorySnapshot {
        CodeHostRepositorySnapshot(accountId: accountId, repository: repository ?? self.repository, runs: [], pullRequests: pulls,
                                   tags: tags, tagsFirstSeenAt: firstSeen, fetchedAt: F.now.addingTimeInterval(-60),
                                   comments: comments, events: events)
    }

    private func cards(_ snapshots: [CodeHostRepositorySnapshot], accounts: [AccountModel]? = nil) async throws -> [TodayCard] {
        for snapshot in snapshots {
            try await storage.save(snapshot, id: snapshot.storageId)
        }
        let accounts = accounts ?? [F.account("gh", provider: .github)]
        let sut = CodeHostTodayProvider(storage: storage, featureFlags: flagsOn)
        return await sut.cards(context: TodayContext(now: F.now, accounts: Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })))
            .filter { $0.section == .activity }
    }

    private func commentGroups(_ cards: [TodayCard]) -> [TodayPullRequestComments] {
        cards.compactMap { card in
            if case .pullRequestComments(let item) = card.content { return item }
            return nil
        }
    }

    private func activities(_ cards: [TodayCard]) -> [TodayCodeActivity] {
        cards.compactMap { card in
            if case .codeActivity(let item) = card.content { return item }
            return nil
        }
    }

    // MARK: - Comments

    func testCommentsAreGroupedPerPullRequestAndOpenItsCommentsScreen() async throws {
        var pull = CodeHostFixtures.pull(42)
        pull.title = "Bump version"
        let cards = try await cards([snapshot(pulls: [pull], comments: [
            comment("c3", pull: 42, author: "bo", minutesAgo: 5),
            comment("c2", pull: 42, minutesAgo: 30),
            comment("c1", pull: 7, minutesAgo: 60),
            comment("old", pull: 42, minutesAgo: 4 * 24 * 60)
        ])])

        let groups = commentGroups(cards)
        XCTAssertEqual(groups.map(\.target.number), [7, 42])
        let bump = try XCTUnwrap(groups.last)
        XCTAssertEqual(bump.comments.map(\.id), ["c3", "c2"], "newest first; older than the window left out")
        XCTAssertEqual(bump.latest?.author, "bo")
        XCTAssertEqual(bump.target.title, "Bump version")
        let card = try XCTUnwrap(cards.first { $0.id.contains(".42.") })
        XCTAssertEqual(card.id, "today.comments.gh.\(repository.id).42.c3", "the newest comment names the card")
        XCTAssertEqual(card.date, F.now.addingTimeInterval(-5 * 60))
        XCTAssertEqual(card.priority, CodeHostTodayProvider.Priority.comments)
        XCTAssertEqual(card.content.analyticsKind, "pull_request_comments")
        XCTAssertEqual(card.destination, .pullRequestComments(bump.target))
        XCTAssertNil(groups.first?.target.title, "an unknown pull request has no title")
    }

    func testANewCommentMakesTheCardNewAgain() async throws {
        let seen = try await cards([snapshot(comments: [comment("c1", pull: 42, minutesAgo: 30)])])
        let seenId = try XCTUnwrap(seen.first?.id)
        var readState = TodayReadState(lastOpenedAt: F.now.addingTimeInterval(-60 * 60))
        readState.markSeen(seenId)

        let later = try await cards([snapshot(comments: [comment("c2", pull: 42, minutesAgo: 2), comment("c1", pull: 42, minutesAgo: 30)])])

        let card = try XCTUnwrap(later.first)
        XCTAssertNotEqual(card.id, seenId)
        XCTAssertTrue(TodayFeedBuilder.isNew(card, readState: readState))
        XCTAssertFalse(TodayFeedBuilder.isNew(seen[0], readState: readState), "the seen one is not")
    }

    func testTheSameRepositoryThroughTwoAccountsShowsItsCommentsOnce() async throws {
        let comments = [comment("c1", pull: 42, minutesAgo: 5)]
        let events = [event("e1", .merge, number: 41, minutesAgo: 10)]
        let all = try await cards([snapshot(accountId: "gh", comments: comments, events: events),
                                   snapshot(accountId: "gh2", comments: comments, events: events)],
                                  accounts: [F.account("gh", provider: .github), F.account("gh2", provider: .github, daysAgo: 5)])

        XCTAssertEqual(all.count, 4, "each account brings its cards")
        let feed = TodayFeedBuilder.build(F.input(all, expanded: [.activity]))
        XCTAssertEqual(feed.section(.activity)?.cards.count, 2, "deduped by host and repository, not by account")
    }

    // MARK: - Events

    func testPushesOfOneAuthorToOneBranchFoldIntoOneCard() async throws {
        let cards = try await cards([snapshot(events: [
            event("p3", .push, minutesAgo: 5),
            event("p2", .push, minutesAgo: 20),
            event("p1", .push, ref: "develop", minutesAgo: 30, commits: 3),
            event("p0", .push, actor: "bo", minutesAgo: 40),
            event("old", .push, minutesAgo: 5 * 24 * 60)
        ])])

        let pushes = activities(cards).sorted { $0.event.id > $1.event.id }
        XCTAssertEqual(pushes.map(\.event.id), ["p3", "p1", "p0"])
        XCTAssertEqual(pushes.map(\.count), [2, 1, 1])
        let card = try XCTUnwrap(cards.first { $0.id.hasSuffix(".p3") })
        XCTAssertEqual(card.content.analyticsKind, "code_push")
        XCTAssertEqual(card.destination, .codeRepository(repository, accountId: "gh"))
        XCTAssertEqual(card.priority, CodeHostTodayProvider.Priority.push)
    }

    func testMergesAndOpenedPullRequestsOpenTheirCommentsScreenAndCommentEventsAreLeftOut() async throws {
        let cards = try await cards([snapshot(events: [
            event("m", .merge, title: "Add widget", number: 42, minutesAgo: 5),
            event("o", .pullRequestOpened, title: "New screen", number: 43, minutesAgo: 10),
            event("c", .comment, number: 43, minutesAgo: 12)
        ])])

        XCTAssertEqual(cards.map(\.content.analyticsKind).sorted(), ["code_merge", "pull_request_opened"])
        let merge = try XCTUnwrap(cards.first { $0.content.analyticsKind == "code_merge" })
        XCTAssertEqual(merge.destination, .pullRequestComments(TodayPullRequestTarget(repository: repository, accountId: "gh",
                                                                                     number: 42, title: "Add widget")))
        XCTAssertEqual(merge.priority, CodeHostTodayProvider.Priority.merge)
    }

    func testATagEventAndItsReleaseShowOnceOverTheStoredTag() async throws {
        let cards = try await cards([snapshot(tags: [CodeTag(name: "v2.0.0")], firstSeen: ["v2.0.0": F.now.addingTimeInterval(-600)],
                                              events: [event("t", .tag, ref: "v2.0.0", minutesAgo: 12),
                                                       event("r", .release, ref: "v2.0.0", title: "Two", minutesAgo: 11)])])

        let feed = TodayFeedBuilder.build(F.input(cards, expanded: [.activity]))
        let shown = try XCTUnwrap(feed.section(.activity)?.cards)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown.first?.card.content.analyticsKind, "code_release")
    }

    func testSnapshotsWithoutActivityBringNoActivityCards() async throws {
        let cards = try await cards([snapshot()])

        XCTAssertTrue(commentGroups(cards).isEmpty)
        XCTAssertTrue(activities(cards).isEmpty)
    }

    // MARK: - Presentation

    func testHowTheCardsRead() {
        let target = TodayPullRequestTarget(repository: repository, accountId: "gh", number: 42, title: "Bump version")
        let comments = TodayPullRequestComments(target: target, comments: [
            comment("c2", pull: 42, author: "bo", minutesAgo: 1, body: "Can we\nship it?"), comment("c1", pull: 42, minutesAgo: 2)
        ])
        let commentCard = TodayCard(id: "c", section: .activity, priority: 0, date: F.now, source: TodaySource(provider: .github, accountId: "gh"),
                                    dedupeKey: nil, content: .pullRequestComments(comments), destination: .none)

        let presentation = TodayCardPresentation(card: commentCard)

        XCTAssertEqual(presentation.title, "bo commented on #42")
        XCTAssertEqual(presentation.subtitle, "Bump version")
        XCTAssertEqual(presentation.detail, "Can we ship it?")
        XCTAssertEqual(presentation.footerLabel, "hello")
        XCTAssertEqual(presentation.footerNote, "2 new comments")

        let gitlab = CodeHostFixtures.repository(.gitlab, path: "group/app", id: "9")
        func line(_ event: CodeActivityEvent, repository: CodeRepository? = nil, count: Int = 1) -> String {
            TodayCardPresentation.activityLine(TodayCodeActivity(event: event, repository: repository ?? self.repository, count: count))
        }
        XCTAssertEqual(line(event("1", .push, minutesAgo: 1)), "ana pushed to main")
        XCTAssertEqual(line(event("1", .push, minutesAgo: 1, commits: 3)), "ana pushed 3 commits to main")
        XCTAssertEqual(line(event("1", .merge, actor: nil, number: 7, minutesAgo: 1), repository: gitlab), "Someone merged !7")
        XCTAssertEqual(line(event("1", .pullRequestOpened, number: 8, minutesAgo: 1)), "ana opened #8")
        XCTAssertEqual(line(event("1", .tag, ref: "v1.0", minutesAgo: 1)), "ana pushed tag v1.0")
        XCTAssertEqual(line(event("1", .release, ref: "v1.0", minutesAgo: 1)), "ana published v1.0")
        let folded = TodayCard(id: "p", section: .activity, priority: 0, date: F.now, source: TodaySource(provider: .github, accountId: "gh"),
                               dedupeKey: nil, content: .codeActivity(TodayCodeActivity(event: event("1", .push, minutesAgo: 1),
                                                                                         repository: repository, count: 4)),
                               destination: .none)
        XCTAssertEqual(TodayCardPresentation(card: folded).footerNote, "4 pushes")
        XCTAssertEqual(TodayCardPresentation(card: folded).footerLabel, "GitHub")
    }
}
