#if DEBUG
import Foundation

/// Pull request reviews in the fake data mode: answers from
/// `FakeCodePullRequestCatalog`, never the network, with this session's
/// reviews, comments and merges (`FakeReviewStore`) on top. Writes follow the
/// browsing write access: GitHub can write, GitLab only reads (every write is
/// `.missingScope`), Azure DevOps can't tell and lets them through.
extension FakeCodeHostProvider: CodePullRequestReading, CodePullRequestWriting {

    // MARK: - Reading

    func pullRequestDetail(number: Int, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> CodePullRequestDetail {
        let review = try pullRequest(number, in: repository)
        return await current(review.detail, reviewers: review.reviewers, in: repository)
    }

    func changedFiles(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeFileChange> {
        Self.page(try self.pullRequest(pullRequest.number, in: repository).files, cursor: cursor)
    }

    /// A patch is parsed (GitHub, GitLab); Azure DevOps files are diffed on
    /// device from their contents, like the real adapter.
    func fileDiff(of file: CodeFileChange, in pullRequest: CodePullRequestDetail, repository: CodeRepository) async throws -> CodeDiff {
        if file.patch != nil || file.isBinary || file.isTooLarge {
            return CodeUnifiedDiffParser.diff(of: file)
        }
        let review = try self.pullRequest(pullRequest.number, in: repository)
        let head = review.detail.headSHA ?? ""
        let old = review.contents[FakeCodeBrowsingCatalog.contentKey(sha: head, path: file.path, side: .old)]
        let new = review.contents[FakeCodeBrowsingCatalog.contentKey(sha: head, path: file.path, side: .new)]
        return CodeLineDiff.diff(old: old.map { Data($0.utf8) }, new: new.map { Data($0.utf8) })
    }

    func reviewers(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodePullRequestReviewer] {
        let review = try self.pullRequest(pullRequest.number, in: repository)
        return await currentReviewers(review.reviewers, key: key(pullRequest.number, repository))
    }

    func conversation(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodeReviewThread] {
        let review = try self.pullRequest(pullRequest.number, in: repository)
        return await FakeReviewStore.shared.threads(review.threads, key: key(pullRequest.number, repository))
    }

    /// The pull request's runs as this session's CI writes left them.
    func checks(of pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> [CodePipelineRun] {
        let review = try self.pullRequest(pullRequest.number, in: repository)
        let runs = try entry(repository).browsing.runs
        var checks: [CodePipelineRun] = []
        for id in review.checkRunIds {
            if let run = runs.first(where: { $0.id == id }) { checks.append(await currentWrites(run)) }
        }
        return checks
    }

    func reviewSummaries(for pullRequests: [CodePullRequest], in repository: CodeRepository,
                         viewer: CodeHostUser?) async -> [Int: CodePullRequestReviewSummary] {
        guard let reviews = try? entry(repository).reviews else { return [:] }
        var result: [Int: CodePullRequestReviewSummary] = [:]
        for pull in pullRequests {
            guard let review = reviews[pull.number] else { continue }
            let reviewers = await currentReviewers(review.reviewers, key: key(pull.number, repository))
            result[pull.number] = .from(reviewers, hasConflicts: review.detail.mergeability.blocks.contains(.conflicts))
        }
        return result
    }

    // MARK: - Writing

    func submitReview(_ submission: CodeReviewSubmission, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws {
        try requireReviewWrite(repository)
        let detail = try await pullRequestDetail(number: pullRequest.number, in: repository, viewer: nil)
        if submission.verdict.needsAnotherAuthor && detail.isOwnedByTokenUser { throw CodePullRequestWriteError.ownPullRequest }
        guard detail.state.isOpen else { throw CodePullRequestWriteError.actionRejected(hostMessage: "This pull request is closed.") }
        guard !submission.isEmpty else { throw CodePullRequestWriteError.actionRejected(hostMessage: "The review is empty.") }
        await FakeReviewStore.shared.recordReview(submission, key: key(pullRequest.number, repository), viewer: Self.user(for: host))
    }

    func addComment(_ body: String, at position: CodeReviewLinePosition, on pullRequest: CodePullRequestDetail,
                    in repository: CodeRepository) async throws -> CodeReviewThread {
        try requireReviewWrite(repository)
        _ = try self.pullRequest(pullRequest.number, in: repository)
        return await FakeReviewStore.shared.addThread(body, position: position, key: key(pullRequest.number, repository), viewer: Self.user(for: host))
    }

    func reply(_ body: String, to thread: CodeReviewThread, on pullRequest: CodePullRequestDetail,
               in repository: CodeRepository) async throws -> CodeReviewComment {
        try requireReviewWrite(repository)
        _ = try self.pullRequest(pullRequest.number, in: repository)
        let key = key(pullRequest.number, repository)
        guard thread.canReply else {
            return await FakeReviewStore.shared.addThread(body, position: nil, key: key, viewer: Self.user(for: host)).comments[0]
        }
        return await FakeReviewStore.shared.addReply(body, to: thread.id, key: key, viewer: Self.user(for: host))
    }

    func postGeneralComment(_ body: String, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> CodeReviewComment {
        try requireReviewWrite(repository)
        _ = try self.pullRequest(pullRequest.number, in: repository)
        return await FakeReviewStore.shared.addThread(body, position: nil, key: key(pullRequest.number, repository),
                                                      viewer: Self.user(for: host)).comments[0]
    }

    /// Refused like a host: a known block (unless bypassed where the host
    /// offers it), a method the repository doesn't allow, a head that
    /// moved. Else merged for the session.
    func merge(_ pullRequest: CodePullRequestDetail, options: CodeMergeOptions, in repository: CodeRepository) async throws {
        try requireReviewWrite(repository)
        let detail = try await pullRequestDetail(number: pullRequest.number, in: repository, viewer: nil)
        if let expected = options.expectedHeadSHA, expected != detail.headSHA { throw CodePullRequestWriteError.headChanged }
        guard detail.allowedMergeMethods.contains(options.method) else {
            throw CodePullRequestWriteError.actionRejected(hostMessage: "This merge method isn't allowed in this repository.")
        }
        if options.bypassRules {
            guard detail.offersMergeBypass(on: host) else {
                throw CodePullRequestWriteError.actionRejected(hostMessage: "You can't bypass the rules of this branch.")
            }
            if host == .azureDevOps && options.trimmedBypassReason == nil {
                throw CodePullRequestWriteError.actionRejected(hostMessage: "A reason is required to bypass policies.")
            }
        } else if detail.mergeability.isBlocked {
            throw CodePullRequestWriteError.actionRejected(hostMessage: "This pull request can't be merged yet.")
        }
        await FakeReviewStore.shared.recordMerge(options, key: key(pullRequest.number, repository))
    }

    // MARK: - Session state

    /// The open pull requests of `repository`: the catalog's, without the
    /// ones merged this session.
    func openPulls(in repository: CodeRepository) async throws -> [CodePullRequest] {
        let pulls = try entry(repository).pullRequests
        let merged = await FakeReviewStore.shared.mergedNumbers(host: host, repositoryId: repository.id)
        return pulls.filter { !merged.contains($0.number) }
    }

    private func key(_ number: Int, _ repository: CodeRepository) -> FakeReviewStore.Key {
        FakeReviewStore.Key(host: host, repositoryId: repository.id, number: number)
    }

    private func pullRequest(_ number: Int, in repository: CodeRepository) throws -> FakeCodePullRequestCatalog.PullRequest {
        guard let review = try entry(repository).reviews[number] else { throw CodeHostError.notFound }
        return review
    }

    private func requireReviewWrite(_ repository: CodeRepository) throws {
        if try entry(repository).browsing.writeAccess == .readOnly { throw CodeHostError.missingScope }
    }

    /// `reviewers` with your verdict of this session.
    private func currentReviewers(_ reviewers: [CodePullRequestReviewer], key: FakeReviewStore.Key) async -> [CodePullRequestReviewer] {
        guard let verdict = await FakeReviewStore.shared.verdict(of: key) else { return reviewers }
        var result = reviewers
        if let index = result.firstIndex(where: \.isViewer) {
            result[index].verdict = verdict
        } else {
            let me = Self.user(for: host)
            result.insert(CodePullRequestReviewer(id: me.id ?? me.login, login: me.login, displayName: me.displayName,
                                                  verdict: verdict, isViewer: true), at: 0)
        }
        return result
    }

    /// `detail` as this session left it: merged, or its blocks after your
    /// verdict (an approval lifts "approvals missing", a change request
    /// holds the merge) and the checks' current state.
    private func current(_ detail: CodePullRequestDetail, reviewers: [CodePullRequestReviewer],
                         in repository: CodeRepository) async -> CodePullRequestDetail {
        var detail = detail
        let key = key(detail.number, repository)
        if await FakeReviewStore.shared.isMerged(key) {
            detail.state = .merged
            detail.mergeability = .blocked([.notOpen])
            return detail
        }
        guard detail.state.isOpen else { return detail }
        var blocks = detail.mergeability.blocks
        let current = await currentReviewers(reviewers, key: key)
        if !current.contains(where: { $0.verdict.isBlocking }) {
            blocks.removeAll { $0 == .changesRequested }
        } else if !blocks.contains(.changesRequested), await FakeReviewStore.shared.verdict(of: key) == .changesRequested {
            blocks.append(.changesRequested)
        }
        if current.contains(where: { $0.isViewer && $0.verdict.isApproval }) {
            blocks.removeAll { if case .approvalsMissing = $0 { return true } else { return false } }
        }
        if blocks.contains(.checksFailing), let checks = try? await checks(of: detail, in: repository),
           !checks.contains(where: { $0.status == .failed }) {
            blocks.removeAll { $0 == .checksFailing }
            if checks.contains(where: \.isLive) && !blocks.contains(.checksPending) { blocks.append(.checksPending) }
        }
        if !detail.mergeability.isUnknown {
            detail.mergeability = blocks.isEmpty ? .mergeable : .blocked(blocks)
        }
        return detail
    }
}
#endif
