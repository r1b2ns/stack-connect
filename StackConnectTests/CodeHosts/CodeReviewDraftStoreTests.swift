import XCTest
@testable import StackConnect

/// The pending review store (plan `pull-request-reviews.md`): pending line
/// comments and the summary per account / repository / pull request, cleared
/// after a submit, capped; the viewed files per head; removal of an account.
final class CodeReviewDraftStoreTests: XCTestCase {

    private let repository = CodeHostFixtures.repository(path: "o/r")
    private let position = CodeReviewLinePosition(path: "a.swift", oldLine: nil, newLine: 42, side: .new)

    private func key(_ number: Int = 128, account: String = "acc") -> CodePullRequestKey {
        CodePullRequestKey(accountId: account, repository: repository, number: number)
    }

    private func comment(_ id: String, _ body: String = "Page it") -> CodeReviewDraftComment {
        CodeReviewDraftComment(id: id, position: position, body: body, createdAt: Date(timeIntervalSince1970: 1))
    }

    func testCommentsAndSummaryArePendingPerPullRequestUntilCleared() async {
        let storage = MockPersistentStorable()
        let sut = CodeReviewDraftStore(storage: storage, now: { Date(timeIntervalSince1970: 100) })

        await sut.addComment(comment("1"), to: key())
        await sut.addComment(comment("2", "Why?"), to: key())
        await sut.updateComment(id: "2", body: "Why not?", in: key())
        let afterSummary = await sut.setSummary("Please page.", for: key())
        await sut.addComment(comment("3"), to: key(7))

        XCTAssertEqual(afterSummary.comments.map(\.body), ["Page it", "Why not?"])
        XCTAssertEqual(afterSummary.summary, "Please page.")
        XCTAssertEqual(afterSummary.updatedAt, Date(timeIntervalSince1970: 100))
        let reloaded = await CodeReviewDraftStore(storage: storage).draft(for: key())
        XCTAssertEqual(reloaded.comments.map(\.id), ["1", "2"], "kept on the device")
        let removed = await sut.removeComment(id: "1", from: key())
        XCTAssertEqual(removed.comments.map(\.id), ["2"])

        await sut.clear(key())

        let cleared = await sut.draft(for: key())
        let other = await sut.draft(for: key(7))
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertEqual(other.comments.map(\.id), ["3"], "another pull request keeps its own")
    }

    func testAnEmptyDraftIsNotStored() async {
        let sut = CodeReviewDraftStore(storage: MockPersistentStorable())
        await sut.addComment(comment("1"), to: key())
        let empty = await sut.removeComment(id: "1", from: key())
        XCTAssertEqual(empty, .empty)
        var state = CodeReviewDraftState()
        state.set(CodeReviewDraft(summary: "x"), for: "k")
        state.set(.empty, for: "k")
        XCTAssertTrue(state.drafts.isEmpty)
    }

    func testTheOldestDraftsAreDroppedPastTheCap() {
        var state = CodeReviewDraftState()
        for index in 0...CodeReviewDraftState.cap {
            state.set(CodeReviewDraft(summary: "s\(index)", updatedAt: Date(timeIntervalSince1970: Double(index))), for: "k\(index)")
        }
        XCTAssertEqual(state.drafts.count, CodeReviewDraftState.cap)
        XCTAssertNil(state.drafts["k0"])
        XCTAssertNotNil(state.drafts["k\(CodeReviewDraftState.cap)"])
    }

    func testViewedFilesStartOverWhenTheHeadMoves() async {
        let sut = CodeReviewDraftStore(storage: MockPersistentStorable())

        await sut.setViewed("a.swift", viewed: true, for: key(), headSHA: "h1")
        await sut.setViewed("b.swift", viewed: true, for: key(), headSHA: "h1")
        await sut.setViewed("b.swift", viewed: false, for: key(), headSHA: "h1")
        let viewed = await sut.viewedFiles(for: key(), headSHA: "h1")
        let afterPush = await sut.viewedFiles(for: key(), headSHA: "h2")
        await sut.setViewed("c.swift", viewed: true, for: key(), headSHA: "h2")
        let fresh = await sut.viewedFiles(for: key(), headSHA: "h2")

        XCTAssertEqual(viewed, ["a.swift"])
        XCTAssertTrue(afterPush.isEmpty)
        XCTAssertEqual(fresh, ["c.swift"], "a new head starts over")
    }

    func testRemovingAnAccountForgetsItsDraftsAndViewedFiles() async {
        let sut = CodeReviewDraftStore(storage: MockPersistentStorable())
        await sut.addComment(comment("1"), to: key(account: "gone"))
        await sut.setViewed("a.swift", viewed: true, for: key(account: "gone"), headSHA: nil)
        await sut.addComment(comment("2"), to: key(account: "kept"))

        await sut.removeAll(accountId: "gone")

        let gone = await sut.draft(for: key(account: "gone"))
        let goneViewed = await sut.viewedFiles(for: key(account: "gone"), headSHA: nil)
        let kept = await sut.draft(for: key(account: "kept"))
        XCTAssertTrue(gone.isEmpty)
        XCTAssertTrue(goneViewed.isEmpty)
        XCTAssertEqual(kept.comments.count, 1)
    }

    func testAFailedSaveKeepsWorkingInMemoryForTheCall() async {
        let storage = MockPersistentStorable()
        await storage.failSave(CodeReviewDraftState.self)
        let sut = CodeReviewDraftStore(storage: storage)

        let draft = await sut.addComment(comment("1"), to: key())

        XCTAssertEqual(draft.comments.count, 1, "the caller sees the edit")
        let stored = await sut.draft(for: key())
        XCTAssertTrue(stored.isEmpty, "nothing stored when the save failed")
    }
}
