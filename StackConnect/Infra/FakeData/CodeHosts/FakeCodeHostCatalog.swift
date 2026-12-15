#if DEBUG
import Foundation

/// The invented repositories of the fake data mode's code host accounts
/// (Northwind Labs on GitHub, GitLab and Azure DevOps). One repository per
/// host carries the name of a fake App Store app (Trailhead), so project
/// suggestions can match it (plan `projects.md` §9, phase 5b).
enum FakeCodeHostCatalog {

    struct Repository: Sendable {
        var repository: CodeRepository
        /// The catalog's headline run: whether the repository has CI, the
        /// seed of Today's runs. Not listed: the provider and the repository
        /// list cache answer the newest browsing run of the default branch
        /// (`browsing.latestRun(on:)`).
        var latestRun: CodePipelineRun?
        var pullRequests: [CodePullRequest]
        var tags: [CodeTag]
        let commits: [CodeCommit]
        /// The runs of the last 24 hours, every branch (Today).
        var recentRuns: [CodePipelineRun] = []
        /// The jobs of a run, by run id (the run detail).
        var jobs: [String: [CodePipelineJob]] = [:]
        /// The failing log excerpt of a job, by job id.
        var excerpts: [String: String] = [:]
        /// Comments on pull / merge requests, newest first (Today, phase 3).
        var comments: [CodeComment] = []
        /// Pushes, merges, tags…, newest first (Today, phase 3).
        var events: [CodeActivityEvent] = []
        /// Branches, commits, details, runs and workflows (code navigation,
        /// `FakeCodeBrowsingCatalog`).
        var browsing = FakeCodeBrowsingCatalog.Browsing()
        /// Each pull request's detail, reviewers, conversation, files and
        /// checks, by number (pull request reviews,
        /// `FakeCodePullRequestCatalog`).
        var reviews: [Int: FakeCodePullRequestCatalog.PullRequest] = [:]
    }

    /// The token of every fake code host account: a placeholder, never sent.
    static let placeholderToken = "fake-data-mode-token-not-real"
    static let gitLabInstance = URL(string: "https://gitlab.fakedata.example")!
    static let azureOrganization = "northwind"

    static func repositories(for host: CodeHostKind, clock: FakeClock) -> [Repository] {
        catalogRepositories(for: host, clock: clock).map {
            FakeCodePullRequestCatalog.addReviewData(
                to: FakeCodeBrowsingCatalog.addBrowsingData(to: addTodayData(to: $0, clock: clock), clock: clock),
                clock: clock
            )
        }
    }

    private static func catalogRepositories(for host: CodeHostKind, clock: FakeClock) -> [Repository] {
        switch host {
        case .github:
            return [
                make(.github, id: "810001", path: "northwind-labs/trailhead-ios", branch: "main", visibility: .private,
                     summary: "Trailhead for iPhone and iPad: offline hiking maps & GPS.", activeHoursAgo: 3, clock: clock,
                     run: (.completed, .succeeded, "CI", 3),
                     pulls: [("Offline tile cache: evict by region", "mateus-r", false, 1),
                             ("Bump version to 3.2.0", "avery-j", false, 0.2),
                             ("WIP: Apple Watch route preview", "lukas-k", true, 6)],
                     tags: ["v3.1.0", "v3.0.2", "v3.0.0"]),
                make(.github, id: "810002", path: "northwind-labs/ledger-pocket", branch: "main", visibility: .private,
                     summary: "Ledger Pocket: budgets and receipts.", activeHoursAgo: 30, clock: clock,
                     run: (.completed, .failed, "Tests", 30),
                     pulls: [("Fix currency rounding on export", "avery-j", false, 2)],
                     tags: ["v2.4.1", "v2.4.0"]),
                make(.github, id: "810003", path: "northwind-labs/design-tokens", branch: "main", visibility: .public,
                     summary: "Shared colors, type and spacing.", activeHoursAgo: 200, clock: clock,
                     run: nil, pulls: [], tags: ["1.8.0"])
            ]
        case .gitlab:
            return [
                make(.gitlab, id: "42001", path: "northwind/mobile/trailhead-android", branch: "main", visibility: .private,
                     summary: "Trailhead for Android.", activeHoursAgo: 5, clock: clock,
                     run: (.running, nil, "pipeline", 0.1),
                     pulls: [("Material 3 map controls", "mateus-r", false, 2)],
                     tags: ["v3.1.0", "v3.0.0"]),
                make(.gitlab, id: "42002", path: "northwind/platform/api-gateway", branch: "develop", visibility: .internal,
                     summary: "Public API gateway.", activeHoursAgo: 50, clock: clock,
                     run: (.completed, .succeeded, "pipeline", 50),
                     pulls: [], tags: ["2026.12.1"])
            ]
        case .azureDevOps:
            return [
                make(.azureDevOps, id: "8f2b6c1e-0000-4000-8000-000000000001", path: "northwind/Mobile/Trailhead", branch: "main", visibility: .private,
                     summary: nil, activeHoursAgo: 12, clock: clock,
                     run: (.completed, .succeeded, "Trailhead-CI", 12),
                     pulls: [("Release notes for 3.2.0", "Jordan Avery", false, 0.5)],
                     tags: ["v3.1.0"]),
                make(.azureDevOps, id: "8f2b6c1e-0000-4000-8000-000000000002", path: "northwind/Mobile/Mosaic Notes", branch: "main", visibility: .private,
                     summary: nil, activeHoursAgo: 90, clock: clock,
                     run: (.completed, .cancelled, "Mosaic-CI", 90),
                     pulls: [], tags: []),
                // Today's white label deliveries (`FakeDeliveryCatalog`).
                make(.azureDevOps, id: FakeDeliveryCatalog.repositoryId, path: FakeDeliveryCatalog.repositoryPath, branch: "main",
                     visibility: .private, summary: nil, activeHoursAgo: 0.1, clock: clock,
                     run: nil, pulls: [], tags: ["v3.5.2"])
            ]
        }
    }

    // MARK: - Today

    /// The tag pushed a moment ago on Trailhead for iPhone: Today's "new tag"
    /// activity (the fake snapshots mark it first seen an hour ago).
    static let newTag = "v3.2.0-beta.1"
    /// The run ids Today's UI tests open.
    static let runningRunId = "810001-run-live"
    static let failedRunId = "810002-run-failed"
    static let failedJobId = "810002-job-tests"
    /// The pull request of Trailhead for iPhone with recent comments
    /// (phase 3): "Bump version to 3.2.0".
    static let commentedPullRequest = 42
    /// The GitLab merge request merged a moment ago (phase 3).
    static let mergedMergeRequest = 39

    /// Today's data (plan `today.md` §10 phases 2 and 3): a run in progress
    /// on Trailhead for iPhone and on Trailhead for Android, a failed test
    /// run on Ledger Pocket (jobs, failing step, log excerpt), Azure DevOps'
    /// finished build, review requests for the fake user, a new tag;
    /// comments on Trailhead's "Bump version" pull request and on Ledger
    /// Pocket's, a push, a tag and a merge on GitHub, a merge and a push on
    /// GitLab, a completed pull request and a push on Azure DevOps.
    private static func addTodayData(to entry: Repository, clock: FakeClock) -> Repository {
        var entry = entry
        let repository = entry.repository
        let web = repository.webURL
        // Numbered like the browsing runs (`FakeCodeBrowsingCatalog`): the
        // Runs list and the run detail show "Tests #808".
        func run(_ id: String, number: Int, name: String, workflowId: String?, branch: String, state: CodePipelineState,
                 conclusion: CodePipelineConclusion?, startedHoursAgo: Double, durationHours: Double?,
                 title: String, author: String) -> CodePipelineRun {
            CodePipelineRun(
                id: id, name: name, branch: branch, commitSHA: sha(repository.fullPath, 40 + id.count),
                state: state, conclusion: conclusion, rawStatus: conclusion?.rawValue ?? state.rawValue,
                startedAt: clock.date(hoursAgo: startedHoursAgo),
                finishedAt: durationHours.map { clock.date(hoursAgo: startedHoursAgo - $0) },
                webURL: web?.appendingPathComponent(repository.host == .gitlab ? "-/pipelines/\(id)" : "actions/runs/\(id)"),
                workflowId: workflowId, title: title, author: author, runNumber: String(number), trigger: .push
            )
        }
        /// A run of the catalog (`make`) as Today shows it, numbered.
        func numbered(_ run: CodePipelineRun, _ number: Int, title: String, author: String) -> CodePipelineRun {
            var run = run
            run.title = title
            run.author = author
            run.runNumber = String(number)
            run.trigger = .push
            return run
        }
        func step(_ number: Int, _ name: String, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed) -> CodePipelineStep {
            CodePipelineStep(number: number, name: name, state: state, conclusion: conclusion)
        }
        func comment(_ id: String, pull: Int, author: String, hoursAgo: Double, body: String,
                     path: String? = nil, line: Int? = nil) -> CodeComment {
            let pullPath = repository.host == .gitlab ? "-/merge_requests/\(pull)" : "pull/\(pull)"
            return CodeComment(id: id, pullRequestNumber: pull, author: author, body: body, filePath: path, line: line,
                               createdAt: clock.date(hoursAgo: hoursAgo), webURL: web?.appendingPathComponent(pullPath))
        }
        func event(_ id: String, _ kind: CodeActivityKind, actor: String, ref: String? = nil, title: String? = nil,
                   number: Int? = nil, hoursAgo: Double, commits: Int? = nil) -> CodeActivityEvent {
            CodeActivityEvent(id: id, kind: kind, actor: actor, ref: ref, title: title, number: number,
                              date: clock.date(hoursAgo: hoursAgo), webURL: web, commitCount: commits)
        }
        switch repository.fullPath {
        case "northwind-labs/trailhead-ios":
            let live = run(runningRunId, number: 808, name: "Release", workflowId: "7001", branch: "release/3.2", state: .running, conclusion: nil,
                           startedHoursAgo: 0.07, durationHours: nil, title: "Bump version to 3.2.0", author: "avery-j")
            let passed = run("810001-run-ci", number: 807, name: "CI", workflowId: "7000", branch: "main", state: .completed, conclusion: .succeeded,
                             startedHoursAgo: 3.2, durationHours: 0.2, title: "Offline tile cache: evict by region", author: "mateus-r")
            entry.recentRuns = [live, passed]
            entry.jobs[live.id] = [
                CodePipelineJob(id: "810001-job-build", runId: live.id, name: "Build", state: .completed, conclusion: .succeeded,
                                rawStatus: "success", startedAt: clock.date(hoursAgo: 0.07), finishedAt: clock.date(hoursAgo: 0.03),
                                webURL: live.webURL, steps: [step(1, "Checkout", .succeeded), step(2, "Build", .succeeded)]),
                CodePipelineJob(id: "810001-job-archive", runId: live.id, name: "Archive and upload", state: .running, conclusion: nil,
                                rawStatus: "in_progress", startedAt: clock.date(hoursAgo: 0.03), finishedAt: nil, webURL: live.webURL,
                                steps: [step(1, "Checkout", .succeeded), step(2, "Archive", nil, state: .running), step(3, "Upload to TestFlight", nil, state: .queued)])
            ]
            entry.tags.insert(CodeTag(name: newTag, commitSHA: live.commitSHA, date: nil), at: 0)
            entry.pullRequests = entry.pullRequests.map { pull in
                var pull = pull
                pull.requestedReviewers = pull.title.hasPrefix("Bump version") ? ["northwind-labs"] : []
                if pull.number == commentedPullRequest { pull.sourceBranch = "release/3.2" }
                return pull
            }
            entry.comments = [
                comment("review.9001", pull: commentedPullRequest, author: "mateus-r", hoursAgo: 0.4,
                        body: "CFBundleShortVersionString still says 3.1.1 in the widget extension.",
                        path: "TrailheadWidget/Info.plist", line: 22),
                comment("issue.9002", pull: commentedPullRequest, author: "lukas-k", hoursAgo: 1.1,
                        body: "Release notes are in. Ready once CI is green."),
                comment("issue.9003", pull: commentedPullRequest, author: "avery-j", hoursAgo: 5,
                        body: "Bumped the build number too.")
            ]
            entry.events = [
                event("gh-push-1", .push, actor: "avery-j", ref: "release/3.2", hoursAgo: 0.08),
                event("gh-tag-1", .tag, actor: "avery-j", ref: newTag, hoursAgo: 1),
                event("gh-merge-1", .merge, actor: "mateus-r", ref: "main", title: "Map style picker", number: 40, hoursAgo: 6)
            ]
        case "northwind-labs/ledger-pocket":
            let failed = run(failedRunId, number: 808, name: "Tests", workflowId: "7100", branch: "main", state: .completed, conclusion: .failed,
                             startedHoursAgo: 1.4, durationHours: 0.15, title: "Fix currency rounding on export", author: "avery-j")
            entry.recentRuns = [failed]
            entry.jobs[failed.id] = [
                CodePipelineJob(id: "810002-job-lint", runId: failed.id, name: "Lint", state: .completed, conclusion: .succeeded,
                                rawStatus: "success", startedAt: clock.date(hoursAgo: 1.4), finishedAt: clock.date(hoursAgo: 1.38),
                                webURL: failed.webURL, steps: [step(1, "Checkout", .succeeded), step(2, "SwiftLint", .succeeded)]),
                CodePipelineJob(id: failedJobId, runId: failed.id, name: "Unit tests", state: .completed, conclusion: .failed,
                                rawStatus: "failure", startedAt: clock.date(hoursAgo: 1.38), finishedAt: clock.date(hoursAgo: 1.25),
                                webURL: failed.webURL,
                                steps: [step(1, "Checkout", .succeeded), step(2, "Select Xcode", .succeeded),
                                        step(3, "Run tests", .failed), step(4, "Upload results", .skipped)])
            ]
            entry.comments = [
                comment("issue.9101", pull: 41, author: "lukas-k", hoursAgo: 1.6,
                        body: "Can we add a test for negative amounts while we're here?")
            ]
            entry.excerpts[failedJobId] = """
            Test Suite 'LedgerPocketTests' started
            Test Case '-[CurrencyRoundingTests testExportRoundsHalfEven]' started.
            CurrencyRoundingTests.swift:42: error: XCTAssertEqual failed: ("12.35") is not equal to ("12.34")
            Test Case '-[CurrencyRoundingTests testExportRoundsHalfEven]' failed (0.012 seconds).
            Test Suite 'CurrencyRoundingTests' failed.
            Executed 214 tests, with 1 failure (0 unexpected) in 8.412 seconds
            ** TEST FAILED **
            Process completed with exit code 65.
            """
        case "northwind/mobile/trailhead-android":
            if let latest = entry.latestRun {
                let live = numbered(latest, 808, title: "Material 3 map controls", author: "mateus-r")
                // The deploy that put 4.3.0 (4303) on Google Play's internal
                // track (`FakeDeliveryCatalog`).
                entry.recentRuns = [live, FakeDeliveryCatalog.playRun(repository: repository, clock: clock)]
                // GitLab stages: setup and build done, test running,
                // update_jira waiting for it (the Running Pipelines widget
                // and Today's live run card draw them).
                entry.jobs[live.id] = [
                    CodePipelineJob(id: "42001-job-setup", runId: live.id, name: "setup", stage: "setup", state: .completed,
                                    conclusion: .succeeded, rawStatus: "success", startedAt: latest.startedAt, finishedAt: clock.date(hoursAgo: 0.25),
                                    webURL: live.webURL),
                    CodePipelineJob(id: "42001-job-build", runId: live.id, name: "assembleRelease", stage: "build", state: .completed,
                                    conclusion: .succeeded, rawStatus: "success", startedAt: clock.date(hoursAgo: 0.25), finishedAt: clock.date(hoursAgo: 0.05),
                                    webURL: live.webURL),
                    CodePipelineJob(id: "42001-job-test", runId: live.id, name: "testReleaseUnitTest", stage: "test", state: .running,
                                    conclusion: nil, rawStatus: "running", startedAt: clock.date(hoursAgo: 0.05), finishedAt: nil, webURL: live.webURL),
                    CodePipelineJob(id: "42001-job-jira", runId: live.id, name: "update_jira", stage: "update_jira", state: .queued,
                                    conclusion: nil, rawStatus: "created", startedAt: nil, finishedAt: nil, webURL: live.webURL,
                                    hold: .previousStage)
                ]
            }
            entry.pullRequests = entry.pullRequests.map { pull in
                var pull = pull
                pull.requestedReviewers = ["northwind"]
                return pull
            }
            entry.events = [
                event("gl-merge-1", .merge, actor: "mateus-r", ref: "main", title: "Offline maps for Android",
                      number: mergedMergeRequest, hoursAgo: 2),
                event("gl-push-1", .push, actor: "mateus-r", ref: "main", title: "Merge branch 'offline-maps' into 'main'",
                      hoursAgo: 2.01, commits: 3)
            ]
        case FakeDeliveryCatalog.repositoryPath:
            let deliveries = FakeDeliveryCatalog.whiteLabelRuns(repository: repository, clock: clock)
            entry.recentRuns = deliveries.runs
            entry.latestRun = deliveries.runs.first
            entry.jobs = deliveries.jobs
            entry.excerpts = deliveries.excerpts
        case "northwind/Mobile/Trailhead":
            if let latest = entry.latestRun {
                entry.recentRuns = [numbered(latest, 807, title: "Release notes for 3.2.0", author: "Jordan Avery")]
            }
            entry.events = [
                event("pr.38.completed", .merge, actor: "Jordan Avery", ref: "main", title: "Crash fix for 3.1.1",
                      number: 38, hoursAgo: 4),
                event("push.77.refs/heads/main", .push, actor: "Jordan Avery", ref: "main", hoursAgo: 4.01)
            ]
        default:
            break
        }
        return entry
    }

    // MARK: - Building

    private static func make(
        _ host: CodeHostKind,
        id: String,
        path: String,
        branch: String,
        visibility: CodeRepositoryVisibility,
        summary: String?,
        activeHoursAgo: Double,
        clock: FakeClock,
        run: (CodePipelineState, CodePipelineConclusion?, String, Double)?,
        pulls: [(String, String, Bool, Double)],
        tags: [String]
    ) -> Repository {
        let name = String(path.split(separator: "/").last ?? "")
        let web = webURL(host, path: path)
        let repository = CodeRepository(
            host: host,
            externalId: id,
            fullPath: path,
            name: name,
            defaultBranch: branch,
            webURL: web,
            visibility: visibility,
            lastActivityAt: clock.date(hoursAgo: activeHoursAgo),
            summary: summary
        )
        let latestRun = run.map { state, conclusion, runName, hoursAgo in
            CodePipelineRun(
                id: "\(id)-run",
                name: runName,
                branch: branch,
                commitSHA: sha(path, 0),
                state: state,
                conclusion: conclusion,
                rawStatus: conclusion?.rawValue ?? state.rawValue,
                startedAt: clock.date(hoursAgo: hoursAgo + 0.2),
                finishedAt: state == .completed ? clock.date(hoursAgo: hoursAgo) : nil,
                webURL: web?.appendingPathComponent(host == .gitlab ? "-/pipelines" : "actions")
            )
        }
        let pullRequests = pulls.enumerated().map { index, pull in
            let (title, author, isDraft, daysAgo) = pull
            let number = 40 + pulls.count - index
            return CodePullRequest(
                number: number,
                title: title,
                author: author,
                createdAt: clock.date(daysAgo: daysAgo),
                webURL: web?.appendingPathComponent(host == .gitlab ? "-/merge_requests/\(number)" : "pull/\(number)"),
                isDraft: isDraft,
                sourceBranch: "feature/\(number)",
                targetBranch: branch
            )
        }
        let codeTags = tags.enumerated().map { index, tag in
            CodeTag(name: tag, commitSHA: sha(path, index + 1), date: host == .gitlab ? clock.date(daysAgo: Double(index + 1) * 20) : nil)
        }
        let commits = (0..<5).map { index in
            CodeCommit(
                sha: sha(path, index + 10),
                title: commitTitle(index, host: host),
                author: "Northwind Bot",
                date: clock.date(daysAgo: Double(index) * 2),
                webURL: web?.appendingPathComponent("commit/\(sha(path, index + 10))")
            )
        }
        return Repository(repository: repository, latestRun: latestRun, pullRequests: pullRequests, tags: codeTags, commits: commits)
    }

    /// Some commits are merged pull requests, titled as each host titles
    /// them (squash "(#41)" on GitHub, "Merged PR 41:" on Azure DevOps), so
    /// the release timeline lists them.
    private static func commitTitle(_ index: Int, host: CodeHostKind) -> String {
        let titles = ["Update dependencies", "Fix crash on launch", "Polish settings screen", "Add widget", "Refactor sync"]
        let number = 41 - index
        guard index % 2 == 1 else { return titles[index] }
        switch host {
        case .github:      return "\(titles[index]) (#\(number))"
        case .azureDevOps: return "Merged PR \(number): \(titles[index])"
        case .gitlab:      return titles[index]
        }
    }

    static func webURL(_ host: CodeHostKind, path: String) -> URL? {
        switch host {
        case .github:
            return URL(string: "https://github.com/\(path)")
        case .gitlab:
            return URL(string: "\(gitLabInstance.absoluteString)/\(path)")
        case .azureDevOps:
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count == 3 else { return nil }
            let project = parts[1].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? parts[1]
            let repo = parts[2].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? parts[2]
            return URL(string: "https://dev.azure.com/\(parts[0])/\(project)/_git/\(repo)")
        }
    }

    static func sha(_ seed: String, _ index: Int) -> String {
        let value = UInt64(bitPattern: Int64(FakeAppStoreConnectCatalog.hash("\(seed)#\(index)")))
        return String(format: "%016llx%016llx", value, value &* 31).prefix(40).description
    }
}

// MARK: - Provider

/// `CodeHostProviderMaking` of the fake data mode: answers from
/// `FakeCodeHostCatalog`, never the network.
struct FakeCodeHostProviderFactory: CodeHostProviderMaking {
    let clock: FakeClock

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        FakeCodeHostProvider(host: credentials.host, clock: clock)
    }
}

struct FakeCodeHostProvider: CodeHostProviding {
    let host: CodeHostKind
    let clock: FakeClock

    private var catalog: [FakeCodeHostCatalog.Repository] {
        FakeCodeHostCatalog.repositories(for: host, clock: clock)
    }

    /// The catalog's repository, or a fork this session created
    /// (`FakeCodeDiscoveryWriteStore`): its source's data under the fork's
    /// name, so "Open Fork" shows a full home.
    func entry(_ repository: CodeRepository) throws -> FakeCodeHostCatalog.Repository {
        if let entry = catalog.first(where: { $0.repository.id == repository.id }) { return entry }
        if let fork = FakeCodeDiscoveryWriteStore.shared.fork(id: repository.id),
           var entry = catalog.first(where: { $0.repository.id == fork.sourceId }) {
            entry.repository = fork.repository
            return entry
        }
        throw CodeHostError.notFound
    }

    func currentUser() async throws -> CodeHostUser {
        Self.user(for: host)
    }

    static func user(for host: CodeHostKind) -> CodeHostUser {
        switch host {
        case .github:      return CodeHostUser(login: "northwind-labs", displayName: "Northwind Labs")
        case .gitlab:      return CodeHostUser(login: "northwind", displayName: "Northwind Labs")
        case .azureDevOps: return CodeHostUser(login: FakeCodeHostCatalog.azureOrganization, displayName: nil)
        }
    }

    /// The catalog's, then the forks this session created.
    func repositories() async throws -> [CodeRepository] {
        catalog.map(\.repository) + FakeCodeDiscoveryWriteStore.shared.forks(host: host).map(\.repository)
    }

    /// The newest run of the branch (the default one when `nil`) among the
    /// runs the Runs list shows (`pipelineRuns`): the browsing runs and this
    /// session's CI writes (`FakeCIWriteStore`), so the repository list, the
    /// repository home's card and the Runs list agree.
    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? {
        let shownBranch = branch ?? repository.defaultBranch
        let runs = try entry(repository).browsing.runs + (await addedRuns(in: repository))
        var current: [CodePipelineRun] = []
        for run in runs where run.branch == shownBranch {
            // A restart moves a run's start: sort on the runs as they stand.
            current.append(await currentWrites(run))
        }
        guard let newest = current.max(by: { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }) else { return nil }
        return await observeWrites(newest)
    }

    /// The catalog's, without the ones merged this session
    /// (`FakeReviewStore`).
    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        try await openPulls(in: repository)
    }

    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount {
        .page(count: try await openPulls(in: repository).count)
    }

    func tags(in repository: CodeRepository) async throws -> [CodeTag] {
        try entry(repository).tags
    }

    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] {
        try entry(repository).commits
    }

    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun] {
        let runs = try entry(repository).recentRuns + (await addedRuns(in: repository))
        var current: [CodePipelineRun] = []
        for run in runs {
            current.append(await currentWrites(run))
        }
        return current.filter { ($0.startedAt ?? .distantPast) >= since || $0.isLive }
    }

    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun? {
        let entry = try entry(repository)
        let known = entry.recentRuns + [entry.latestRun].compactMap { $0 } + entry.browsing.runs
        let added = await addedRuns(in: repository)
        guard let run = known.first(where: { $0.id == id }) ?? added.first(where: { $0.id == id }) else { return nil }
        return await observeWrites(run)
    }

    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] {
        let base = try entry(repository).jobs[run.id] ?? []
        return await FakeCIWriteStore.shared.jobs(of: run, host: host, base: base)
    }

    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String? {
        try entry(repository).excerpts[job.id].flatMap { CodeHostLogExcerpt.tail(of: $0) }
    }

    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment] {
        try entry(repository).comments.filter { $0.createdAt >= since }
    }

    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent] {
        try entry(repository).events.filter { $0.date >= since }
    }
}
#endif
