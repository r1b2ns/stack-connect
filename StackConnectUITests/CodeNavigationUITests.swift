import XCTest

/// Code navigation (flag `codeBrowsing`, plan `code-navigation.md`) on the
/// fake GitHub repository `northwind-labs/trailhead-ios`: OFF, a repository
/// opens the old detail; ON, the repository home leads to Branches, Commits,
/// a commit's detail and its diffs, and Runs with the full run detail
/// (stages, jobs that didn't run, jobs still waiting).
final class CodeNavigationUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Flag OFF

    func testWithTheFlagOffARepositoryOpensTheOldDetail() {
        app = CodeNavigationUITest.launch(codeBrowsing: false)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        XCTAssertTrue(app.element("codeRepositoryDetail.latestRun").waitForExistence(timeout: 15), "The old detail's latest run")
        XCTAssertFalse(app.element("codeRepositoryHome.branch").exists, "No branch picker")
        XCTAssertFalse(app.element("codeRepositoryHome.branches").exists, "No Branches")
        XCTAssertFalse(app.element("codeRepositoryHome.commits").exists, "No Commits")
        XCTAssertFalse(app.element("codeRepositoryHome.runs").exists, "No Runs")
    }

    // MARK: - Tags

    /// Tags in the app (2026-12-09): picking v2.6.0 makes the home show the
    /// tag (tag icon, "Switch Branch" still opens Branches) and its latest
    /// run, Build & Test #808; Tags then checks it, and Branches checks none.
    func testPickingATagShowsItAndItsRunOnTheHome() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        let refRow = app.buttons["codeRepositoryHome.branch"].firstMatch
        XCTAssertTrue(refRow.waitForExistence(timeout: 15), "The repository home")
        let card = app.element("codeRepositoryHome.latestRun")
        XCTAssertTrue(waitForLabel(of: card, containing: "UI Tests", timeout: 15), "The default branch's run first: \(card.label)")

        app.openTags()
        let tag = app.tagRow(CodeNavigationUITest.releaseTag)
        XCTAssertTrue(tag.waitForExistence(timeout: 15), "v2.6.0 in Tags")
        XCTAssertTrue(tag.label.contains("Release"), "The Release badge: \(tag.label)")
        XCTAssertTrue(app.tagRow("build-1234").exists, "The lightweight tag")
        tag.tap()

        XCTAssertTrue(app.scrollBackTo(refRow), "Back on the home")
        XCTAssertTrue(waitForLabel(of: refRow, containing: CodeNavigationUITest.releaseTag, timeout: 10),
                      "The home shows the tag: \(refRow.label)")
        XCTAssertTrue(refRow.label.contains("Tag"), "Read as a tag: \(refRow.label)")
        XCTAssertTrue(waitForLabel(of: card, containing: "Build & Test", timeout: 15), "The tag's latest run: \(card.label)")
        XCTAssertTrue(card.label.contains("Latest run on \(CodeNavigationUITest.releaseTag)"), card.label)
        XCTAssertTrue(card.label.contains("Passed"), card.label)

        // Tags checks the tag; Branches checks no branch.
        app.openTags()
        let selected = app.tagRow(CodeNavigationUITest.releaseTag)
        XCTAssertTrue(selected.waitForExistence(timeout: 15))
        XCTAssertTrue(selected.isSelected, "The home's tag is checked")
        app.goBack()
        XCTAssertTrue(app.scrollBackTo(refRow))
        refRow.tap()
        let main = app.buttons["codeBranches.branch.main"].firstMatch
        XCTAssertTrue(main.waitForExistence(timeout: 15), "main in Branches")
        XCTAssertFalse(main.isSelected, "No branch is checked while a tag is shown")
        main.tap()
        XCTAssertTrue(waitForLabel(of: refRow, containing: "main", timeout: 10), "Back on main: \(refRow.label)")
        XCTAssertTrue(waitForLabel(of: card, containing: "UI Tests", timeout: 15), "main's run again: \(card.label)")
    }

    // MARK: - Branches, commits, commit detail, diff

    func testBranchesCommitsCommitDetailAndDiff() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)

        // The home: the default branch and its latest run, UI Tests #811
        // (the one set of fake runs: not Today's "CI" run).
        let branchRow = app.buttons["codeRepositoryHome.branch"].firstMatch
        XCTAssertTrue(branchRow.waitForExistence(timeout: 15), "The repository home")
        XCTAssertTrue(branchRow.label.contains("main"), branchRow.label)
        let card = app.element("codeRepositoryHome.latestRun")
        XCTAssertTrue(waitForLabel(of: card, containing: "UI Tests", timeout: 15), "The latest run on main: \(card.label)")
        XCTAssertTrue(card.label.contains("Failed"), card.label)

        // Branches › feature/projects: back on the home, on that branch.
        // The menu follows the board now (Branches below Releases, Commits).
        let branches = app.buttons["codeRepositoryHome.branches"].firstMatch
        XCTAssertTrue(app.scrollTo(branches), "The Branches row")
        branches.tap()
        let feature = app.buttons["codeBranches.branch.\(CodeNavigationUITest.featureBranch)"].firstMatch
        XCTAssertTrue(feature.waitForExistence(timeout: 15), "feature/projects in Branches")
        feature.tap()
        // Back on the home where Branches was (lower in the menu now): up to the branch row.
        XCTAssertTrue(app.scrollBackTo(branchRow), "The branch row")
        XCTAssertTrue(waitForLabel(of: branchRow, containing: CodeNavigationUITest.featureBranch, timeout: 10),
                      "The home shows the picked branch: \(branchRow.label)")
        XCTAssertTrue(waitForLabel(of: card, containing: "Build & Test", timeout: 15), "That branch's latest run: \(card.label)")

        // Commits › the rich commit.
        let commits = app.buttons["codeRepositoryHome.commits"].firstMatch
        XCTAssertTrue(app.scrollTo(commits), "The Commits row")
        commits.tap()
        let commit = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                      "codeCommit.row", CodeNavigationUITest.richCommitTitle)).firstMatch
        XCTAssertTrue(commit.waitForExistence(timeout: 15), "The commit in Commits")
        commit.tap()

        // Commit detail: 4 changed files.
        let files = app.buttons.matching(identifier: "codeCommitDetail.file")
        XCTAssertTrue(files.firstMatch.waitForExistence(timeout: 15), "The changed files")
        XCTAssertTrue(app.scrollTo(files.firstMatch))
        XCTAssertEqual(files.count, 4, "4 files changed")
        XCTAssertTrue(app.staticTexts["4 files changed"].firstMatch.exists, "The files header")
        files.firstMatch.tap()

        // Diff: next file is "2 of 4", Only Changes toggles.
        let position = app.element("codeFileDiff.position")
        XCTAssertTrue(waitForLabel(of: position, containing: "1 of 4", timeout: 15), "The first file: \(position.label)")
        XCTAssertTrue(app.element("codeFileDiff.lines").waitForExistence(timeout: 15), "The diff lines")
        app.buttons["codeFileDiff.next"].firstMatch.tap()
        XCTAssertTrue(waitForLabel(of: position, containing: "2 of 4", timeout: 10), "The next file: \(position.label)")

        let onlyChanges = app.element("codeFileDiff.onlyChanges")
        XCTAssertTrue(onlyChanges.waitForExistence(timeout: 5), "Only Changes")
        let before = onlyChanges.value as? String
        XCTAssertFalse(onlyChanges.isSelected, "Every line at first")
        onlyChanges.tap()
        let toggled = NSPredicate { _, _ in onlyChanges.isSelected || (onlyChanges.value as? String) != before }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: toggled, object: nil)], timeout: 5), .completed,
                       "Only Changes is on")
        XCTAssertTrue(app.element("codeFileDiff.lines").exists, "The diff stays")
    }

    // MARK: - Runs

    func testRunsFilterAndTheFullRunDetail() {
        app = CodeNavigationUITest.launch(codeBrowsing: true)
        app.openCodeRepository(CodeNavigationUITest.githubRepository)
        app.openRuns()

        // Failed › UI Tests #811: stages Build / Test / Deploy, Deploy not run.
        app.runsFilter("Failed").tap()
        let failed = app.runRow(CodeNavigationUITest.githubFailedRun)
        XCTAssertTrue(failed.waitForExistence(timeout: 15), "UI Tests #811 among the failed runs")
        XCTAssertFalse(app.runRow(CodeNavigationUITest.githubLiveRun).exists, "No running run under Failed")
        failed.tap()

        XCTAssertTrue(waitForLabel(of: app.element("pipelineRunDetail.status"), containing: "Failed", timeout: 15), "The run detail")
        for stage in ["Build", "Test", "Deploy"] {
            XCTAssertTrue(app.scrollTo(app.element("pipelineRunDetail.stage.\(stage)")), "Stage \(stage)")
        }
        for job in ["archive", "notify"] {
            let row = app.buttons["pipelineRunDetail.job.\(CodeNavigationUITest.githubFailedRun)-\(job)"].firstMatch
            XCTAssertTrue(app.scrollTo(row), "Deploy job \(job)")
            XCTAssertTrue(row.label.contains("Not run"), row.label)
        }

        // Back › Running › Build & Test #812: a job waiting for the previous
        // stage and one waiting for an approval.
        app.goBack()
        XCTAssertTrue(app.scrollBackTo(app.runsFilter("Running")))
        app.runsFilter("Running").tap()
        let live = app.runRow(CodeNavigationUITest.githubLiveRun)
        XCTAssertTrue(live.waitForExistence(timeout: 15), "Build & Test #812 among the running runs")
        XCTAssertFalse(app.runRow(CodeNavigationUITest.githubFailedRun).exists, "No failed run under Running")
        live.tap()

        XCTAssertTrue(waitForLabel(of: app.element("pipelineRunDetail.status"), containing: "Running", timeout: 15), "The live run")
        let waiting = app.buttons["pipelineRunDetail.job.\(CodeNavigationUITest.githubLiveRun)-firebase"].firstMatch
        XCTAssertTrue(app.scrollTo(waiting), "The job waiting for the Test stage")
        XCTAssertTrue(waiting.label.contains("Waiting for previous stage"), waiting.label)
        let manual = app.buttons["pipelineRunDetail.job.\(CodeNavigationUITest.githubLiveRun)-promote"].firstMatch
        XCTAssertTrue(app.scrollTo(manual), "The job waiting for an approval")
        XCTAssertTrue(manual.label.contains("Waiting for manual approval"), manual.label)
    }

    /// Regression: the Runs filter chips were cut at the trailing edge (the
    /// strip sat inside the row's insets, the last chip ran past it). The
    /// strip now spans the row like the run rows, and the last chip ("Mine")
    /// scrolls fully inside it — checked in Portuguese, the widest copy.
    /// Whether the chips fit without scrolling depends on the device and the
    /// OS's list margins (on an iPhone 16 Pro / iOS 18 the Portuguese chips
    /// are ~17 pt wider than the row), so the strip is scrolled to its end
    /// first, as a user would.
    func testTheRunsFilterChipsAreNotCutAtTheEdge() {
        app = CodeNavigationUITest.launch(codeBrowsing: true, language: "pt-BR", locale: "pt_BR")
        app.openCodeRepository(CodeNavigationUITest.githubRepository, accountsLabel: "Contas", tokenLabel: "Token de acesso pessoal")
        let runs = app.element("codeRepositoryHome.runs")
        XCTAssertTrue(app.scrollTo(runs), "The Runs row")
        runs.tap()

        let strip = app.element("codeRuns.filters")
        XCTAssertTrue(strip.waitForExistence(timeout: 15), "The chips")
        let row = app.runRow(CodeNavigationUITest.githubFailedRun)
        XCTAssertTrue(row.waitForExistence(timeout: 15), "A run row")
        let chips = strip.buttons
        XCTAssertEqual(chips.count, 4, "All, Failed, Running, Mine")
        let last = chips.element(boundBy: chips.count - 1)
        strip.swipeLeft()

        XCTAssertLessThanOrEqual(strip.frame.minX, row.frame.minX + 1, "The strip starts where the rows start")
        XCTAssertGreaterThanOrEqual(strip.frame.maxX, row.frame.maxX - 1, "The strip ends where the rows end")
        XCTAssertLessThanOrEqual(last.frame.maxX, strip.frame.maxX, "The last chip isn't cut: \(last.frame) in \(strip.frame)")
    }
}
