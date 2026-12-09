#if DEBUG
import XCTest
@testable import StackConnect

/// Pull request reviews in the fake data mode (plan `pull-request-reviews.md`,
/// "Fake data"): the story on each host's Trailhead repository, what the
/// fake provider reads, and the session's reviews, comments and merges
/// (`FakeReviewStore`) with the hosts' write access.
final class FakeCodePullRequestDataTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_800_000_000))

    override func setUp() async throws {
        try await super.setUp()
        await FakeReviewStore.shared.reset()
        await FakeCIWriteStore.shared.reset()
    }

    override func tearDown() async throws {
        await FakeReviewStore.shared.reset()
        await FakeCIWriteStore.shared.reset()
        try await super.tearDown()
    }

    private func trailhead(_ host: CodeHostKind) throws -> FakeCodeHostCatalog.Repository {
        let path: String
        switch host {
        case .github:      path = "northwind-labs/trailhead-ios"
        case .gitlab:      path = "northwind/mobile/trailhead-android"
        case .azureDevOps: path = "northwind/Mobile/Trailhead"
        }
        return try XCTUnwrap(FakeCodeHostCatalog.repositories(for: host, clock: clock).first { $0.repository.fullPath == path })
    }

    private func provider(_ host: CodeHostKind) -> FakeCodeHostProvider {
        FakeCodeHostProvider(host: host, clock: clock)
    }

    // MARK: - Story

    func testTheTagsPullRequestMatchesThePrototype() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let detail = try await sut.pullRequestDetail(number: FakeCodePullRequestCatalog.tagsPullRequest, in: entry.repository, viewer: nil)
        let reviewers = try await sut.reviewers(of: detail, in: entry.repository, viewer: nil)
        let threads = try await sut.conversation(of: detail, in: entry.repository, viewer: nil)
        let files = try await sut.changedFiles(of: detail, in: entry.repository, cursor: nil)
        let checks = try await sut.checks(of: detail, in: entry.repository)

        XCTAssertEqual(detail.title, "feat(code): select tags like branches")
        XCTAssertEqual(detail.author, "ana-lima")
        XCTAssertEqual(detail.sourceBranch, "feature/tags")
        XCTAssertEqual(detail.changedFilesCount, 4)
        XCTAssertEqual(detail.additions, 35)
        XCTAssertEqual(detail.deletions, 3)
        XCTAssertEqual(detail.mergeability, .blocked([.checksFailing, .changesRequested]))
        XCTAssertFalse(detail.isOwnedByTokenUser)
        XCTAssertEqual(reviewers.map(\.verdict), [.pending, .approved, .changesRequested])
        XCTAssertTrue(reviewers[0].isViewer)
        XCTAssertEqual(reviewers.dropFirst().map(\.login), ["diego-s", "marina-k"])
        XCTAssertEqual(files.items.count, 4)
        XCTAssertEqual(files.items.compactMap(\.additions).reduce(0, +), 35)
        XCTAssertEqual(files.items.compactMap(\.deletions).reduce(0, +), 3)
        XCTAssertEqual(checks.count, 2)
        XCTAssertTrue(checks.contains { $0.status == .failed }, "UI Tests failed")

        let thread = try XCTUnwrap(threads.first { $0.kind == .line })
        XCTAssertEqual(thread.position?.path, FakeCodePullRequestCatalog.tagsViewPath)
        XCTAssertEqual(thread.position?.line, FakeCodePullRequestCatalog.tagsThreadLine)
        XCTAssertEqual(thread.comments.map(\.author), ["marina-k", "ana-lima"])

        // The thread's line exists in the file's diff: the line row is "CodeTagRow(tag: tag)".
        let file = try XCTUnwrap(files.items.first { $0.path == FakeCodePullRequestCatalog.tagsViewPath })
        let diff = try await sut.fileDiff(of: file, in: detail, repository: entry.repository)
        let row = try XCTUnwrap(diff.hunks.flatMap(\.lines).first { thread.position?.matches($0, path: file.path) ?? false })
        XCTAssertEqual(row.kind, .added)
        XCTAssertTrue(row.text.contains("CodeTagRow(tag: tag)"))
        XCTAssertEqual(diff.additions, 20)
        XCTAssertEqual(diff.deletions, 1)
    }

    func testEveryTrailheadHasTheReviewStory() async throws {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let entry = try trailhead(host)
            let sut = provider(host)
            var details: [CodePullRequestDetail] = []
            for pull in try await sut.openPullRequests(in: entry.repository) {
                details.append(try await sut.pullRequestDetail(number: pull.number, in: entry.repository, viewer: nil))
            }
            XCTAssertTrue(details.contains { $0.isOwnedByTokenUser && $0.mergeability.canMerge }, "\(host): yours, approved, green")
            XCTAssertTrue(details.contains { !$0.isOwnedByTokenUser && $0.mergeability.canMerge && $0.preferredMergeMethod == .squash },
                          "\(host): approved and green, squash preselected")
            XCTAssertTrue(details.contains { $0.mergeability.blocks.contains(.checksFailing) }, "\(host): a failing check")
            XCTAssertTrue(details.contains { $0.mergeability.blocks == [.conflicts] }, "\(host): conflicts")
            XCTAssertTrue(details.contains { $0.state == .draft }, "\(host): a draft")

            let changes = try XCTUnwrap(details.first { $0.number == FakeCodePullRequestCatalog.changesRequestedPullRequest })
            let threads = try await sut.conversation(of: changes, in: entry.repository, viewer: nil)
            XCTAssertEqual(Set(threads.compactMap { $0.position?.path }).count, 2, "\(host): threads on two files")
            XCTAssertEqual(threads.flatMap(\.comments).count, 6)
        }
    }

    func testTheListAndTheCountsIncludeTheStory() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let pulls = try await sut.openPullRequests(in: entry.repository)
        let count = try await sut.openPullRequestCount(in: entry.repository)

        XCTAssertEqual(pulls.map(\.number), [48, 47, 46, 45, 43, 42, 41], "newest first; GitHub's draft is the catalog's #41")
        XCTAssertEqual(count.count, pulls.count)
        XCTAssertTrue(pulls.allSatisfy { $0.headSHA != nil })
        let me = FakeCodeHostProvider.user(for: .github)
        XCTAssertEqual(pulls.filter { $0.awaitsReview(from: me) }.map(\.number), [48, 46, 42], "To review")
        XCTAssertEqual(pulls.first { $0.number == FakeCodeHostCatalog.commentedPullRequest }?.title, "Bump version to 3.2.0",
                       "Today's pull request is kept")

        let seeded = FakeDataSeeder.codeHostTodaySnapshots(clock: clock, codeHosts: [.github]).flatMap(\.1)
        let snapshot = try XCTUnwrap(seeded.first { $0.repository.fullPath == entry.repository.fullPath })
        XCTAssertEqual(snapshot.pullRequests.map(\.number), pulls.map(\.number), "Today and the repository list agree")
    }

    func testBumpVersionCarriesTodaysCommentsAndItsLiveRun() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let detail = try await sut.pullRequestDetail(number: FakeCodeHostCatalog.commentedPullRequest, in: entry.repository, viewer: nil)
        let threads = try await sut.conversation(of: detail, in: entry.repository, viewer: nil)
        let checks = try await sut.checks(of: detail, in: entry.repository)

        XCTAssertEqual(detail.mergeability, .blocked([.checksPending]))
        XCTAssertEqual(checks.map(\.id), [FakeCodeHostCatalog.runningRunId])
        let line = try XCTUnwrap(threads.first { $0.id == "review.9001" })
        XCTAssertEqual(line.position?.path, "TrailheadWidget/Info.plist")
        XCTAssertEqual(line.position?.line, 22)
    }

    func testAzureFilesAreDiffedOnDevice() async throws {
        let entry = try trailhead(.azureDevOps)
        let sut = provider(.azureDevOps)
        let detail = try await sut.pullRequestDetail(number: FakeCodePullRequestCatalog.tagsPullRequest, in: entry.repository, viewer: nil)
        let files = try await sut.changedFiles(of: detail, in: entry.repository, cursor: nil)
        let file = try XCTUnwrap(files.items.first { $0.path == FakeCodePullRequestCatalog.tagsViewPath })

        XCTAssertNil(file.patch)
        XCTAssertNil(file.additions)
        XCTAssertNotNil(file.changeTrackingId)
        XCTAssertEqual(detail.latestIterationId, 2)
        let diff = try await sut.fileDiff(of: file, in: detail, repository: entry.repository)
        XCTAssertEqual(diff.additions, 20)
        XCTAssertEqual(diff.deletions, 1)
        XCTAssertTrue(diff.hunks.flatMap(\.lines).contains { $0.newNumber == 42 && $0.text.contains("CodeTagRow") })
    }

    /// Regression (phase 2): #48's checks were runs of other commits, so the
    /// checks card's Runs list (scoped to the head) was empty and the list
    /// had no CI dots. Every story pull request's checks now run on its own
    /// head.
    func testChecksRunOnThePullRequestsHead() async throws {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let entry = try trailhead(host)
            let sut = provider(host)
            let pulls = try await sut.openPullRequests(in: entry.repository)

            for number in [48, 47, 46] {
                let detail = try await sut.pullRequestDetail(number: number, in: entry.repository, viewer: nil)
                let head = try XCTUnwrap(detail.headSHA)
                let checks = try await sut.checks(of: detail, in: entry.repository)
                XCTAssertFalse(checks.isEmpty, "\(host) #\(number)")
                XCTAssertTrue(checks.allSatisfy { $0.commitSHA == head }, "\(host) #\(number): runs of its head")
                let scoped = try await sut.pipelineRuns(in: entry.repository, filter: CodeRunFilter(commitSHA: head), cursor: nil).items
                XCTAssertEqual(Set(scoped.map(\.id)), Set(checks.map(\.id)), "\(host) #\(number): the Runs list of the checks card")
                XCTAssertEqual(pulls.first { $0.number == number }?.headSHA, head, "\(host) #\(number): the list row's head")
            }

            let tags = try await sut.pullRequestDetail(number: 48, in: entry.repository, viewer: nil)
            let checks = try await sut.checks(of: tags, in: entry.repository)
            XCTAssertEqual(Set(checks.map { "\($0.name ?? "") \($0.status)" }), ["UI Tests failed", "Lint succeeded"], "\(host)")
            let failed = try XCTUnwrap(checks.first { $0.status == .failed })
            let jobs = try await sut.pipelineJobs(of: failed, in: entry.repository)
            XCTAssertEqual(jobs.filter { $0.status == .failed }.count, 2, "\(host): the run detail shows the failing jobs")
            let failedJob = try XCTUnwrap(jobs.first { $0.status == .failed })
            let excerpt = try await sut.failingLogExcerpt(of: failedJob, in: entry.repository)
            XCTAssertNotNil(excerpt, "\(host): and their log")

            let heads = pulls.compactMap(\.headSHA)
            let statuses = try await sut.commitStatuses(for: heads, branch: nil, in: entry.repository)
            func status(_ number: Int) -> CodePipelineStatus? {
                pulls.first { $0.number == number }?.headSHA.flatMap { statuses[$0] }
            }
            XCTAssertEqual(status(48), .failed, "\(host): the list's CI dots")
            XCTAssertEqual(status(47), .succeeded, "\(host)")
            XCTAssertEqual(status(46), .running, "\(host): feature/projects' running Build & Test")
            XCTAssertNil(status(45), "\(host): no CI on the conflicting one")
        }
    }

    func testPullRequestRunsStayOffTheBranchesAndToday() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let defaultBranch = entry.repository.defaultBranch ?? "main"
        let detail = try await sut.pullRequestDetail(number: 48, in: entry.repository, viewer: nil)

        let checks = try await sut.checks(of: detail, in: entry.repository)
        let latest = try await sut.latestPipelineRun(in: entry.repository, branch: defaultBranch)
        let recent = try await sut.recentPipelineRuns(in: entry.repository, since: clock.date(daysAgo: 30))

        XCTAssertTrue(checks.allSatisfy { $0.branch == detail.sourceBranch && $0.trigger == .pullRequest })
        XCTAssertFalse(checks.contains { $0.id == latest?.id }, "The home's run card is unchanged")
        XCTAssertFalse(recent.contains { run in checks.contains { $0.id == run.id } }, "Today's runs are unchanged")
    }

    func testReviewSummariesForTheList() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let pulls = try await sut.openPullRequests(in: entry.repository)
        let summaries = await sut.reviewSummaries(for: pulls, in: entry.repository, viewer: nil)

        XCTAssertEqual(summaries[48]?.state, .reviewPending)
        XCTAssertEqual(summaries[47]?.state, .approved(1))
        XCTAssertEqual(summaries[45]?.state, .conflicts)
        XCTAssertEqual(summaries[43]?.state, .approved(2))
    }

    // MARK: - Session writes

    func testApprovingChangesYourVerdictAndAddsTheReview() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let detail = try await sut.pullRequestDetail(number: 48, in: entry.repository, viewer: nil)
        let comment = CodeReviewDraftComment(position: CodeReviewLinePosition(path: FakeCodePullRequestCatalog.tagsViewPath, oldLine: nil,
                                                                               newLine: 43, side: .new), body: "lineLimit(1)?")

        try await sut.submitReview(CodeReviewSubmission(verdict: .approve, summary: "Ship it", comments: [comment]), on: detail, in: entry.repository)

        let reviewers = try await sut.reviewers(of: detail, in: entry.repository, viewer: nil)
        let threads = try await sut.conversation(of: detail, in: entry.repository, viewer: nil)
        XCTAssertEqual(reviewers.first { $0.isViewer }?.verdict, .approved)
        XCTAssertTrue(threads.contains { $0.kind == .line && $0.position?.newLine == 43 && $0.root?.isViewer == true })
        XCTAssertEqual(threads.last?.root?.verdict, .approved)
        XCTAssertEqual(threads.last?.root?.body, "Ship it")
        let after = try await sut.pullRequestDetail(number: 48, in: entry.repository, viewer: nil)
        XCTAssertEqual(after.mergeability, .blocked([.checksFailing, .changesRequested]), "marina-k still asks for changes")
    }

    func testRequestingChangesHoldsAnApprovedPullRequest() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let detail = try await sut.pullRequestDetail(number: 43, in: entry.repository, viewer: nil)
        XCTAssertTrue(detail.mergeability.canMerge)

        try await sut.submitReview(CodeReviewSubmission(verdict: .requestChanges, summary: "Wait"), on: detail, in: entry.repository)

        let after = try await sut.pullRequestDetail(number: 43, in: entry.repository, viewer: nil)
        XCTAssertEqual(after.mergeability, .blocked([.changesRequested]))
    }

    func testYourOwnPullRequestTakesCommentsOnly() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let own = try await sut.pullRequestDetail(number: FakeCodePullRequestCatalog.ownApprovedPullRequest, in: entry.repository, viewer: nil)
        XCTAssertTrue(own.isOwnedByTokenUser)

        do {
            try await sut.submitReview(CodeReviewSubmission(verdict: .approve), on: own, in: entry.repository)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? CodePullRequestWriteError, .ownPullRequest)
        }
        try await sut.submitReview(CodeReviewSubmission(verdict: .comment, summary: "Rebased"), on: own, in: entry.repository)
    }

    func testCommentsAndReplies() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let detail = try await sut.pullRequestDetail(number: 48, in: entry.repository, viewer: nil)
        let threads = try await sut.conversation(of: detail, in: entry.repository, viewer: nil)
        let line = try XCTUnwrap(threads.first { $0.kind == .line })

        let reply = try await sut.reply("Thanks", to: line, on: detail, in: entry.repository)
        let single = try await sut.addComment("Nit", at: CodeReviewLinePosition(path: "a.swift", oldLine: nil, newLine: 1, side: .new),
                                              on: detail, in: entry.repository)
        let general = try await sut.postGeneralComment("Hi", on: detail, in: entry.repository)

        let after = try await sut.conversation(of: detail, in: entry.repository, viewer: nil)
        XCTAssertEqual(after.first { $0.id == line.id }?.comments.last?.id, reply.id)
        XCTAssertTrue(after.contains { $0.id == single.id && $0.kind == .line })
        XCTAssertTrue(after.contains { $0.root?.id == general.id && $0.kind == .general })
        XCTAssertEqual(after.count, threads.count + 2)
    }

    func testMergingRemovesThePullRequestFromTheOpenList() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let detail = try await sut.pullRequestDetail(number: 43, in: entry.repository, viewer: nil)

        try await sut.merge(detail, options: CodeMergeOptions(method: .squash, deleteSourceBranch: true, expectedHeadSHA: detail.headSHA),
                            in: entry.repository)

        let merged = try await sut.pullRequestDetail(number: 43, in: entry.repository, viewer: nil)
        let pulls = try await sut.openPullRequests(in: entry.repository)
        let count = try await sut.openPullRequestCount(in: entry.repository)
        XCTAssertEqual(merged.state, .merged)
        XCTAssertEqual(merged.mergeability, .blocked([.notOpen]))
        XCTAssertFalse(pulls.contains { $0.number == 43 })
        XCTAssertEqual(count.count, pulls.count)
    }

    /// Every Trailhead carries the same story (#48 blocked, #47 green…), so
    /// the hosts look alike at first; what one host's session does stays on
    /// that host and repository.
    func testAReviewOrAMergeStaysOnItsHostAndRepository() async throws {
        let github = try trailhead(.github)
        let azure = try trailhead(.azureDevOps)
        let gitlab = try trailhead(.gitlab)
        let githubProvider = provider(.github)
        let azureProvider = provider(.azureDevOps)
        let gitlabProvider = provider(.gitlab)
        let reviewed = try await githubProvider.pullRequestDetail(number: 46, in: github.repository, viewer: nil)
        let merged = try await githubProvider.pullRequestDetail(number: 47, in: github.repository, viewer: nil)

        try await githubProvider.submitReview(CodeReviewSubmission(verdict: .approve, summary: "Ship it"), on: reviewed, in: github.repository)
        try await githubProvider.merge(merged, options: CodeMergeOptions(method: .squash, deleteSourceBranch: false,
                                                                          expectedHeadSHA: merged.headSHA), in: github.repository)

        let githubReviewers = try await githubProvider.reviewers(of: reviewed, in: github.repository, viewer: nil)
        XCTAssertEqual(githubReviewers.first { $0.isViewer }?.verdict, .approved)
        for (provider, entry) in [(azureProvider, azure), (gitlabProvider, gitlab)] {
            let other46 = try await provider.pullRequestDetail(number: 46, in: entry.repository, viewer: nil)
            let reviewers = try await provider.reviewers(of: other46, in: entry.repository, viewer: nil)
            let threads = try await provider.conversation(of: other46, in: entry.repository, viewer: nil)
            let other47 = try await provider.pullRequestDetail(number: 47, in: entry.repository, viewer: nil)
            let open = try await provider.openPullRequests(in: entry.repository)
            XCTAssertNotEqual(reviewers.first { $0.isViewer }?.verdict, .approved, "\(entry.repository.host)")
            XCTAssertFalse(threads.contains { $0.root?.body == "Ship it" }, "\(entry.repository.host)")
            XCTAssertEqual(other47.state, .open, "\(entry.repository.host)")
            XCTAssertTrue(open.contains { $0.number == 47 }, "\(entry.repository.host)")
        }
        let githubOpen = try await githubProvider.openPullRequests(in: github.repository)
        XCTAssertFalse(githubOpen.contains { $0.number == 47 })
    }

    func testMergeRefusals() async throws {
        let entry = try trailhead(.github)
        let sut = provider(.github)
        let blocked = try await sut.pullRequestDetail(number: 48, in: entry.repository, viewer: nil)
        let green = try await sut.pullRequestDetail(number: 43, in: entry.repository, viewer: nil)
        func merge(_ detail: CodePullRequestDetail, _ options: CodeMergeOptions) async -> Error? {
            do {
                try await sut.merge(detail, options: options, in: entry.repository)
                return nil
            } catch {
                return error
            }
        }

        let isBlocked = await merge(blocked, CodeMergeOptions(method: .squash, deleteSourceBranch: false, expectedHeadSHA: blocked.headSHA))
        let moved = await merge(green, CodeMergeOptions(method: .squash, deleteSourceBranch: false, expectedHeadSHA: "old"))
        let method = await merge(green, CodeMergeOptions(method: .fastForward, deleteSourceBranch: false, expectedHeadSHA: nil))

        if case .actionRejected? = isBlocked as? CodePullRequestWriteError {} else { XCTFail("blocked: \(String(describing: isBlocked))") }
        XCTAssertEqual(moved as? CodePullRequestWriteError, .headChanged)
        if case .actionRejected? = method as? CodePullRequestWriteError {} else { XCTFail("method: \(String(describing: method))") }
    }

    func testGitLabOnlyReadsAndAzureLetsWritesThrough() async throws {
        let gitlab = try trailhead(.gitlab)
        let gitlabProvider = provider(.gitlab)
        let gitlabDetail = try await gitlabProvider.pullRequestDetail(number: 48, in: gitlab.repository, viewer: nil)
        do {
            try await gitlabProvider.submitReview(CodeReviewSubmission(verdict: .approve), on: gitlabDetail, in: gitlab.repository)
            XCTFail("GitLab's fake token only reads")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
        let gitlabAccess = await gitlabProvider.writeAccess(to: gitlab.repository)
        XCTAssertEqual(gitlabAccess, .readOnly)

        let azure = try trailhead(.azureDevOps)
        let azureProvider = provider(.azureDevOps)
        let azureDetail = try await azureProvider.pullRequestDetail(number: 48, in: azure.repository, viewer: nil)
        try await azureProvider.submitReview(CodeReviewSubmission(verdict: .requestChanges, summary: "Page it"), on: azureDetail, in: azure.repository)
        let reviewers = try await azureProvider.reviewers(of: azureDetail, in: azure.repository, viewer: nil)
        XCTAssertEqual(reviewers.first { $0.isViewer }?.verdict, .changesRequested)
        let azureAccess = await azureProvider.writeAccess(to: azure.repository)
        XCTAssertEqual(azureAccess, .unknown)
    }

    func testOtherRepositoriesGetAPlainDetail() async throws {
        let ledger = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock)
            .first { $0.repository.fullPath == "northwind-labs/ledger-pocket" })
        let sut = provider(.github)
        let pull = try XCTUnwrap(ledger.pullRequests.first)

        let detail = try await sut.pullRequestDetail(number: pull.number, in: ledger.repository, viewer: nil)
        let threads = try await sut.conversation(of: detail, in: ledger.repository, viewer: nil)

        XCTAssertEqual(detail.title, pull.title)
        XCTAssertTrue(detail.mergeability.isUnknown)
        XCTAssertEqual(threads.map(\.id), ["issue.9101"], "Today's comment")
        do {
            _ = try await sut.pullRequestDetail(number: 999, in: ledger.repository, viewer: nil)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .notFound)
        }
    }

    func testTheFakeFactoryServesAReaderAndAWriter() {
        let factory = FakeCodeHostProviderFactory(clock: clock)
        let credentials = CodeHostCredentials(host: .github, token: FakeCodeHostCatalog.placeholderToken, instanceURL: nil, organization: nil)
        XCTAssertNotNil(factory.makePullRequestReader(credentials: credentials))
        XCTAssertNotNil(factory.makePullRequestWriter(credentials: credentials))
    }
}
#endif
