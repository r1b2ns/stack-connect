#if DEBUG
import Foundation

/// Code navigation in the fake data mode: answers from
/// `FakeCodeBrowsingCatalog`, never the network. Pages of
/// `CodeBrowsingPaging.pageSize`, the cursor being the offset.
extension FakeCodeHostProvider: CodeHostBrowsing {

    func branches(in repository: CodeRepository) async throws -> [CodeBranch] {
        try entry(repository).browsing.branches
    }

    /// The catalog's tags with this session's (`FakeCodeReleaseWriteStore`).
    func tagList(in repository: CodeRepository) async throws -> [CodeTag] {
        FakeCodeReleaseWriteStore.shared.appliedTags(to: try entry(repository).browsing.tags, in: repository)
    }

    func commits(in repository: CodeRepository, branch: String, cursor: String?) async throws -> CodePage<CodeCommit> {
        try await commits(in: repository, ref: .branch(branch), cursor: cursor)
    }

    /// A tag's commits are the history from its commit on.
    /// A tag created this session reads the history from its commit on.
    func commits(in repository: CodeRepository, ref: CodeRef, cursor: String?) async throws -> CodePage<CodeCommit> {
        let browsing = try entry(repository).browsing
        if let commits = browsing.commits(of: ref) { return Self.page(commits, cursor: cursor) }
        guard ref.isTag, let sha = FakeCodeReleaseWriteStore.shared.tags(in: repository).first(where: { $0.name == ref.name })?.commitSHA,
              let history = browsing.commitsByBranch.values.first(where: { $0.contains { $0.sha == sha } }),
              let start = history.firstIndex(where: { $0.sha == sha }) else { throw CodeHostError.notFound }
        return Self.page(Array(history[start...]), cursor: cursor)
    }

    func commitDetail(sha: String, in repository: CodeRepository) async throws -> CodeCommitDetail {
        let browsing = try entry(repository).browsing
        if let detail = browsing.details[sha] { return detail }
        guard let commit = browsing.commitsBySHA[sha] else { throw CodeHostError.notFound }
        return FakeCodeBrowsingCatalog.genericDetail(commit, parent: browsing.parents[sha], host: host)
    }

    /// A patch is parsed (GitHub, GitLab); Azure DevOps files are diffed on
    /// device from their contents, like the real adapter.
    func fileDiff(of file: CodeFileChange, in commit: CodeCommitDetail, repository: CodeRepository) async throws -> CodeDiff {
        if file.patch != nil || file.isBinary || file.isTooLarge {
            return CodeUnifiedDiffParser.diff(of: file)
        }
        let browsing = try entry(repository).browsing
        var contents = browsing.contents
        if browsing.details[commit.sha] == nil {
            contents.merge(FakeCodeBrowsingCatalog.genericContents(commit)) { first, _ in first }
        }
        let old = contents[FakeCodeBrowsingCatalog.contentKey(sha: commit.sha, path: file.path, side: .old)]
        let new = contents[FakeCodeBrowsingCatalog.contentKey(sha: commit.sha, path: file.path, side: .new)]
        return CodeLineDiff.diff(old: old.map { Data($0.utf8) }, new: new.map { Data($0.utf8) })
    }

    /// The browsing runs with this session's CI writes (`FakeCIWriteStore`):
    /// added runs on top, acted-on runs as they stand now.
    func pipelineRuns(in repository: CodeRepository, filter: CodeRunFilter, cursor: String?) async throws -> CodePage<CodePipelineRun> {
        let base = try entry(repository).browsing.runs
        var runs: [CodePipelineRun] = []
        for run in await addedRuns(in: repository) + base {
            runs.append(await observeWrites(run))
        }
        runs.sort { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
        return Self.page(runs.filter(filter.matches), cursor: cursor)
    }

    func commitStatuses(for shas: [String], branch: String?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus] {
        let runs = try entry(repository).browsing.runs.filter { branch == nil || $0.branch == branch }
        return CodePipelineStatus.perCommit(runs, shas: shas)
    }

    static func page<Item>(_ items: [Item], cursor: String?) -> CodePage<Item> {
        let offset = min(items.count, max(0, cursor.flatMap { Int($0) } ?? 0))
        let end = min(items.count, offset + CodeBrowsingPaging.pageSize)
        return CodePage(items: Array(items[offset..<end]), nextCursor: end < items.count ? String(end) : nil)
    }
}

/// The CI write actions in the fake data mode: GitHub can write, GitLab
/// only reads (every write is `.missingScope`), Azure DevOps can't tell and
/// lets writes through. What they do is kept for the session
/// (`FakeCIWriteStore`): the run moves queued → running → passed as it's
/// read again; restart all on GitLab / Azure DevOps and a dispatch add a
/// new run on top of the list.
extension FakeCodeHostProvider: CodeHostCIWriting {

    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess {
        (try? entry(repository).browsing.writeAccess) ?? .unknown
    }

    func restartFailedJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws {
        try requireWrite(repository)
        let known = await currentWrites(try await requireRun(run, in: repository))
        guard known.state == .completed, known.conclusion == .failed else { throw CodeHostError.actionRejected }
        let jobs = try await pipelineJobs(of: known, in: repository)
        await FakeCIWriteStore.shared.record(.restartFailed, run: known, jobs: jobs, host: host, repositoryId: repository.id)
    }

    func restartAllJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> CodePipelineRun? {
        try requireWrite(repository)
        let known = await currentWrites(try await requireRun(run, in: repository))
        guard known.state == .completed else { throw CodeHostError.actionRejected }
        let jobs = try await pipelineJobs(of: known, in: repository)
        guard host != .github else {
            // GitHub: a new attempt of the same run.
            await FakeCIWriteStore.shared.record(.runAll, run: known, jobs: jobs, host: host, repositoryId: repository.id)
            return nil
        }
        let number = try await nextRunNumber(in: repository)
        let id = "\(repository.externalId)-run-\(number)"
        let fresh = newRun(copying: known, id: id, number: number, in: repository)
        let freshJobs = jobs.map { job in
            CodePipelineJob(id: "\(id)-\(job.id)", runId: id, name: job.name, stage: job.stage, state: job.state,
                            conclusion: job.conclusion, rawStatus: job.rawStatus, startedAt: job.startedAt,
                            finishedAt: job.finishedAt, webURL: fresh.webURL, steps: job.steps)
        }
        await FakeCIWriteStore.shared.record(.runAll, run: fresh, jobs: freshJobs, host: host, repositoryId: repository.id, isNew: true)
        return await currentWrites(fresh)
    }

    func cancel(_ run: CodePipelineRun, in repository: CodeRepository) async throws {
        try requireWrite(repository)
        let known = await currentWrites(try await requireRun(run, in: repository))
        guard known.isLive else { throw CodeHostError.actionRejected }
        let jobs = try await pipelineJobs(of: known, in: repository)
        await FakeCIWriteStore.shared.record(.cancel, run: known, jobs: jobs, host: host, repositoryId: repository.id)
    }

    func runnableWorkflows(in repository: CodeRepository, ref: String) async throws -> [CodeWorkflow] {
        try entry(repository).browsing.workflows
    }

    /// A new run of `workflow` on `ref`, numbered after the workflow's
    /// latest ("Release TestFlight" #77 → #78), returned on every host (the
    /// live GitHub adapter finds it after the dispatch).
    func dispatch(_ workflow: CodeWorkflow, ref: String, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        try await dispatch(workflow, ref: .branch(ref), inputs: inputs, in: repository)
    }

    /// On a branch or a tag (the run is listed under its name).
    func dispatch(_ workflow: CodeWorkflow, ref codeRef: CodeRef, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        let ref = codeRef.name
        try requireWrite(repository)
        let browsing = try entry(repository).browsing
        guard browsing.workflows.contains(where: { $0.id == workflow.id }) else { throw CodeHostError.notFound }
        guard workflow.inputs.allSatisfy({ $0.accepts(inputs[$0.name]) }) else { throw CodeHostError.actionRejected }
        guard let tip = browsing.commits(of: codeRef)?.first else { throw CodeHostError.actionRejected }
        let all = await addedRuns(in: repository) + browsing.runs
        let previous = all.filter { $0.workflowId == workflow.id || $0.name == workflow.name }
        let number = (previous.compactMap { $0.runNumber.flatMap { Int($0) } }.max() ?? 0) + 1
        let id = "\(repository.externalId)-run-\(number)"
        let template = CodePipelineRun(
            id: id, name: workflow.name, branch: ref, commitSHA: tip.sha, state: .queued, conclusion: nil,
            rawStatus: "queued", startedAt: clock.now, finishedAt: nil,
            webURL: FakeCodeBrowsingCatalog.runURL(repository, id: id),
            workflowId: previous.first?.workflowId ?? workflow.id, title: workflow.name,
            author: FakeCodeHostProvider.user(for: host).login, runNumber: String(number), trigger: .manual,
            workflowPath: workflow.path
        )
        let stages = [("Build", "Build"), ("Build", "Unit tests"), ("Deploy", "Archive & upload TestFlight"), ("Deploy", "Notify QA")]
        let jobs = stages.enumerated().map { offset, item in
            CodePipelineJob(id: "\(id)-job-\(offset)", runId: id, name: item.1, stage: item.0, state: .queued, conclusion: nil,
                            rawStatus: "queued", startedAt: nil, finishedAt: nil, webURL: template.webURL,
                            steps: host == .gitlab ? [] : [CodePipelineStep(number: 1, name: "Checkout", state: .queued, conclusion: nil),
                                                           CodePipelineStep(number: 2, name: item.1, state: .queued, conclusion: nil)])
        }
        await FakeCIWriteStore.shared.record(.runAll, run: template, jobs: jobs, host: host, repositoryId: repository.id, isNew: true)
        return await currentWrites(template)
    }

    // MARK: - Session state

    /// The runs this session's actions added to `repository`.
    func addedRuns(in repository: CodeRepository) async -> [CodePipelineRun] {
        await FakeCIWriteStore.shared.addedRuns(host: host, repositoryId: repository.id)
    }

    /// `run` as this session's actions made it, moved one phase on.
    func observeWrites(_ run: CodePipelineRun) async -> CodePipelineRun {
        await FakeCIWriteStore.shared.observe(run, host: host)
    }

    /// `run` as this session's actions made it.
    func currentWrites(_ run: CodePipelineRun) async -> CodePipelineRun {
        await FakeCIWriteStore.shared.current(run, host: host)
    }

    private func requireWrite(_ repository: CodeRepository) throws {
        if try entry(repository).browsing.writeAccess == .readOnly { throw CodeHostError.missingScope }
    }

    private func requireRun(_ run: CodePipelineRun, in repository: CodeRepository) async throws -> CodePipelineRun {
        let browsing = try entry(repository).browsing
        if let known = browsing.runs.first(where: { $0.id == run.id }) { return known }
        if let added = await addedRuns(in: repository).first(where: { $0.id == run.id }) { return added }
        throw CodeHostError.notFound
    }

    private func nextRunNumber(in repository: CodeRepository) async throws -> Int {
        let runs = try entry(repository).browsing.runs + (await addedRuns(in: repository))
        return (runs.compactMap { $0.runNumber.flatMap { Int($0) } }.max() ?? 0) + 1
    }

    private func newRun(copying run: CodePipelineRun, id: String, number: Int, in repository: CodeRepository) -> CodePipelineRun {
        CodePipelineRun(id: id, name: run.name, branch: run.branch, commitSHA: run.commitSHA, state: .queued, conclusion: nil,
                        rawStatus: "queued", startedAt: clock.now, finishedAt: nil,
                        webURL: FakeCodeBrowsingCatalog.runURL(repository, id: id) ?? run.webURL,
                        workflowId: run.workflowId, title: run.title, author: FakeCodeHostProvider.user(for: host).login,
                        runNumber: String(number), trigger: .manual)
    }
}
#endif
