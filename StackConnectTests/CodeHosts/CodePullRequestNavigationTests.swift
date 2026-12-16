import XCTest
import StackProtocols
@testable import StackConnect

/// Pull request reviews' wiring (plan `pull-request-reviews.md`, phase 2):
/// what a pull request row does per `codeBrowsing`, the detail route, where
/// Today's pull request cards go with the flag ON and OFF, the analytics
/// names and the Markdown reader of descriptions.
@MainActor
final class CodePullRequestNavigationTests: XCTestCase {

    private let repository = CodeHostFixtures.repository()
    private let account = CodeHostFixtures.account(.github, id: "code.1")

    // MARK: - Row tap

    func testFlagOnOpensThePullRequestDetail() {
        let pull = CodeHostFixtures.pull(7)
        XCTAssertEqual(CodePullRequestTapAction(pull: pull, featureFlags: .testing([.codeBrowsing: true])), .detail)

        var noPage = pull
        noPage.webURL = nil
        XCTAssertEqual(CodePullRequestTapAction(pull: noPage, featureFlags: .testing([.codeBrowsing: true])), .detail,
                       "the detail doesn't need a web page")
    }

    func testFlagOffOpensThePullRequestOnItsHostAsBefore() {
        let pull = CodeHostFixtures.pull(7)
        XCTAssertEqual(CodePullRequestTapAction(pull: pull, featureFlags: .testing([:])), .web(URL(string: "https://example.com/pull/7")!))

        var unsafe = pull
        unsafe.webURL = URL(string: "javascript:alert(1)")
        XCTAssertEqual(CodePullRequestTapAction(pull: unsafe, featureFlags: .testing([.codeBrowsing: false])), CodePullRequestTapAction.none)
    }

    // MARK: - Routes

    func testNavigationPushesTheDetailRoute() {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })
        let pull = CodeHostFixtures.pull(7)

        coordinator.navigateToCodePullRequestDetail(pull: pull, repository: repository, account: account)

        XCTAssertEqual(routes, [.codePullRequestDetail(pull: pull, repository: repository, account: account)])
    }

    // MARK: - Today

    private func target(title: String? = "Bump version") -> TodayPullRequestTarget {
        TodayPullRequestTarget(repository: repository, accountId: account.id, number: 42, title: title)
    }

    func testTodayOpensThePullRequestDetailWithCodeNavigation() {
        let route = HomeRoute.pullRequest(target: target(), account: account, featureFlags: .testing([.codeBrowsing: true]))

        guard case .codePullRequestDetail(let pull, let routeRepository, let routeAccount, _) = route else {
            return XCTFail("expected the pull request detail, got \(route)")
        }
        XCTAssertEqual(pull.number, 42)
        XCTAssertEqual(pull.title, "Bump version")
        XCTAssertEqual(routeRepository, repository)
        XCTAssertEqual(routeAccount, account)
        XCTAssertEqual(target(title: nil).pullRequestSeed.title, "#42", "the reference until the detail arrives")
    }

    func testTodayKeepsTheCommentsScreenWithoutCodeNavigation() {
        let route = HomeRoute.pullRequest(target: target(), account: account, featureFlags: .testing([:]))
        XCTAssertEqual(route, .pullRequestComments(target: target(), account: account))
    }

    func testTodaysCardsRouteThroughTheFlag() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account, id: account.id)
        for (flag, expectsDetail) in [(true, true), (false, false)] {
            let opened = expectation(description: "route \(flag)")
            var routes: [HomeRoute] = []
            let coordinator = HomeCoordinator(routeHandler: { routes.append($0); opened.fulfill() })

            coordinator.open(.pullRequestComments(target()), storage: storage, featureFlags: .testing([.codeBrowsing: flag]))
            await fulfillment(of: [opened], timeout: 2)

            if case .codePullRequestDetail = routes.first {
                XCTAssertTrue(expectsDetail, "flag \(flag)")
            } else if case .pullRequestComments = routes.first {
                XCTAssertFalse(expectsDetail, "flag \(flag)")
            } else {
                XCTFail("unexpected \(routes)")
            }
        }
    }

    // MARK: - Analytics

    func testScreensAndButtonsAreTrackable() {
        let screens: [AnalyticsScreen] = [.codePullRequestDetail, .codePullRequests]
        let buttons: [AnalyticsButton] = [.pullRequest, .pullRequestFilter, .pullRequestTab, .pullRequestChecks, .openPullRequest]
        XCTAssertEqual(screens.map(\.rawValue), ["code_pull_request_detail", "code_pull_requests"])
        XCTAssertEqual(buttons.map(\.rawValue), ["pull_request", "pull_request_filter", "pull_request_tab", "pull_request_checks",
                                                 "open_pull_request"])
        XCTAssertEqual(CodePullRequestFilter.allCases.map(\.rawValue), ["all", "to_review", "mine", "closed"])
        XCTAssertEqual(CodePullRequestDetailTab.allCases.map(\.rawValue), ["overview", "conversation"])
        XCTAssertEqual(AnalyticsParameterKey.tab, "tab")
        for raw in screens.map(\.rawValue) + buttons.map(\.rawValue) {
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
        XCTAssertEqual(Set(AnalyticsButton.allCases.map(\.rawValue)).count, AnalyticsButton.allCases.count)
        XCTAssertEqual(Set(AnalyticsScreen.allCases.map(\.rawValue)).count, AnalyticsScreen.allCases.count)
    }

    // MARK: - Markdown

    func testMarkdownBlocks() {
        let blocks = StackMarkdownDocument(markdown: """
        <!-- template hint -->
        ## Summary
        Lets you pick a **tag**,
        like a branch.

        - Commits follow it
          - nested
        - [x] Tests

        > Quoted
        > twice

        ```swift
        let tag = "v2.6.0"

        print(tag)
        ```

        | a | b |
        |---|---|
        """).blocks

        XCTAssertEqual(blocks.count, 6, "\(blocks)")
        guard case .heading(2, _) = blocks[0] else { return XCTFail("\(blocks[0])") }
        guard case .paragraph = blocks[1] else { return XCTFail("\(blocks[1])") }
        guard case .list(let list) = blocks[2] else { return XCTFail("\(blocks[2])") }
        XCTAssertEqual(list.items.map(\.checkbox), [nil, true])
        guard case .quote = blocks[3] else { return XCTFail("\(blocks[3])") }
        XCTAssertEqual(blocks[4], .code(language: "swift", text: "let tag = \"v2.6.0\"\n\nprint(tag)"))
        guard case .table = blocks[5] else { return XCTFail("\(blocks[5])") }
    }

    func testAnUnclosedCodeBlockStillShows() {
        XCTAssertEqual(StackMarkdownDocument(markdown: "```\nlet a = 1").blocks, [.code(language: nil, text: "let a = 1")])
    }

    func testMarkdownKeepsOnlyWebLinksAndTurnsImagesIntoLinks() {
        let text = StackMarkdown.inline("[site](https://example.com) [bad](javascript:alert(1)) ![](https://example.com/a.png) ![Shot](https://example.com/b.png)")
        let links = text.runs.compactMap(\.link)

        XCTAssertEqual(links, [URL(string: "https://example.com")!, URL(string: "https://example.com/a.png")!,
                               URL(string: "https://example.com/b.png")!])
        XCTAssertTrue(String(text.characters).contains(StackMarkdown.imageLinkTitle))
        XCTAssertTrue(String(text.characters).contains("Shot"))
        XCTAssertTrue(String(text.characters).contains("bad"), "an unsafe link keeps its text")
    }

    func testMarkdownThatDoesntParseIsPlainText() {
        XCTAssertEqual(String(StackMarkdown.inline("plain *text").characters).isEmpty, false)
    }
}
