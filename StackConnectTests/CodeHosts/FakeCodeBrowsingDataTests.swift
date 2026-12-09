import XCTest
@testable import StackConnect

/// The fake data mode's code navigation (`FakeCodeBrowsingCatalog` served by
/// `FakeCodeHostProvider`): the shape the later phases' screens rely on, for
/// every host, and the factory seams.
final class FakeCodeBrowsingDataTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_796_000_000))

    private func repository(_ host: CodeHostKind, index: Int = 0) throws -> CodeRepository {
        try XCTUnwrap(FakeCodeHostCatalog.repositories(for: host, clock: clock)[safe: index]?.repository)
    }

    // MARK: - Factory

    func testTheFakeAndLiveFactoriesServeBrowsingAndCIWrites() {
        let credentials = CodeHostCredentials(host: .github, token: FakeCodeHostCatalog.placeholderToken)

        XCTAssertNotNil(FakeCodeHostProviderFactory(clock: clock).makeBrowser(credentials: credentials))
        XCTAssertNotNil(FakeCodeHostProviderFactory(clock: clock).makeCIWriter(credentials: credentials))
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let live = CodeHostCredentials(host: host, token: "t", instanceURL: URL(string: "https://gitlab.example.com"), organization: "org")
            XCTAssertNotNil(LiveCodeHostProviderFactory().makeBrowser(credentials: live), "\(host)")
            XCTAssertNotNil(LiveCodeHostProviderFactory().makeCIWriter(credentials: live), "\(host)")
        }
    }

    // MARK: - Branches and commits

    func testEveryRepositoryHasTheStorysBranches() async throws {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let provider = FakeCodeHostProvider(host: host, clock: clock)
            for entry in FakeCodeHostCatalog.repositories(for: host, clock: clock) {
                let branches = try await provider.branches(in: entry.repository)
                let names = branches.map(\.name)
                XCTAssertEqual(names.first, entry.repository.defaultBranch, "\(entry.repository.fullPath)")
                for name in [FakeCodeBrowsingCatalog.featureBranch, FakeCodeBrowsingCatalog.deployBranch, FakeCodeBrowsingCatalog.releaseBranch,
                             FakeCodeBrowsingCatalog.noCIBranch, FakeCodeBrowsingCatalog.failedLintBranch, FakeCodeBrowsingCatalog.choreBranch] {
                    XCTAssertTrue(names.contains(name), "\(entry.repository.fullPath) lacks \(name)")
                }
                XCTAssertTrue(branches[0].isProtected)
                XCTAssertTrue(branches.allSatisfy { $0.commitSHA != nil && $0.lastCommitDate != nil })
                XCTAssertEqual(branches.first { $0.name == FakeCodeBrowsingCatalog.deployBranch }?.aheadCount, host == .azureDevOps ? 3 : nil)
            }
        }
    }

    func testLatestRunFollowsTheAskedBranch() async throws {
        let repository = try repository(.github)
        let provider = FakeCodeHostProvider(host: .github, clock: clock)

        let defaultRun = try await provider.latestPipelineRun(in: repository, branch: nil)
        let sameAsDefault = try await provider.latestPipelineRun(in: repository, branch: repository.defaultBranch)
        let featureRun = try await provider.latestPipelineRun(in: repository, branch: FakeCodeBrowsingCatalog.featureBranch)
        let noCIRun = try await provider.latestPipelineRun(in: repository, branch: FakeCodeBrowsingCatalog.noCIBranch)

        XCTAssertEqual(sameAsDefault, defaultRun)
        XCTAssertEqual(featureRun?.branch, FakeCodeBrowsingCatalog.featureBranch)
        XCTAssertEqual(featureRun?.status, .running)
        XCTAssertNil(noCIRun)
    }

    // MARK: - Tags

    func testEveryRepositoryHasTheStorysTagsNewestFirst() async throws {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let provider = FakeCodeHostProvider(host: host, clock: clock)
            for entry in FakeCodeHostCatalog.repositories(for: host, clock: clock) {
                let tags = try await provider.tagList(in: entry.repository)
                let names = Set(tags.map(\.name))
                XCTAssertEqual(names, [FakeCodeBrowsingCatalog.releaseTag, "v2.5.1", "v2.5.0", "v2.4.0", FakeCodeBrowsingCatalog.lightweightTag],
                               entry.repository.fullPath)
                XCTAssertEqual(tags, CodeTag.sorted(tags), "Newest first")
                XCTAssertTrue(tags.allSatisfy { $0.commitSHA != nil && $0.commitTitle != nil && $0.date != nil })
                let release = try XCTUnwrap(tags.first { $0.name == FakeCodeBrowsingCatalog.releaseTag })
                let lightweight = try XCTUnwrap(tags.first { $0.name == FakeCodeBrowsingCatalog.lightweightTag })
                XCTAssertEqual(release.hasRelease, host == .azureDevOps ? nil : true, "\(host)")
                XCTAssertEqual(lightweight.hasRelease, host == .azureDevOps ? nil : false, "\(host)")
                XCTAssertNil(lightweight.message)
                XCTAssertEqual(release.message != nil, host == .gitlab, "Only GitLab lists annotated messages")
            }
        }
    }

    func testATagsCommitsRunAndCIAreItsOwn() async throws {
        let repository = try repository(.github)
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let tags = try await provider.tagList(in: repository)
        let release = try XCTUnwrap(tags.first { $0.name == FakeCodeBrowsingCatalog.releaseTag })
        let branches = try await provider.branches(in: repository)
        let releaseBranch = try XCTUnwrap(branches.first { $0.name == FakeCodeBrowsingCatalog.releaseBranch })

        let commits = try await provider.commits(in: repository, ref: .tag(FakeCodeBrowsingCatalog.releaseTag), cursor: nil)
        let run = try await provider.latestPipelineRun(in: repository, ref: .tag(FakeCodeBrowsingCatalog.releaseTag))
        let statuses = try await provider.commitStatuses(for: [try XCTUnwrap(release.commitSHA)],
                                                         ref: .tag(FakeCodeBrowsingCatalog.releaseTag), in: repository)
        let tagRuns = try await provider.pipelineRuns(in: repository, filter: CodeRunFilter(ref: .tag(FakeCodeBrowsingCatalog.releaseTag)),
                                                      cursor: nil)

        XCTAssertEqual(release.commitSHA, releaseBranch.commitSHA, "v2.6.0 is the release branch's tip")
        XCTAssertEqual(commits.items.first?.sha, release.commitSHA, "A tag's commits start at its commit")
        XCTAssertEqual(commits.items.count, FakeCodeBrowsingCatalog.defaultBranchCommitCount - 15,
                       "Its history is the default branch's from the release branch's base on (one page)")
        XCTAssertNil(commits.nextCursor)
        XCTAssertEqual(run?.runNumber, "808")
        XCTAssertEqual(run?.name, "Build & Test")
        XCTAssertEqual(run?.status, .succeeded)
        XCTAssertEqual(statuses, [try XCTUnwrap(release.commitSHA): .succeeded])
        XCTAssertEqual(tagRuns.items.map(\.runNumber), ["808"])
        let noCI = try await provider.latestPipelineRun(in: repository, ref: .tag(FakeCodeBrowsingCatalog.lightweightTag))
        XCTAssertNil(noCI, "A lightweight tag without CI")
        await XCTAssertThrowsCodeHostError(try await provider.commits(in: repository, ref: .tag("v9.9.9"), cursor: nil), .notFound)
    }

    func testRunningAWorkflowOnATagListsTheRunUnderTheTag() async throws {
        await FakeCIWriteStore.shared.reset()
        let repository = try repository(.github)
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let workflows = try await provider.runnableWorkflows(in: repository, ref: .tag(FakeCodeBrowsingCatalog.releaseTag))
        let build = try XCTUnwrap(workflows.first { $0.inputs.isEmpty })

        let run = try await provider.dispatch(build, ref: .tag(FakeCodeBrowsingCatalog.releaseTag), inputs: [:], in: repository)

        XCTAssertEqual(run?.branch, FakeCodeBrowsingCatalog.releaseTag)
        let tags = try await provider.tagList(in: repository)
        XCTAssertEqual(run?.commitSHA, tags.first { $0.name == FakeCodeBrowsingCatalog.releaseTag }?.commitSHA)
        await FakeCIWriteStore.shared.reset()
    }

    func testYourBranchesAreTheFakeUsers() async throws {
        let repository = try repository(.github)
        let me = FakeCodeHostProvider.user(for: .github)

        let branches = try await FakeCodeHostProvider(host: .github, clock: clock).branches(in: repository)

        let mine = Set(branches.filter { $0.isAuthored(by: me) }.map(\.name))
        XCTAssertTrue(mine.contains(FakeCodeBrowsingCatalog.featureBranch))
        XCTAssertTrue(mine.contains(FakeCodeBrowsingCatalog.deployBranch))
        XCTAssertFalse(mine.contains(FakeCodeBrowsingCatalog.releaseBranch))
    }

    func testTheDefaultBranchHasTwoPagesOfCommits() async throws {
        let repository = try repository(.github)
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let branch = try XCTUnwrap(repository.defaultBranch)

        let first = try await provider.commits(in: repository, branch: branch, cursor: nil)
        let second = try await provider.commits(in: repository, branch: branch, cursor: first.nextCursor)

        XCTAssertEqual(first.items.count, CodeBrowsingPaging.pageSize)
        XCTAssertEqual(second.items.count, FakeCodeBrowsingCatalog.defaultBranchCommitCount - CodeBrowsingPaging.pageSize)
        XCTAssertNil(second.nextCursor)
        XCTAssertEqual(Set((first.items + second.items).map(\.sha)).count, FakeCodeBrowsingCatalog.defaultBranchCommitCount)
        let dates = (first.items + second.items).compactMap(\.date)
        XCTAssertEqual(dates, dates.sorted(by: >), "Newest first")
        await XCTAssertThrowsCodeHostError(try await provider.commits(in: repository, branch: "nope", cursor: nil), .notFound)
    }

    // MARK: - Commit detail and diff

    func testTheRichCommitHasFourFilesWithPatchesOnGitHubAndGitLab() async throws {
        for host in [CodeHostKind.github, .gitlab] {
            let repository = try repository(host)
            let provider = FakeCodeHostProvider(host: host, clock: clock)
            let page = try await provider.commits(in: repository, branch: FakeCodeBrowsingCatalog.featureBranch, cursor: nil)
            let tip = try XCTUnwrap(page.items.first)

            let detail = try await provider.commitDetail(sha: tip.sha, in: repository)

            XCTAssertEqual(detail.commit.title, FakeCodeBrowsingCatalog.richCommitTitle)
            XCTAssertNotNil(detail.body)
            XCTAssertEqual(detail.parentSHAs.count, 1)
            XCTAssertEqual(detail.files.count, 4)
            XCTAssertEqual(detail.files.map(\.kind), [.modified, .modified, .added, .modified])
            XCTAssertTrue(detail.hasLineCounts)
            let diff = try await provider.fileDiff(of: detail.files[0], in: detail, repository: repository)
            XCTAssertEqual(diff.hunks.count, 2)
            XCTAssertEqual(diff.additions, detail.files[0].additions)
            XCTAssertEqual(diff.deletions, detail.files[0].deletions)
            XCTAssertEqual(diff.hunks[0].oldStart, 41)
            let added = try await provider.fileDiff(of: detail.files[2], in: detail, repository: repository)
            XCTAssertEqual(added.hunks.first?.header, "@@ -0,0 +1,13 @@")
        }
    }

    func testAzureDevOpsFilesComeWithoutPatchAndAreDiffedOnDevice() async throws {
        let repository = try repository(.azureDevOps)
        let provider = FakeCodeHostProvider(host: .azureDevOps, clock: clock)
        let commits = try await provider.commits(in: repository, branch: FakeCodeBrowsingCatalog.featureBranch, cursor: nil).items
        let richSHA = try XCTUnwrap(commits.first).sha
        let rich = try await provider.commitDetail(sha: richSHA, in: repository)

        XCTAssertTrue(rich.files.allSatisfy { $0.patch == nil && $0.additions == nil })
        let diff = try await provider.fileDiff(of: rich.files[0], in: rich, repository: repository)
        let github = FakeCodeBrowsingCatalog.viewModelPatch
        XCTAssertEqual(diff.additions, CodeUnifiedDiffParser.lineCounts(github).additions)
        XCTAssertEqual(diff.deletions, CodeUnifiedDiffParser.lineCounts(github).deletions)
        XCTAssertEqual(diff.hunks.first?.lines.first { $0.kind == .removed }?.oldNumber, 43, "Line numbers kept by the filler lines")

        let generic = try await provider.commitDetail(sha: commits[3].sha, in: repository)
        XCTAssertEqual(generic.files.count, 1)
        let genericDiff = try await provider.fileDiff(of: generic.files[0], in: generic, repository: repository)
        XCTAssertEqual(genericDiff.additions, 2)
        XCTAssertEqual(genericDiff.deletions, 1)
    }

    func testEveryCommitOpensWithItsParent() async throws {
        let repository = try repository(.gitlab)
        let provider = FakeCodeHostProvider(host: .gitlab, clock: clock)
        let commits = try await provider.commits(in: repository, branch: FakeCodeBrowsingCatalog.deployBranch, cursor: nil).items

        let detail = try await provider.commitDetail(sha: commits[1].sha, in: repository)

        XCTAssertEqual(detail.parentSHAs, [commits[2].sha])
        XCTAssertEqual(detail.files.first?.kind, .modified)
        await XCTAssertThrowsCodeHostError(try await provider.commitDetail(sha: "unknown", in: repository), .notFound)
    }

    // MARK: - Runs

    func testTheFailedUITestsRunHasTwoFailedJobsOutOfSevenInThreeStages() async throws {
        let repository = try repository(.github)
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let runs = try await provider.pipelineRuns(in: repository, filter: CodeRunFilter(status: .failed), cursor: nil).items
        let failed = try XCTUnwrap(runs.first { $0.id == FakeCodeBrowsingCatalog.failedUITestsRunId(repository) })

        let jobs = try await provider.pipelineJobs(of: failed, in: repository)

        XCTAssertEqual(failed.name, "UI Tests")
        XCTAssertEqual(failed.branch, repository.defaultBranch)
        XCTAssertEqual(jobs.count, 7)
        XCTAssertEqual(jobs.filter { $0.status == .failed }.count, 2)
        let overview = CodePipelineRunOverview(run: failed, jobs: jobs)
        XCTAssertEqual(overview.stages.map(\.name), ["Build", "Test", "Deploy"])
        XCTAssertEqual(overview.stages.map(\.summary), [.succeeded, .failed, .notRun])
        XCTAssertEqual(overview.notRunStages, ["Deploy"])
        let failingJob = try XCTUnwrap(jobs.first { $0.status == .failed })
        let excerpt = try await provider.failingLogExcerpt(of: failingJob, in: repository)
        XCTAssertTrue(excerpt?.contains("TEST FAILED") ?? false)
        let byId = try await provider.pipelineRun(id: failed.id, in: repository)
        XCTAssertEqual(byId?.id, failed.id)
    }

    func testTheRunningBuildRunHasJobsInEveryState() async throws {
        for host in CodeHostKind.allCases {
            let repository = try repository(host)
            let provider = FakeCodeHostProvider(host: host, clock: clock)
            let found = try await provider.pipelineRun(id: FakeCodeBrowsingCatalog.runningBuildRunId(repository), in: repository)
            let run = try XCTUnwrap(found)

            let jobs = try await provider.pipelineJobs(of: run, in: repository)
            let states = Set(jobs.map { $0.displayState(in: run) })

            XCTAssertEqual(states, [.succeeded, .running, .queued, .waiting, .manual], "\(host)")
            XCTAssertEqual(CodePipelineRunOverview(run: run, jobs: jobs).jobsSummary, .finished(2, of: 7), "\(host)")
        }
    }

    func testRunsOfACommit() async throws {
        let repository = try repository(.gitlab)
        let provider = FakeCodeHostProvider(host: .gitlab, clock: clock)
        let all = try await provider.pipelineRuns(in: repository, filter: .all, cursor: nil).items
        let sha = try XCTUnwrap(all.first { $0.id == FakeCodeBrowsingCatalog.failedUITestsRunId(repository) }?.commitSHA)

        let ofCommit = try await provider.pipelineRuns(in: repository, filter: CodeRunFilter(commitSHA: sha), cursor: nil).items

        XCTAssertEqual(ofCommit.count, 2, "the failed UI Tests run and a passing Lint run share the commit")
        XCTAssertTrue(ofCommit.allSatisfy { $0.commitSHA == sha })
    }

    func testRunsFilterAndCarryTheirTrigger() async throws {
        let repository = try repository(.github)
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let me = FakeCodeHostProvider.user(for: .github)

        let all = try await provider.pipelineRuns(in: repository, filter: .all, cursor: nil).items
        let mine = try await provider.pipelineRuns(in: repository, filter: CodeRunFilter(requestedBy: me), cursor: nil).items
        let running = try await provider.pipelineRuns(in: repository, filter: CodeRunFilter(status: .inProgress), cursor: nil).items

        XCTAssertTrue(all.contains { $0.id == FakeCodeBrowsingCatalog.runningBuildRunId(repository) })
        XCTAssertTrue(all.contains { $0.name == FakeCodeBrowsingCatalog.releaseWorkflowName && $0.trigger == .manual })
        XCTAssertTrue(all.contains { $0.id == FakeCodeHostCatalog.runningRunId }, "Today's runs are listed too")
        XCTAssertFalse(mine.isEmpty)
        XCTAssertTrue(mine.allSatisfy { $0.author == me.login })
        XCTAssertLessThan(mine.count, all.count)
        XCTAssertTrue(running.allSatisfy { $0.isLive })
        let starts = all.compactMap(\.startedAt)
        XCTAssertEqual(starts, starts.sorted(by: >))
    }

    func testBrowsingRunsStayOutOfToday() async throws {
        let repository = try repository(.github)

        let recent = try await FakeCodeHostProvider(host: .github, clock: clock).recentPipelineRuns(in: repository, since: clock.date(daysAgo: 30))

        XCTAssertFalse(recent.contains { $0.id == FakeCodeBrowsingCatalog.failedUITestsRunId(repository) })
    }

    // MARK: - One set of runs (phase 6)

    /// Regression: the repository home's card read the catalog's headline
    /// run ("Tests · Failed yesterday" on Ledger Pocket) while the Runs list
    /// showed UI Tests #811 on top. Every repository's latest run is now the
    /// newest run the Runs list shows on that branch.
    func testTheLatestRunIsTheNewestListedRunOfTheBranch() async throws {
        await FakeCIWriteStore.shared.reset()
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let provider = FakeCodeHostProvider(host: host, clock: clock)
            for entry in FakeCodeHostCatalog.repositories(for: host, clock: clock) {
                let repository = entry.repository
                let listed = try await provider.pipelineRuns(in: repository, filter: CodeRunFilter(branch: repository.defaultBranch),
                                                             cursor: nil).items

                let latest = try await provider.latestPipelineRun(in: repository, branch: nil)
                let sameBranch = try await provider.latestPipelineRun(in: repository, branch: repository.defaultBranch)

                XCTAssertEqual(latest?.id, listed.first?.id, repository.fullPath)
                XCTAssertEqual(sameBranch?.id, latest?.id, repository.fullPath)
            }
        }
        let ledger = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock)
            .first { $0.repository.fullPath == "northwind-labs/ledger-pocket" }?.repository)
        let found = try await FakeCodeHostProvider(host: .github, clock: clock).latestPipelineRun(in: ledger, branch: nil)
        let latest = try XCTUnwrap(found)
        XCTAssertEqual(latest.id, FakeCodeBrowsingCatalog.failedUITestsRunId(ledger))
        XCTAssertEqual(latest.name, "UI Tests")
        XCTAssertEqual(latest.runNumber, "811")
    }

    /// Regression: Today's unnumbered runs ("Tests", "CI", "Release") showed
    /// up among the numbered browsing runs, and the catalog's headline run
    /// was listed as an extra run. Every listed run is numbered, Today's are
    /// among them, the headline is not listed on its own.
    func testEveryListedRunIsNumberedAndTodaysRunsAreAmongThem() async throws {
        await FakeCIWriteStore.shared.reset()
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let provider = FakeCodeHostProvider(host: host, clock: clock)
            for entry in FakeCodeHostCatalog.repositories(for: host, clock: clock) {
                let path = entry.repository.fullPath
                let page = try await provider.pipelineRuns(in: entry.repository, filter: .all, cursor: nil)
                XCTAssertNil(page.nextCursor, path)

                XCTAssertTrue(page.items.allSatisfy { $0.runNumber != nil && $0.trigger != nil }, path)
                for run in entry.recentRuns {
                    XCTAssertTrue(page.items.contains { $0.id == run.id }, "\(path): Today's \(run.id)")
                    XCTAssertNotNil(run.runNumber, "\(path): Today's \(run.id) is numbered for Today too")
                }
                if let headline = entry.latestRun, !entry.recentRuns.contains(where: { $0.id == headline.id }) {
                    XCTAssertFalse(page.items.contains { $0.id == headline.id }, "\(path): the headline run isn't listed")
                }
            }
        }
    }

    func testARepositoryWithoutCIHasNoRuns() async throws {
        let entry = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock)
            .first { $0.repository.fullPath == "northwind-labs/design-tokens" })
        let provider = FakeCodeHostProvider(host: .github, clock: clock)

        let runs = try await provider.pipelineRuns(in: entry.repository, filter: .all, cursor: nil).items
        let latest = try await provider.latestPipelineRun(in: entry.repository, branch: nil)

        XCTAssertNil(entry.latestRun, "No CI in the catalog")
        XCTAssertTrue(runs.isEmpty)
        XCTAssertNil(latest)
    }

    /// The repository list's seeded cache shows the same latest run as the
    /// repository home.
    func testTheSeededRepositoryListShowsTheSameLatestRun() async throws {
        await FakeCIWriteStore.shared.reset()
        let cache = try XCTUnwrap(FakeDataSeeder.codeRepositoryCaches(clock: clock, codeHosts: [.github]).first)
        let provider = FakeCodeHostProvider(host: .github, clock: clock)

        for repository in cache.repositories {
            let latest = try await provider.latestPipelineRun(in: repository, branch: nil)
            XCTAssertEqual(cache.summaries[repository.id]?.latestRun?.id, latest?.id, repository.fullPath)
        }
    }

    func testCommitStatusesOfTheBranchTips() async throws {
        let repository = try repository(.github)
        let provider = FakeCodeHostProvider(host: .github, clock: clock)
        let branches = try await provider.branches(in: repository)
        func tip(_ name: String?) -> String? { branches.first { $0.name == name }?.commitSHA }
        let shas = [tip(repository.defaultBranch), tip(FakeCodeBrowsingCatalog.featureBranch), tip(FakeCodeBrowsingCatalog.noCIBranch)].compactMap { $0 }

        let statuses = try await provider.commitStatuses(for: shas, branch: nil, in: repository)

        XCTAssertEqual(statuses[shas[0]], .failed)
        XCTAssertEqual(statuses[shas[1]], .running)
        XCTAssertNil(statuses[shas[2]], "No CI on feature/today-tab")
    }

    // MARK: - CI writes

    func testWorkflowsAndWriteAccessPerHost() async throws {
        for (host, access) in [(CodeHostKind.github, CodeHostWriteAccess.canWrite), (.gitlab, .readOnly), (.azureDevOps, .unknown)] {
            let repository = try repository(host)
            let provider = FakeCodeHostProvider(host: host, clock: clock)

            let workflows = try await provider.runnableWorkflows(in: repository, ref: FakeCodeBrowsingCatalog.deployBranch)
            let writeAccess = await provider.writeAccess(to: repository)

            XCTAssertEqual(writeAccess, access, "\(host)")
            let release = try XCTUnwrap(workflows.first { !$0.inputs.isEmpty })
            let whiteLabel = try XCTUnwrap(release.inputs.first { $0.name == FakeCodeBrowsingCatalog.whiteLabelInput })
            XCTAssertEqual(whiteLabel.kind, .choice)
            XCTAssertEqual(whiteLabel.options, FakeCodeBrowsingCatalog.whiteLabels)
            XCTAssertTrue(whiteLabel.isRequired)
            XCTAssertTrue(release.inputs.contains { $0.kind == .boolean })
        }
    }

    func testFakeWritesFollowTheWriteAccessAndAreKeptForTheSession() async throws {
        await FakeCIWriteStore.shared.reset()
        let github = try repository(.github)
        let githubProvider = FakeCodeHostProvider(host: .github, clock: clock)
        let githubWorkflows = try await githubProvider.runnableWorkflows(in: github, ref: "main")
        let release = try XCTUnwrap(githubWorkflows.first)
        let failedRun = try await githubProvider.pipelineRun(id: FakeCodeBrowsingCatalog.failedUITestsRunId(github), in: github)
        let failed = try XCTUnwrap(failedRun)

        try await githubProvider.restartFailedJobs(of: failed, in: github)
        let restarted = try await githubProvider.pipelineRun(id: failed.id, in: github)
        XCTAssertEqual(restarted?.status, .queued, "The same run, queued again")
        let jobs = try await githubProvider.pipelineJobs(of: try XCTUnwrap(restarted), in: github)
        XCTAssertEqual(jobs.filter { $0.status == .queued }.count, 4, "The 2 failed jobs and the 2 Deploy jobs that didn't run")
        XCTAssertEqual(jobs.filter { $0.status == .succeeded }.count, 3, "The passed jobs stay")
        await XCTAssertThrowsCodeHostError(try await githubProvider.restartAllJobs(of: failed, in: github), .actionRejected)

        let dispatched = try await githubProvider.dispatch(release, ref: FakeCodeBrowsingCatalog.deployBranch,
                                                           inputs: [FakeCodeBrowsingCatalog.whiteLabelInput: "amperia-qa"], in: github)
        XCTAssertEqual(dispatched?.runNumber, "78", "Release TestFlight #77 → #78")
        XCTAssertEqual(dispatched?.status, .queued)
        let runs = try await githubProvider.pipelineRuns(in: github, filter: CodeRunFilter(), cursor: nil)
        XCTAssertEqual(runs.items.first?.id, dispatched?.id, "The new run tops the list")
        await XCTAssertThrowsCodeHostError(try await githubProvider.dispatch(release, ref: "main", inputs: [FakeCodeBrowsingCatalog.whiteLabelInput: "nope"], in: github),
                                           .actionRejected)

        let gitlab = try repository(.gitlab)
        let gitlabProvider = FakeCodeHostProvider(host: .gitlab, clock: clock)
        let gitlabFound = try await gitlabProvider.pipelineRun(id: FakeCodeBrowsingCatalog.runningBuildRunId(gitlab), in: gitlab)
        let gitlabRun = try XCTUnwrap(gitlabFound)
        await XCTAssertThrowsCodeHostError(try await gitlabProvider.cancel(gitlabRun, in: gitlab), .missingScope)

        let azure = try repository(.azureDevOps)
        let azureProvider = FakeCodeHostProvider(host: .azureDevOps, clock: clock)
        let azureLive = try await azureProvider.pipelineRun(id: FakeCodeBrowsingCatalog.runningBuildRunId(azure), in: azure)
        try await azureProvider.cancel(try XCTUnwrap(azureLive), in: azure)
        let cancelled = try await azureProvider.pipelineRun(id: FakeCodeBrowsingCatalog.runningBuildRunId(azure), in: azure)
        XCTAssertEqual(cancelled?.status, .cancelled)
        let azureWorkflows = try await azureProvider.runnableWorkflows(in: azure, ref: "main")
        let pipeline = try XCTUnwrap(azureWorkflows.first)
        let queued = try await azureProvider.dispatch(pipeline, ref: FakeCodeBrowsingCatalog.deployBranch,
                                                      inputs: [FakeCodeBrowsingCatalog.whiteLabelInput: "amperia"], in: azure)
        XCTAssertEqual(queued?.status, .queued)
        XCTAssertEqual(queued?.branch, FakeCodeBrowsingCatalog.deployBranch)
        XCTAssertEqual(queued?.trigger, .manual)
        let azureFailed = try await azureProvider.pipelineRun(id: FakeCodeBrowsingCatalog.failedUITestsRunId(azure), in: azure)
        let newRun = try await azureProvider.restartAllJobs(of: try XCTUnwrap(azureFailed), in: azure)
        XCTAssertNotEqual(newRun?.id, azureFailed?.id, "Azure DevOps restarts all as a new run")
        await FakeCIWriteStore.shared.reset()
    }
}

/// `FakeCIWriteStore`: the phases a restarted run goes through as it's read
/// again (queued → one stage at a time → passed), never faster than
/// `minimumStep`, and a cancel.
final class FakeCIWriteStoreTests: XCTestCase {

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value.addTimeInterval(seconds) } }
    }

    private func job(_ id: String, _ stage: String, _ conclusion: CodePipelineConclusion) -> CodePipelineJob {
        CodePipelineJob(id: id, runId: "r", name: id, stage: stage, state: .completed, conclusion: conclusion, rawStatus: conclusion.rawValue)
    }

    private let run = CodePipelineRun(id: "r", name: "UI Tests", branch: "main", commitSHA: "abc", state: .completed, conclusion: .failed,
                                      rawStatus: "failed", startedAt: nil, finishedAt: nil, webURL: nil)

    func testRestartFailedMovesStageByStageOnlyAsTimePasses() async {
        let clock = Clock()
        let store = FakeCIWriteStore(now: { clock.now })
        let jobs = [job("build", "Build", .succeeded), job("ui", "Test", .failed), job("deploy", "Deploy", .skipped)]
        await store.record(.restartFailed, run: run, jobs: jobs, host: .github, repositoryId: "repo")

        var current = await store.observe(run, host: .github)
        XCTAssertEqual(current.status, .queued)
        var states = await store.jobs(of: run, host: .github, base: jobs).map(\.status)
        XCTAssertEqual(states, [.succeeded, .queued, .queued])

        current = await store.observe(run, host: .github)
        XCTAssertEqual(current.status, .queued, "Reads within minimumStep count once")

        clock.advance(FakeCIWriteStore.minimumStep)
        current = await store.observe(run, host: .github)
        XCTAssertEqual(current.status, .running)
        states = await store.jobs(of: run, host: .github, base: jobs).map(\.status)
        XCTAssertEqual(states, [.succeeded, .running, .queued])
        let waiting = await store.jobs(of: run, host: .github, base: jobs)[2]
        XCTAssertEqual(waiting.hold, .previousStage)

        clock.advance(FakeCIWriteStore.minimumStep)
        _ = await store.observe(run, host: .github)
        states = await store.jobs(of: run, host: .github, base: jobs).map(\.status)
        XCTAssertEqual(states, [.succeeded, .succeeded, .running], "Then Deploy runs")

        clock.advance(FakeCIWriteStore.minimumStep)
        current = await store.observe(run, host: .github)
        XCTAssertEqual(current.status, .succeeded)
        states = await store.jobs(of: run, host: .github, base: jobs).map(\.status)
        XCTAssertEqual(states, [.succeeded, .succeeded, .succeeded])
        let other = await store.observe(run, host: .gitlab)
        XCTAssertEqual(other.status, .failed, "Another host's run of the same id is untouched")
    }

    func testCancelEndsTheRunAtOnce() async {
        let store = FakeCIWriteStore(now: { Date(timeIntervalSince1970: 0) })
        var live = run
        live.state = .running
        live.conclusion = nil
        let jobs = [job("build", "Build", .succeeded),
                    CodePipelineJob(id: "ui", runId: "r", name: "ui", stage: "Test", state: .running, conclusion: nil, rawStatus: "running")]
        await store.record(.cancel, run: live, jobs: jobs, host: .azureDevOps, repositoryId: "repo")

        let current = await store.observe(live, host: .azureDevOps)
        let states = await store.jobs(of: live, host: .azureDevOps, base: jobs).map(\.status)

        XCTAssertEqual(current.status, .cancelled)
        XCTAssertEqual(states, [.succeeded, .cancelled])
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
