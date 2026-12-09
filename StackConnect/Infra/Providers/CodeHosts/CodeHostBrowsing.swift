import Foundation

/// Browsing a repository of a code host account (plan `code-navigation.md`):
/// branches, the commits of a branch, a commit's detail with its changed
/// files, one file's diff and the CI runs list. Read only, like
/// `CodeHostProviding`, which it sits beside (the three adapters conform to
/// both). Loaded on demand by the code navigation screens; never part of the
/// sync, never stored.
///
/// Every method throws `CodeHostError`.
protocol CodeHostBrowsing: Sendable {
    var host: CodeHostKind { get }

    /// Every branch (capped at a few pages), the default branch first, then
    /// by tip commit date. GitHub's list has no commit dates: the tip commit
    /// of the first `branchDetailLimit` branches (default and protected
    /// first) is read; the others come without author and date.
    func branches(in repository: CodeRepository) async throws -> [CodeBranch]

    /// The tags for the Tags screen (capped at a few pages), newest first
    /// when the host dates them, else highest version first
    /// (`CodeTag.sorted`), with what the host says cheaply of each: the
    /// tagged commit (GitHub and Azure DevOps read the tip commit of the
    /// first `CodeHostBrowsingLimits.tagDetails` tags), an annotated tag's
    /// message (GitLab), whether a release is attached (GitHub, GitLab).
    /// Richer than the sync's `CodeHostProviding.tags(in:)`, which stays one
    /// light listing.
    func tagList(in repository: CodeRepository) async throws -> [CodeTag]

    /// One page of `branch`'s commits, newest first. `cursor` is the
    /// previous page's `nextCursor` (`nil` for the first page).
    func commits(in repository: CodeRepository, branch: String, cursor: String?) async throws -> CodePage<CodeCommit>

    /// One page of `ref`'s commits (a branch or a tag), newest first. The
    /// default reads the branch call with the ref's name (GitHub `sha=` and
    /// GitLab `ref_name=` take a tag name); Azure DevOps says which it is.
    func commits(in repository: CodeRepository, ref: CodeRef, cursor: String?) async throws -> CodePage<CodeCommit>

    /// The commit `sha` with its full message, parents and changed files
    /// (GitHub and GitLab with each file's patch).
    func commitDetail(sha: String, in repository: CodeRepository) async throws -> CodeCommitDetail

    /// The diff of one file of `commit`: parsed from its patch (GitHub,
    /// GitLab), or computed on device from the file's contents before and
    /// after the commit (Azure DevOps), capped in size (`CodeLineDiff`).
    func fileDiff(of file: CodeFileChange, in commit: CodeCommitDetail, repository: CodeRepository) async throws -> CodeDiff

    /// One page of CI runs, newest first, narrowed by `filter`.
    func pipelineRuns(in repository: CodeRepository, filter: CodeRunFilter, cursor: String?) async throws -> CodePage<CodePipelineRun>

    /// The combined CI status of each commit of `shas` (a page of commits),
    /// keyed by SHA; commits without runs are left out. Best effort, from
    /// one listing of `branch`'s runs (per commit, capped, without a
    /// branch).
    func commitStatuses(for shas: [String], branch: String?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus]

    /// `commitStatuses(for:branch:in:)` from the runs of `ref` (a branch or
    /// a tag). The default passes the ref's name as the branch.
    func commitStatuses(for shas: [String], ref: CodeRef?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus]
}

extension CodeHostBrowsing {

    func commits(in repository: CodeRepository, ref: CodeRef, cursor: String?) async throws -> CodePage<CodeCommit> {
        try await commits(in: repository, branch: ref.name, cursor: cursor)
    }

    func commitStatuses(for shas: [String], ref: CodeRef?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus] {
        try await commitStatuses(for: shas, branch: ref?.name, in: repository)
    }
}

/// The CI write actions (plan `code-navigation.md`, phase 5): restart the
/// failed jobs or the whole run, cancel, run a workflow / pipeline by hand.
/// The app never writes anything else to a host. Only reachable with the
/// `codeHostCIWrites` flag (`FeatureFlags.allowsCodeHostCIWrites`).
///
/// The three live adapters (`*+CIWriting.swift`) and the fake data mode
/// (`FakeCodeHostProvider`, kept in memory by `FakeCIWriteStore`) conform.
///
/// Every throwing method throws `CodeHostError`; a 403 is `.missingScope`
/// (the "This token only reads" sheet).
protocol CodeHostCIWriting: Sendable {
    var host: CodeHostKind { get }

    /// Whether the token may write CI, when the host can tell up front
    /// (GitHub classic tokens' `X-OAuth-Scopes` and the user's push access,
    /// GitLab `/personal_access_tokens/self`); else `.unknown`. Never throws.
    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess

    /// Runs the failed jobs of `run` again (GitHub `rerun-failed-jobs`,
    /// GitLab `retry`, Azure DevOps retry of each failed stage).
    func restartFailedJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws

    /// Runs all of `run` again. GitHub re-runs the same run (`nil`); GitLab
    /// and Azure DevOps start a new run on the same branch and return it.
    func restartAllJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> CodePipelineRun?

    func cancel(_ run: CodePipelineRun, in repository: CodeRepository) async throws

    /// The workflows / pipelines that can be run by hand on `ref`, with
    /// their inputs (GitHub: only those with `workflow_dispatch`).
    func runnableWorkflows(in repository: CodeRepository, ref: String) async throws -> [CodeWorkflow]

    /// Runs `workflow` on `ref` with `inputs` (by input name; GitLab and
    /// Azure DevOps send them as variables). GitLab and Azure DevOps return
    /// the run; GitHub returns it when it answers with its id or the run
    /// shows up shortly after, else `nil`.
    func dispatch(_ workflow: CodeWorkflow, ref: String, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun?

    /// `runnableWorkflows(in:ref:)` on a branch or a tag. The default passes
    /// the ref's name (GitHub and GitLab take a tag name as the ref); Azure
    /// DevOps needs `refs/tags/`.
    func runnableWorkflows(in repository: CodeRepository, ref: CodeRef) async throws -> [CodeWorkflow]

    /// `dispatch(_:ref:inputs:in:)` on a branch or a tag (same default).
    func dispatch(_ workflow: CodeWorkflow, ref: CodeRef, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun?
}

extension CodeHostCIWriting {

    func runnableWorkflows(in repository: CodeRepository, ref: CodeRef) async throws -> [CodeWorkflow] {
        try await runnableWorkflows(in: repository, ref: ref.name)
    }

    func dispatch(_ workflow: CodeWorkflow, ref: CodeRef, inputs: [String: String], in repository: CodeRepository) async throws -> CodePipelineRun? {
        try await dispatch(workflow, ref: ref.name, inputs: inputs, in: repository)
    }
}

/// The caps every browsing adapter shares.
enum CodeHostBrowsingLimits {
    /// Pages of 100 branches read at most.
    static let branchPages = 5
    /// GitHub: branches whose tip commit (author, date) is read.
    static let branchDetails = 20
    /// Pages of 100 tags read at most (Tags screen).
    static let tagPages = 3
    /// GitHub, Azure DevOps: tags whose commit (title, author, date) is
    /// read, the highest versions first.
    static let tagDetails = 20
    /// Commits whose CI status is looked up one by one when there's no
    /// branch to list the runs of.
    static let commitStatusLookups = 10
    /// GitLab: pages of 100 changed files read at most.
    static let diffFilePages = 5
    /// Azure DevOps: changed files read at most.
    static let changedFiles = 1_000
}

extension CodeUnifiedDiffParser {

    /// The diff of a file whose host sent a patch (GitHub, GitLab): parsed,
    /// or binary / too large as the host marked it; a patch over
    /// `CodeLineDiff.maxBytes` is too large.
    static func diff(of file: CodeFileChange) -> CodeDiff {
        if file.isBinary { return .binary }
        guard let patch = file.patch, !patch.isEmpty else {
            return file.isTooLarge ? .tooLarge : CodeDiff(hunks: [])
        }
        if patch.utf8.count > CodeLineDiff.maxBytes { return .tooLarge }
        return parse(patch)
    }
}
