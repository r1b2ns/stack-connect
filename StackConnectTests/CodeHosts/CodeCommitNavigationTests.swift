import XCTest
@testable import StackConnect

/// Code navigation's commit detail and diff wiring (phase 3): what a commit
/// tap does per the `codeBrowsing` flag, the routes, the loaded commit the
/// diff route carries, the checks summary and the analytics names.
@MainActor
final class CodeCommitNavigationTests: XCTestCase {

    // MARK: - Commit tap

    func testFlagOnOpensTheCommitDetail() {
        let commit = CodeBrowsingFixtures.commit(1)
        XCTAssertEqual(CodeCommitTapAction(commit: commit, featureFlags: .testing([.codeBrowsing: true])), .detail)
    }

    func testFlagOffOpensTheCommitOnItsHostAsBefore() {
        let commit = CodeBrowsingFixtures.commit(1)
        XCTAssertEqual(CodeCommitTapAction(commit: commit, featureFlags: .testing([:])), .web(URL(string: "https://example.com/commit/1")!))

        var unsafe = commit
        unsafe.webURL = URL(string: "javascript:alert(1)")
        XCTAssertEqual(CodeCommitTapAction(commit: unsafe, featureFlags: .testing([.codeBrowsing: false])), CodeCommitTapAction.none)
    }

    // MARK: - Routes

    func testNavigationPushesTheCommitAndDiffRoutes() {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })
        let repository = CodeHostFixtures.repository()
        let account = CodeHostFixtures.account()
        let detail = CodeBrowsingFixtures.detail()

        coordinator.navigateToCodeCommitDetail(commit: detail.commit, repository: repository, account: account, branch: "main")
        coordinator.navigateToCodeFileDiff(commit: detail, file: detail.files[1], repository: repository, account: account)

        XCTAssertEqual(routes, [
            .codeCommitDetail(commit: detail.commit, repository: repository, account: account, branch: "main"),
            .codeFileDiff(commit: CodeLoadedCommit(detail), path: detail.files[1].path, repository: repository, account: account)
        ])
    }

    func testLoadedCommitIsComparedBySHAOnly() {
        let detail = CodeBrowsingFixtures.detail()
        var changed = detail
        changed.files = []
        let other = CodeBrowsingFixtures.detail(sha: String(format: "%040d", 8))

        XCTAssertEqual(CodeLoadedCommit(detail), CodeLoadedCommit(changed))
        XCTAssertEqual(CodeLoadedCommit(detail).hashValue, CodeLoadedCommit(changed).hashValue)
        XCTAssertNotEqual(CodeLoadedCommit(detail), CodeLoadedCommit(other))
    }

    // MARK: - Checks

    func testChecksSummaryNamesEachRun() {
        let runs = [
            CodeBrowsingFixtures.run("1", name: "Build", workflow: "b", sha: "x", status: .succeeded),
            CodeBrowsingFixtures.run("2", name: "UI Tests", workflow: "u", sha: "x", status: nil, state: .running)
        ]
        let summary = CodeCommitDetailView<CodeCommitDetailViewModel>.summary(of: CodeCommitChecks(runs: runs, status: .running))
        XCTAssertEqual(summary, "Build: \(CodePipelineStatus.succeeded.title) · UI Tests: \(CodePipelineStatus.running.title)")

        let statusOnly = CodeCommitDetailView<CodeCommitDetailViewModel>.summary(of: CodeCommitChecks(runs: [], status: .failed))
        XCTAssertEqual(statusOnly, CodePipelineStatus.failed.title)
    }

    func testLatestRunsMatchTheSHACaseInsensitively() {
        let runs = [
            CodeBrowsingFixtures.run("1", name: "B", workflow: "b", sha: "ABC", status: .succeeded),
            CodeBrowsingFixtures.run("2", name: "A", workflow: "a", sha: "abc", status: .failed),
            CodeBrowsingFixtures.run("3", name: "C", workflow: "c", sha: nil, status: .failed)
        ]
        XCTAssertEqual(CodeCommitDetailViewModel.latestRuns(of: "abc", in: runs).map(\.id), ["2", "1"])
    }

    // MARK: - Analytics

    func testScreensAndButtonsAreTrackable() {
        let screens: [AnalyticsScreen] = [.codeCommitDetail, .codeFileDiff]
        let buttons: [AnalyticsButton] = [.copySha, .commitChecks, .openCommit, .openFile, .nextFile, .previousFile,
                                          .wrapLines, .onlyChanges]
        XCTAssertEqual(screens.map(\.rawValue), ["code_commit_detail", "code_file_diff"])
        XCTAssertEqual(buttons.map(\.rawValue), ["copy_sha", "commit_checks", "open_commit", "open_file", "next_file",
                                                 "previous_file", "wrap_lines", "only_changes"])
        for raw in screens.map(\.rawValue) + buttons.map(\.rawValue) {
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
        XCTAssertEqual(Set(AnalyticsButton.allCases.map(\.rawValue)).count, AnalyticsButton.allCases.count)
        XCTAssertEqual(Set(AnalyticsScreen.allCases.map(\.rawValue)).count, AnalyticsScreen.allCases.count)
    }

    // MARK: - Fake data

    func testFakeRichCommitHasFourFilesWithRealDiffsOnEveryHost() async throws {
        let clock = FakeClock(now: Date(timeIntervalSince1970: 1_796_000_000))
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: host, clock: clock).first?.repository)
            let provider = FakeCodeHostProvider(host: host, clock: clock)
            let commits = try await provider.commits(in: repository, branch: FakeCodeBrowsingCatalog.featureBranch, cursor: nil)
            let tip = try XCTUnwrap(commits.items.first)
            XCTAssertEqual(tip.title, FakeCodeBrowsingCatalog.richCommitTitle)

            let detail = try await provider.commitDetail(sha: tip.sha, in: repository)
            XCTAssertEqual(detail.files.count, 4, "\(host)")
            XCTAssertEqual(detail.hasLineCounts, host != .azureDevOps)
            for file in detail.files {
                let diff = try await provider.fileDiff(of: file, in: detail, repository: repository)
                guard case .lines(let rows) = CodeFileDiffContent(diff) else { return XCTFail("\(host) \(file.path) has no lines") }
                XCTAssertFalse(rows.changes.isEmpty, "\(host) \(file.path)")
            }
            let checks = await CodeCommitDetailViewModel.checks(of: tip.sha, branch: FakeCodeBrowsingCatalog.featureBranch,
                                                                 repository: repository, browser: provider)
            XCTAssertEqual(checks?.runs.map(\.name), ["Build & Test"], "\(host)")
            XCTAssertEqual(checks?.status, .running)
        }
    }
}
