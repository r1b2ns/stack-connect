#if DEBUG
import Foundation

/// Code navigation in the fake data mode (plan `code-navigation.md`, phase
/// 1): the branches, commits, commit details with patches, CI runs (with
/// jobs and logs) and runnable workflows of every fake code host repository,
/// after the prototype boards. The same story on every repository, around
/// its default branch:
///
/// - branches: the default one (protected, "UI Tests" failed on its tip),
///   `feature/projects` (yours, "Build & Test" running), `deploy/qa/amperia`
///   (yours, the white label's QA deploy, "Release TestFlight" passed),
///   `feature/today-tab` (yours, no CI), `release/2.6.0` (protected),
///   `fix/play-rollout-sync` (failed lint), `chore/xcstrings-cleanup`;
/// - 40 commits on the default branch (two pages), 7 of its own on
///   `feature/projects`; the tip of `feature/projects` changes 4 files with
///   real patches (one added), the other commits one file each;
/// - runs: "UI Tests" failed with 2 failed jobs out of 7 (stages Build /
///   Test / Deploy, Deploy not run), "Build & Test" running (jobs done,
///   running, queued, waiting for the Test stage, one awaiting a manual
///   approval), "Release TestFlight" run by hand with its `white_label`
///   input, a scheduled "Nightly"…;
/// - tags: `v2.6.0` (release, "Build & Test" #808 passed on the tag),
///   `v2.5.1`, `v2.5.0`, `v2.4.0`, `build-1234` (lightweight);
/// - write access: GitHub can write, GitLab only reads (the "This token
///   only reads" sheet), Azure DevOps can't tell;
/// - a repository without CI in the catalog (design-tokens) has no run.
///
/// Azure DevOps files come without a patch, like the real host: their diff
/// is computed on device (`CodeLineDiff`) from the contents before and after
/// (`Browsing.contents`).
enum FakeCodeBrowsingCatalog {

    struct Browsing: Sendable {
        var branches: [CodeBranch] = []
        /// Each branch's commits, newest first (its history included).
        var commitsByBranch: [String: [CodeCommit]] = [:]
        /// The commits with a hand-written detail, by SHA.
        var details: [String: CodeCommitDetail] = [:]
        /// The first parent of every commit, by SHA.
        var parents: [String: String] = [:]
        /// Every run, every branch, newest first (Today's runs included):
        /// the one source of the Runs list, the latest run of a branch and
        /// the commits' CI.
        var runs: [CodePipelineRun] = []
        var workflows: [CodeWorkflow] = []
        var writeAccess: CodeHostWriteAccess = .unknown
        /// The Tags screen's tags (`CodeHostBrowsing.tagList`), newest
        /// first; each points at a commit of the default branch's history.
        /// Apart from the catalog's `tags` (the sync's, Today's releases).
        var tags: [CodeTag] = []
        var defaultBranch = "main"
        /// Azure DevOps: a file's contents before / after a commit, by
        /// `contentKey(sha:path:side:)`.
        var contents: [String: String] = [:]

        /// The newest run of `branch` (the repository home's card and the
        /// repository list's latest run); `nil` when it has no CI.
        func latestRun(on branch: String?) -> CodePipelineRun? {
            runs.first { $0.branch == branch }
        }

        /// The commits of a branch, or of a tag: the history from its
        /// commit on (the default branch's first, then the others by name).
        func commits(of ref: CodeRef) -> [CodeCommit]? {
            switch ref.kind {
            case .branch:
                return commitsByBranch[ref.name]
            case .tag:
                guard let sha = tags.first(where: { $0.name == ref.name })?.commitSHA else { return nil }
                let order = [defaultBranch] + commitsByBranch.keys.filter { $0 != defaultBranch }.sorted()
                for branch in order {
                    guard let commits = commitsByBranch[branch], let index = commits.firstIndex(where: { $0.sha == sha }) else { continue }
                    return Array(commits[index...])
                }
                return nil
            }
        }

        /// Every commit known, by SHA.
        var commitsBySHA: [String: CodeCommit] {
            var result: [String: CodeCommit] = [:]
            for commit in commitsByBranch.values.joined() where result[commit.sha] == nil {
                result[commit.sha] = commit
            }
            return result
        }
    }

    enum Side: String { case old, new }

    static func contentKey(sha: String, path: String, side: Side) -> String {
        "\(sha):\(side.rawValue):\(path)"
    }

    // MARK: - Names the screens and UI tests rely on

    static let featureBranch = "feature/projects"
    static let deployBranch = "deploy/qa/amperia"
    static let releaseBranch = "release/2.6.0"
    static let noCIBranch = "feature/today-tab"
    static let failedLintBranch = "fix/play-rollout-sync"
    static let choreBranch = "chore/xcstrings-cleanup"
    /// The newest version tag: the release branch's tip, with a release and
    /// a passing "Build & Test" run (#808).
    static let releaseTag = "v2.6.0"
    /// A lightweight tag without a release nor CI.
    static let lightweightTag = "build-1234"
    /// The commits of the default branch (two pages of 30).
    static let defaultBranchCommitCount = 40
    /// The tip of `feature/projects`: 4 files, real patches.
    static let richCommitTitle = "fix(projects): one column on iPhone"
    static let releaseWorkflowName = "Release TestFlight"
    static let whiteLabelInput = "white_label"
    static let whiteLabels = ["amperia", "amperia-qa"]

    /// The failed "UI Tests" run of `repository`.
    static func failedUITestsRunId(_ repository: CodeRepository) -> String { "\(repository.externalId)-run-811" }
    /// The running "Build & Test" run of `repository`.
    static func runningBuildRunId(_ repository: CodeRepository) -> String { "\(repository.externalId)-run-812" }

    // MARK: - Building

    /// `entry` with its browsing data; the failed run's jobs and logs join
    /// the entry's `jobs` / `excerpts` so the run detail opens them.
    static func addBrowsingData(to entry: FakeCodeHostCatalog.Repository, clock: FakeClock) -> FakeCodeHostCatalog.Repository {
        var entry = entry
        let repository = entry.repository
        let host = repository.host
        let me = FakeCodeHostProvider.user(for: host)
        let defaultBranch = repository.defaultBranch ?? "main"
        let web = CodeHostWebURL.sanitized(repository.webURL)
        var browsing = Browsing()

        func sha(_ seed: String) -> String { FakeCodeHostCatalog.sha("\(repository.fullPath)#browse", seed.hashValueStable) }
        func commit(_ seed: String, _ title: String, author: String, hoursAgo: Double) -> CodeCommit {
            let value = sha(seed)
            return CodeCommit(sha: value, title: title, author: author, date: clock.date(hoursAgo: hoursAgo),
                              webURL: web?.appendingPathComponent(host == .gitlab ? "-/commit/\(value)" : "commit/\(value)"))
        }
        let people = [me.login, "mateus-r", "lukas-k", "avery-j"]

        // Default branch: 40 commits, ~7 h apart.
        let titles = [
            "test(ci): UI tests on iPhone 16 and iPad", "feat(sync): retry with backoff", "fix(widgets): refresh after sign-in",
            "chore(deps): bump swift-collections", "feat(settings): export diagnostics", "fix(launch): crash when offline",
            "refactor(storage): split caches", "docs: update README", "feat(map): offline tiles by region",
            "fix(l10n): pt-BR plurals", "perf(list): diff rows only", "ci: cache derived data"
        ]
        let main = (0..<defaultBranchCommitCount).map { index in
            commit("main.\(index)", titles[index % titles.count], author: people[index % people.count], hoursAgo: 3 + Double(index) * 7)
        }
        // feature/projects: 7 of its own, then the default branch.
        let own: [(String, String, Double)] = [
            (richCommitTitle, me.login, 0.5),
            ("test(projects): dashboard layout per size class", me.login, 1),
            ("feat(code-hosts): copy link next to token pages", "mateus-r", 3),
            ("feat(tabs): show Projects right after Apps", me.login, 3.1),
            ("feat(projects): iPad sidebar, deep links, Spotlight", me.login, 22),
            ("feat(code-hosts): GitHub, GitLab and Azure DevOps", me.login, 24),
            ("docs: update feature flags table", "mateus-r", 29)
        ]
        let feature = own.enumerated().map { index, item in commit("feature.\(index)", item.0, author: item.1, hoursAgo: item.2) } + main
        func branchCommits(_ name: String, _ ownTitles: [(String, String, Double)], behind: Int) -> [CodeCommit] {
            ownTitles.enumerated().map { index, item in commit("\(name).\(index)", item.0, author: item.1, hoursAgo: item.2) }
                + main.dropFirst(behind)
        }
        browsing.commitsByBranch = [
            defaultBranch: main,
            featureBranch: feature,
            deployBranch: branchCommits(deployBranch, [("chore(release): Amperia QA 3.6.0 (2041)", me.login, 26),
                                                       ("feat(white-label): Amperia colors", me.login, 27),
                                                       ("fix(white-label): QA bundle id", me.login, 28)], behind: 8),
            noCIBranch: branchCommits(noCIBranch, [("feat(today): live section", me.login, 50),
                                                   ("feat(today): needs attention", me.login, 52),
                                                   ("feat(today): numbers row", me.login, 53),
                                                   ("wip(today): tab icon", me.login, 54)], behind: 2),
            releaseBranch: branchCommits(releaseBranch, [], behind: 15),
            failedLintBranch: branchCommits(failedLintBranch, [("fix(play): rollout sync on resume", "lukas-k", 144),
                                                               ("fix(play): keep fraction on retry", "lukas-k", 145)], behind: 21),
            choreBranch: branchCommits(choreBranch, [("chore(l10n): remove stale strings", "avery-j", 336)], behind: 40)
        ]
        for commits in browsing.commitsByBranch.values {
            for (index, commit) in commits.enumerated() where index + 1 < commits.count {
                browsing.parents[commit.sha] = commits[index + 1].sha
            }
        }

        // Runs.
        func run(_ number: Int, _ name: String, workflowId: String, branch: String, sha: String?, status: CodePipelineStatus,
                 trigger: CodePipelineTrigger, author: String?, startedHoursAgo: Double, minutes: Double, title: String?) -> CodePipelineRun {
            let id = "\(repository.externalId)-run-\(number)"
            let state: CodePipelineState = status == .running ? .running : (status == .queued ? .queued : .completed)
            let conclusion: CodePipelineConclusion? = state == .completed ? CodePipelineConclusion(rawValue: status.rawValue) : nil
            return CodePipelineRun(
                id: id, name: name, branch: branch, commitSHA: sha, state: state, conclusion: conclusion,
                rawStatus: status.rawValue, startedAt: clock.date(hoursAgo: startedHoursAgo),
                finishedAt: state == .completed ? clock.date(hoursAgo: startedHoursAgo - minutes / 60) : nil,
                webURL: runURL(repository, id: id), workflowId: workflowId, title: title, author: author,
                runNumber: String(number), trigger: trigger
            )
        }
        let tip = { (branch: String) in browsing.commitsByBranch[branch]?.first }
        let browsingRuns = [
            run(812, "Build & Test", workflowId: "wf-build", branch: featureBranch, sha: tip(featureBranch)?.sha, status: .running,
                trigger: .push, author: me.login, startedHoursAgo: 0.07, minutes: 0, title: richCommitTitle),
            run(811, "UI Tests", workflowId: "wf-ui", branch: defaultBranch, sha: tip(defaultBranch)?.sha, status: .failed,
                trigger: .push, author: me.login, startedHoursAgo: 0.42, minutes: 14, title: tip(defaultBranch)?.title),
            run(77, releaseWorkflowName, workflowId: "wf-release", branch: deployBranch, sha: tip(deployBranch)?.sha, status: .succeeded,
                trigger: .manual, author: me.login, startedHoursAgo: 25, minutes: 21, title: releaseWorkflowName),
            run(809, "Build & Test", workflowId: "wf-build", branch: releaseBranch, sha: tip(releaseBranch)?.sha, status: .succeeded,
                trigger: .pullRequest, author: "mateus-r", startedHoursAgo: 30, minutes: 9, title: "Release 2.6.0"),
            run(806, "Lint", workflowId: "wf-lint", branch: failedLintBranch, sha: tip(failedLintBranch)?.sha, status: .failed,
                trigger: .pullRequest, author: "lukas-k", startedHoursAgo: 50, minutes: 2, title: tip(failedLintBranch)?.title),
            run(64, "Nightly", workflowId: "wf-nightly", branch: defaultBranch, sha: main[3].sha, status: .succeeded,
                trigger: .schedule, author: "avery-j", startedHoursAgo: 52, minutes: 38, title: "Nightly"),
            run(803, "Build & Test", workflowId: "wf-build", branch: choreBranch, sha: tip(choreBranch)?.sha, status: .succeeded,
                trigger: .push, author: "avery-j", startedHoursAgo: 336, minutes: 8, title: tip(choreBranch)?.title),
            // A second run of the default branch's tip, so its commit opens
            // the Runs list scoped to that commit.
            run(810, "Lint", workflowId: "wf-lint", branch: defaultBranch, sha: tip(defaultBranch)?.sha, status: .succeeded,
                trigger: .push, author: "avery-j", startedHoursAgo: 0.43, minutes: 2, title: tip(defaultBranch)?.title),
            // The run of a tag push: the hosts list it under the tag's name
            // (GitHub `head_branch`, GitLab `ref`), so the repository home
            // shows a run card for the tag.
            run(808, "Build & Test", workflowId: "wf-build", branch: releaseTag, sha: tip(releaseBranch)?.sha, status: .succeeded,
                trigger: .push, author: "mateus-r", startedHoursAgo: 29, minutes: 11, title: releaseTag)
        ]
        // One set of runs per repository: Today's (numbered, with their
        // jobs) and the story's. The catalog's headline run (`latestRun`)
        // only stands for the newest run of the default branch, so it isn't
        // listed on its own; a repository without CI (no headline, no
        // Today run: design-tokens) has no run at all.
        let hasCI = entry.latestRun != nil || !entry.recentRuns.isEmpty
        var seen = Set<String>()
        browsing.runs = (entry.recentRuns + (hasCI ? browsingRuns : []))
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }

        // The failed UI Tests run: stages Build / Test / Deploy, 2 failed
        // jobs out of 7, Deploy not run.
        let failed = browsingRuns[1]
        func job(_ run: CodePipelineRun, _ suffix: String, _ name: String, stage: String, state: CodePipelineState = .completed,
                 _ conclusion: CodePipelineConclusion?, hold: CodePipelineJobHold? = nil, startedMinutesAgo: Double?,
                 minutes: Double?, steps: [(String, CodePipelineConclusion?)] = []) -> CodePipelineJob {
            CodePipelineJob(
                id: "\(run.id)-\(suffix)", runId: run.id, name: name, stage: stage,
                state: state, conclusion: conclusion, rawStatus: conclusion?.rawValue ?? state.rawValue,
                startedAt: startedMinutesAgo.map { clock.date(hoursAgo: $0 / 60) },
                finishedAt: startedMinutesAgo.flatMap { start in minutes.map { clock.date(hoursAgo: (start - $0) / 60) } },
                webURL: run.webURL,
                steps: host == .gitlab ? [] : steps.enumerated().map { index, step in
                    let stepState: CodePipelineState = step.1 == nil ? .running : .completed
                    return CodePipelineStep(number: index + 1, name: step.0, state: stepState, conclusion: step.1)
                },
                hold: hold
            )
        }
        entry.jobs[failed.id] = [
            job(failed, "build", "Build", stage: "Build", .succeeded, startedMinutesAgo: 25, minutes: 3,
                steps: [("Checkout", .succeeded), ("Build for testing", .succeeded)]),
            job(failed, "lint", "Lint", stage: "Build", .succeeded, startedMinutesAgo: 25, minutes: 1,
                steps: [("Checkout", .succeeded), ("SwiftLint", .succeeded)]),
            job(failed, "unit", "Unit tests", stage: "Test", .succeeded, startedMinutesAgo: 22, minutes: 4,
                steps: [("Checkout", .succeeded), ("Run unit tests", .succeeded)]),
            job(failed, "ui-iphone", "UI tests (iPhone 16)", stage: "Test", .failed, startedMinutesAgo: 22, minutes: 12,
                steps: [("Checkout", .succeeded), ("Boot simulator", .succeeded), ("Run UI tests", .failed), ("Upload results", .skipped)]),
            job(failed, "ui-ipad", "UI tests (iPad Pro 13-inch)", stage: "Test", .failed, startedMinutesAgo: 22, minutes: 12.5,
                steps: [("Checkout", .succeeded), ("Boot simulator", .succeeded), ("Run UI tests", .failed), ("Upload results", .skipped)]),
            job(failed, "archive", "Archive & upload TestFlight", stage: "Deploy", .skipped, startedMinutesAgo: nil, minutes: nil),
            job(failed, "notify", "Notify QA", stage: "Deploy", .skipped, startedMinutesAgo: nil, minutes: nil)
        ]
        // The running Build & Test run: done, running, queued, waiting for
        // the Test stage and a manual job awaiting approval.
        let running = browsingRuns[0]
        entry.jobs[running.id] = [
            job(running, "build", "Build", stage: "Build", .succeeded, startedMinutesAgo: 4, minutes: 2,
                steps: [("Checkout", .succeeded), ("Build for testing", .succeeded)]),
            job(running, "lint", "Lint", stage: "Build", .succeeded, startedMinutesAgo: 4, minutes: 1,
                steps: [("Checkout", .succeeded), ("SwiftLint", .succeeded)]),
            job(running, "unit", "Unit tests", stage: "Test", state: .running, nil, startedMinutesAgo: 2, minutes: nil,
                steps: [("Checkout", .succeeded), ("Run unit tests", nil)]),
            job(running, "ui-iphone", "UI tests (iPhone 16)", stage: "Test", state: .queued, nil, startedMinutesAgo: nil, minutes: nil),
            job(running, "ui-ipad", "UI tests (iPad Pro 13-inch)", stage: "Test", state: .queued, nil, startedMinutesAgo: nil, minutes: nil),
            job(running, "firebase", "Upload to Firebase", stage: "Deploy", state: .queued, nil, hold: .previousStage,
                startedMinutesAgo: nil, minutes: nil),
            job(running, "promote", "Promote to QA", stage: "Deploy", state: .queued, nil, hold: .manualApproval,
                startedMinutesAgo: nil, minutes: nil)
        ]
        entry.excerpts["\(failed.id)-ui-iphone"] = """
        Test Suite 'ProjectsUITests' started
        Test Case '-[ProjectsUITests testDashboardShowsOneColumnOnIPhone]' started.
        ProjectsUITests.swift:118: error: XCTAssertEqual failed: ("2") is not equal to ("1") - widgets per row on iPhone
        Test Case '-[ProjectsUITests testDashboardShowsOneColumnOnIPhone]' failed (14.210 seconds).
        Executed 64 tests, with 1 failure (0 unexpected) in 402.118 seconds
        ** TEST FAILED **
        """
        entry.excerpts["\(failed.id)-ui-ipad"] = """
        Test Suite 'TodayUITests' started
        Test Case '-[TodayUITests testCurrentReleaseCardOpensTheRelease]' started.
        TodayUITests.swift:211: error: Failed to find "todayCard.release" after 15.0 seconds
        Test Case '-[TodayUITests testCurrentReleaseCardOpensTheRelease]' failed (16.004 seconds).
        Executed 64 tests, with 1 failure (0 unexpected) in 431.552 seconds
        ** TEST FAILED **
        """

        // Branches.
        let branchInfo: [(String, Bool, Int?, Int?)] = [
            (defaultBranch, true, nil, nil),
            (featureBranch, false, 7, 0),
            (deployBranch, false, 3, 8),
            (noCIBranch, false, 4, 2),
            (releaseBranch, true, 0, 15),
            (failedLintBranch, false, 2, 21),
            (choreBranch, false, 1, 40)
        ]
        browsing.branches = CodeBranch.sorted(branchInfo.compactMap { name, isProtected, ahead, behind in
            guard let tip = tip(name) else { return nil }
            let isMine = tip.author == me.login
            return CodeBranch(
                name: name,
                commitSHA: tip.sha,
                isDefault: name == defaultBranch,
                isProtected: isProtected,
                lastCommitAuthor: isMine ? me.suggestedAccountName : tip.author,
                lastCommitAuthorLogin: tip.author,
                lastCommitDate: tip.date,
                lastCommitTitle: tip.title,
                aheadCount: host == .azureDevOps ? ahead : nil,
                behindCount: host == .azureDevOps ? behind : nil,
                webURL: web?.appendingPathComponent(host == .gitlab ? "-/tree/\(name)" : "tree/\(name)")
            )
        })

        // Tags: v2.6.0 at the release branch's tip (a release, a CI run),
        // older versions down the default branch, a lightweight CI tag.
        browsing.defaultBranch = defaultBranch
        let tagInfo: [(name: String, commit: CodeCommit?, hasRelease: Bool, message: String?)] = [
            (releaseTag, tip(releaseBranch), true, "Release 2.6.0"),
            ("v2.5.1", main[20], true, "Hotfix: Play rollout sync"),
            ("v2.5.0", main[24], true, "Release 2.5.0"),
            ("v2.4.0", main[33], false, "Release 2.4.0"),
            (lightweightTag, main[5], false, nil)
        ]
        browsing.tags = CodeTag.sorted(tagInfo.compactMap { info in
            guard let commit = info.commit else { return nil }
            let page: String
            switch host {
            case .github: page = info.hasRelease ? "releases/tag/\(info.name)" : "tree/\(info.name)"
            case .gitlab: page = info.hasRelease ? "-/releases/\(info.name)" : "-/tags/\(info.name)"
            case .azureDevOps: page = ""
            }
            return CodeTag(
                name: info.name,
                commitSHA: commit.sha,
                date: commit.date,
                commitTitle: commit.title,
                commitAuthor: commit.author,
                message: host == .gitlab ? info.message : nil,
                hasRelease: host == .azureDevOps ? nil : info.hasRelease,
                webURL: host == .azureDevOps
                    ? web.flatMap { URL(string: "\($0.absoluteString)?version=GT\(info.name)") }
                    : web?.appendingPathComponent(page)
            )
        })

        // The rich commit.
        if let rich = tip(featureBranch) {
            browsing.details[rich.sha] = richDetail(rich, parent: browsing.parents[rich.sha], host: host, contents: &browsing.contents)
        }

        browsing.workflows = workflows(for: repository)
        switch host {
        case .github:      browsing.writeAccess = .canWrite
        case .gitlab:      browsing.writeAccess = .readOnly
        case .azureDevOps: browsing.writeAccess = .unknown
        }
        entry.browsing = browsing
        return entry
    }

    static func runURL(_ repository: CodeRepository, id: String) -> URL? {
        let web = CodeHostWebURL.sanitized(repository.webURL)
        switch repository.host {
        case .github:      return web?.appendingPathComponent("actions/runs/\(id)")
        case .gitlab:      return web?.appendingPathComponent("-/pipelines/\(id)")
        case .azureDevOps: return web.flatMap { URL(string: "\($0.absoluteString)/_build/results?buildId=\(id)") }
        }
    }

    // MARK: - Workflows

    /// "Release TestFlight" with a `white_label` choice, release notes and a
    /// boolean, and "Build & Test" without inputs (GitLab: the project's one
    /// pipeline, with the same inputs).
    static func workflows(for repository: CodeRepository) -> [CodeWorkflow] {
        let inputs = [
            CodeWorkflowInput(name: whiteLabelInput, summary: "White label to build", kind: .choice, defaultValue: whiteLabels[0],
                              options: whiteLabels, isRequired: true),
            CodeWorkflowInput(name: "release_notes", summary: "What to test", kind: .string, defaultValue: nil, isRequired: false),
            CodeWorkflowInput(name: "skip_tests", summary: "Skip the test step", kind: .boolean, defaultValue: "false", isRequired: false)
        ]
        let web = CodeHostWebURL.sanitized(repository.webURL)
        switch repository.host {
        case .github:
            return [
                CodeWorkflow(id: "wf-release", name: releaseWorkflowName, path: ".github/workflows/release-testflight.yml", inputs: inputs,
                             webURL: web?.appendingPathComponent("actions/workflows/release-testflight.yml")),
                CodeWorkflow(id: "wf-build", name: "Build & Test", path: ".github/workflows/build.yml", inputs: [],
                             webURL: web?.appendingPathComponent("actions/workflows/build.yml"))
            ]
        case .gitlab:
            return [CodeWorkflow(id: "pipeline", name: "pipeline", path: ".gitlab-ci.yml", inputs: inputs,
                                 webURL: web?.appendingPathComponent("-/pipelines/new"))]
        case .azureDevOps:
            return [
                CodeWorkflow(id: "12", name: releaseWorkflowName, path: "pipelines/release-testflight.yml", inputs: inputs, webURL: nil),
                CodeWorkflow(id: "11", name: "Build & Test", path: "azure-pipelines.yml", inputs: [], webURL: nil)
            ]
        }
    }

    // MARK: - Commit details

    /// The detail of a commit without a hand-written one: its title as the
    /// message and one changed file.
    static func genericDetail(_ commit: CodeCommit, parent: String?, host: CodeHostKind) -> CodeCommitDetail {
        let path = "Sources/App/\(commit.title.split(separator: ":").first.map(String.init)?.replacingOccurrences(of: "(", with: "/").replacingOccurrences(of: ")", with: "") ?? "App").swift"
        let patch = genericPatch(commit)
        var contents: [String: String] = [:]
        return detail(commit, message: commit.title, parent: parent, host: host,
                      files: [(.modified, path, nil, patch)], contents: &contents)
    }

    /// `genericDetail`'s file contents before and after (Azure DevOps).
    static func genericContents(_ detail: CodeCommitDetail) -> [String: String] {
        var contents: [String: String] = [:]
        _ = self.detail(detail.commit, message: detail.message, parent: detail.parentSHAs.first, host: .azureDevOps,
                        files: [(.modified, detail.files.first?.path ?? "", nil, genericPatch(detail.commit))], contents: &contents)
        return contents
    }

    private static func richDetail(_ commit: CodeCommit, parent: String?, host: CodeHostKind, contents: inout [String: String]) -> CodeCommitDetail {
        let message = """
        \(richCommitTitle)

        The dashboard used two columns on every width, so compact widgets were cut on iPhone. Regular width keeps two.
        """
        var collected: [String: String] = [:]
        let detail = detail(commit, message: message, parent: parent, host: host, files: [
            (.modified, "StackConnect/Modules/Projects/ProjectHome/ProjectHomeViewModel.swift", nil, viewModelPatch),
            (.modified, "StackConnect/Modules/Projects/ProjectHome/ProjectHomeView.swift", nil, viewPatch),
            (.added, "StackConnectTests/Projects/ProjectDashboardLayoutTests.swift", nil, testsPatch),
            (.modified, "StackConnect/Resources/Localizable.xcstrings", nil, stringsPatch)
        ], contents: &collected)
        contents.merge(collected) { first, _ in first }
        return detail
    }

    private static func genericPatch(_ commit: CodeCommit) -> String {
        """
        @@ -10,6 +10,7 @@ import Foundation
         
         /// \(commit.title)
         struct Change {
        -    var enabled = false
        +    var enabled = true
        +    var reason = "\(commit.title.replacingOccurrences(of: "\"", with: "'"))"
         }
         
        """
    }

    /// A detail whose files carry `patch` (GitHub, GitLab), or no patch and
    /// their contents in `contents` (Azure DevOps).
    private static func detail(_ commit: CodeCommit, message: String, parent: String?, host: CodeHostKind,
                               files: [(CodeFileChangeKind, String, String?, String)], contents: inout [String: String]) -> CodeCommitDetail {
        let changes = files.map { kind, path, previousPath, patch -> CodeFileChange in
            let counts = CodeUnifiedDiffParser.lineCounts(patch)
            if host == .azureDevOps {
                let sides = self.sides(of: patch)
                if kind != .added { contents[contentKey(sha: commit.sha, path: path, side: .old)] = sides.old }
                if kind != .deleted { contents[contentKey(sha: commit.sha, path: path, side: .new)] = sides.new }
                return CodeFileChange(path: path, previousPath: previousPath, kind: kind, additions: nil, deletions: nil, patch: nil)
            }
            return CodeFileChange(path: path, previousPath: previousPath, kind: kind, additions: counts.additions,
                                  deletions: counts.deletions, patch: patch)
        }
        return CodeCommitDetail(commit: commit, message: message, authorLogin: host == .github ? commit.author : nil,
                                authorEmail: commit.author.map { "\($0)@northwind.example" },
                                parentSHAs: parent.map { [$0] } ?? [], files: changes)
    }

    /// The file before and after `patch`, rebuilt from its hunks; the lines
    /// above the first hunk are filler, the same on both sides, so the
    /// on-device diff numbers lines like the patch.
    static func sides(of patch: String) -> (old: String, new: String) {
        let diff = CodeUnifiedDiffParser.parse(patch)
        var old: [String] = []
        var new: [String] = []
        var filler = 0
        for hunk in diff.hunks {
            while old.count < max(0, hunk.oldStart - 1) && new.count < max(0, hunk.newStart - 1) {
                filler += 1
                old.append("// filler \(filler)")
                new.append("// filler \(filler)")
            }
            for line in hunk.lines {
                switch line.kind {
                case .context:
                    old.append(line.text)
                    new.append(line.text)
                case .removed:
                    old.append(line.text)
                case .added:
                    new.append(line.text)
                }
            }
        }
        func joined(_ lines: [String]) -> String { lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n" }
        return (joined(old), joined(new))
    }

    // MARK: - Patches (after the prototype's Diff board)

    static let viewModelPatch = """
    @@ -41,10 +41,16 @@ struct ProjectDashboardLayout
     /// Rows of the dashboard grid.
     enum ProjectDashboardLayout {
    -    static let columns = 2
    +    /// One column on iPhone, two on iPad and Mac.
    +    static func columns(isRegularWidth: Bool) -> Int {
    +        isRegularWidth ? 2 : 1
    +    }

    -    static func rows(for widgets: [HomeWidget]) -> [Row] {
    +    static func rows(for widgets: [HomeWidget], columns: Int) -> [Row] {
             var rows: [Row] = []
             var pending: [HomeWidget] = []
    -        for widget in widgets where widget.size == .compact {
    +        for widget in widgets {
    +            guard columns > 1, widget.size == .compact else {
    +                rows.append(.single(widget)); continue
    +            }
                 pending.append(widget)
                 if pending.count == columns {
    @@ -88,4 +94,5 @@ final class ProjectHomeViewModel: ProjectHomeViewModelProtocol {
         func reloadLayout() {
    -        uiState.rows = ProjectDashboardLayout.rows(for: uiState.widgets)
    +        let columns = ProjectDashboardLayout.columns(isRegularWidth: isRegularWidth)
    +        uiState.rows = ProjectDashboardLayout.rows(for: uiState.widgets, columns: columns)
         }
     }
    """

    static let viewPatch = """
    @@ -22,8 +22,13 @@ struct ProjectHomeView<ViewModel: ProjectHomeViewModelProtocol>: View {
         @ObservedObject var viewModel: ViewModel
    +    @Environment(\\.horizontalSizeClass) private var sizeClass

         var body: some View {
             buildContent()
    -            .onAppear { viewModel.reloadLayout() }
    +            .onAppear {
    +                viewModel.isRegularWidth = sizeClass == .regular
    +                viewModel.reloadLayout()
    +            }
    +            .onChange(of: sizeClass) { viewModel.isRegularWidth = $0 == .regular }
                 .navigationTitle(viewModel.uiState.name)
         }
     }
    """

    static let testsPatch = """
    @@ -0,0 +1,13 @@
    +import XCTest
    +@testable import StackConnect
    +
    +final class ProjectDashboardLayoutTests: XCTestCase {
    +
    +    func testOneColumnOnIPhone() {
    +        XCTAssertEqual(ProjectDashboardLayout.columns(isRegularWidth: false), 1)
    +    }
    +
    +    func testTwoColumnsOnIPad() {
    +        XCTAssertEqual(ProjectDashboardLayout.columns(isRegularWidth: true), 2)
    +    }
    +}
    """

    static let stringsPatch = """
    @@ -1204,3 +1204,4 @@
         "Projects" : {
    -      "comment" : "Tab title.",
    +      "comment" : "Tab title: the Projects tab.",
    +      "extractionState" : "manual",
           "localizations" : {
    """
}

private extension String {
    /// A hash that is the same at every launch (`hashValue` isn't).
    var hashValueStable: Int {
        var value: UInt64 = 5_381
        for byte in utf8 { value = (value &* 33) &+ UInt64(byte) }
        return Int(truncatingIfNeeded: value & 0x7FFF_FFFF)
    }
}
#endif
