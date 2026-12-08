#if DEBUG
import Foundation

/// Code navigation in the fake data mode: answers from
/// `FakeCodeBrowsingCatalog`, never the network. Pages of
/// `CodeBrowsingPaging.pageSize`, the cursor being the offset.
extension FakeCodeHostProvider: CodeHostBrowsing {

    func branches(in repository: CodeRepository) async throws -> [CodeBranch] {
        try entry(repository).browsing.branches
    }

    func commits(in repository: CodeRepository, branch: String, cursor: String?) async throws -> CodePage<CodeCommit> {
        guard let commits = try entry(repository).browsing.commitsByBranch[branch] else { throw CodeHostError.notFound }
        return Self.page(commits, cursor: cursor)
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

    func pipelineRuns(in repository: CodeRepository, filter: CodeRunFilter, cursor: String?) async throws -> CodePage<CodePipelineRun> {
        Self.page(try entry(repository).browsing.runs.filter(filter.matches), cursor: cursor)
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
/// lets writes through. Nothing is kept: a restarted or dispatched run is
/// returned queued but isn't added to the runs list.
extension FakeCodeHostProvider: CodeHostCIWriting {

    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess {
        (try? entry(repository).browsing.writeAccess) ?? .unknown
    }

    func restartFailedJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws {
        try requireWrite(repository)
        _ = try requireRun(run, in: repository)
    }

    func restartAllJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> CodePipelineRun? {
        try requireWrite(repository)
        let original = try requireRun(run, in: repository)
        guard host != .github else { return nil }
        return queued(copying: original, id: "\(original.id)-retry", trigger: original.trigger)
    }

    func cancel(_ run: CodePipelineRun, in repository: CodeRepository) async throws {
        try requireWrite(repository)
        _ = try requireRun(run, in: repository)
    }

    func runnableWorkflows(in repository: CodeRepository, ref: String) async throws -> [CodeWorkflow] {
        try entry(repository).browsing.workflows
    }

    func dispatch(_ workflow: CodeWorkflow, ref: String, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        try requireWrite(repository)
        guard try entry(repository).browsing.workflows.contains(where: { $0.id == workflow.id }) else { throw CodeHostError.notFound }
        guard workflow.inputs.allSatisfy({ $0.accepts(inputs[$0.name]) }) else { throw CodeHostError.server(statusCode: 422) }
        guard host != .github else { return nil }
        let run = CodePipelineRun(id: "\(repository.externalId)-run-dispatch", name: workflow.name, branch: ref, commitSHA: nil,
                                  state: .queued, conclusion: nil, rawStatus: "queued", startedAt: clock.now, finishedAt: nil,
                                  webURL: nil, workflowId: workflow.id)
        return queued(copying: run, id: run.id, trigger: .manual)
    }

    private func requireWrite(_ repository: CodeRepository) throws {
        if try entry(repository).browsing.writeAccess == .readOnly { throw CodeHostError.missingScope }
    }

    private func requireRun(_ run: CodePipelineRun, in repository: CodeRepository) throws -> CodePipelineRun {
        guard let known = try entry(repository).browsing.runs.first(where: { $0.id == run.id }) else { throw CodeHostError.notFound }
        return known
    }

    private func queued(copying run: CodePipelineRun, id: String, trigger: CodePipelineTrigger?) -> CodePipelineRun {
        CodePipelineRun(id: id, name: run.name, branch: run.branch, commitSHA: run.commitSHA, state: .queued, conclusion: nil,
                        rawStatus: "queued", startedAt: clock.now, finishedAt: nil, webURL: run.webURL,
                        workflowId: run.workflowId, title: run.title, author: FakeCodeHostProvider.user(for: host).login,
                        runNumber: nil, trigger: trigger)
    }
}
#endif
