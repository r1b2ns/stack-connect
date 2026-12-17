import Foundation
@testable import StackConnect

// MARK: - Issue provider mock

/// A provider that reads and writes issues: scripted pages per filter and
/// cursor, a detail, comments, scripted write answers, recorded calls. Its
/// `CodeHostProviding` part answers empty.
final class MockIssueProvider: CodeHostProviding, CodeIssueReading, CodeIssueWriting, @unchecked Sendable {

    let host: CodeHostKind
    /// By "<filter>|<cursor or ->".
    var pages: [String: Result<CodePage<CodeIssue>, CodeHostError>] = [:]
    var detailResult: Result<CodeIssue, CodeHostError>?
    var commentsResult: Result<[CodeIssueComment], CodeHostError> = .success([])
    /// The answer to every edit; by default the edit applied to the detail.
    var editResult: Result<CodeIssue, CodeHostError>?
    var createResult: Result<CodeIssue, CodeHostError>?
    var commentResult: Result<CodeIssueComment, CodeHostError>?
    var labelsResult: Result<[CodeLabel], CodeHostError> = .success([])
    /// Writes wait for this before answering (to look at the optimistic state).
    var writeGate: AsyncGate?

    private let lock = NSLock()
    private var _calls: [String] = []
    private var _edits: [CodeIssueEdit] = []
    private var _drafts: [CodeIssueDraft] = []

    /// "issues:<filter>|<cursor>", "detail:<n>", "comments:<n>", "create", "edit:<n>", "comment:<n>", "labels".
    var calls: [String] { lock.withLock { _calls } }
    var edits: [CodeIssueEdit] { lock.withLock { _edits } }
    var drafts: [CodeIssueDraft] { lock.withLock { _drafts } }

    init(host: CodeHostKind) {
        self.host = host
    }

    static func key(_ filter: CodeIssueFilter, cursor: String?) -> String {
        "\(filter.rawValue)|\(cursor ?? "-")"
    }

    private func record(_ call: String) {
        lock.withLock { _calls.append(call) }
    }

    // MARK: Reading

    func issues(in repository: CodeRepository, filter: CodeIssueFilter, viewer: CodeHostUser?, cursor: String?) async throws -> CodePage<CodeIssue> {
        record("issues:\(Self.key(filter, cursor: cursor))")
        return try (pages[Self.key(filter, cursor: cursor)] ?? .success(.empty)).get()
    }

    func issueDetail(number: Int, in repository: CodeRepository) async throws -> CodeIssue {
        record("detail:\(number)")
        guard let detailResult else { throw CodeHostError.notFound }
        return try detailResult.get()
    }

    func issueComments(number: Int, in repository: CodeRepository) async throws -> [CodeIssueComment] {
        record("comments:\(number)")
        return try commentsResult.get()
    }

    // MARK: Writing

    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess { .unknown }

    func createIssue(_ draft: CodeIssueDraft, in repository: CodeRepository) async throws -> CodeIssue {
        record("create")
        lock.withLock { _drafts.append(draft) }
        await writeGate?.wait()
        if let createResult { return try createResult.get() }
        return CodeIssue(number: 118, title: draft.title, state: .open, body: draft.body)
    }

    func editIssue(number: Int, _ edit: CodeIssueEdit, in repository: CodeRepository) async throws -> CodeIssue {
        record("edit:\(number)")
        lock.withLock { _edits.append(edit) }
        await writeGate?.wait()
        if let editResult { return try editResult.get() }
        var issue = (try? detailResult?.get()) ?? CodeIssue(number: number, title: "", state: .open)
        if let body = edit.body { issue.body = body }
        if let state = edit.state {
            issue.state = state
            issue.closeReason = state == .closed ? edit.closeReason : nil
        }
        return issue
    }

    func addIssueComment(_ body: String, number: Int, in repository: CodeRepository) async throws -> CodeIssueComment {
        record("comment:\(number)")
        await writeGate?.wait()
        if let commentResult { return try commentResult.get() }
        return CodeIssueComment(id: "new", author: "octocat", body: body, createdAt: nil, webURL: nil)
    }

    func issueLabels(in repository: CodeRepository) async throws -> [CodeLabel] {
        record("labels")
        return try labelsResult.get()
    }

    // MARK: CodeHostProviding (unused)

    func currentUser() async throws -> CodeHostUser { CodeHostUser(login: "octocat", displayName: "The Octocat") }
    func repositories() async throws -> [CodeRepository] { [] }
    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? { nil }
    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] { [] }
    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount { .page(count: 0) }
    func tags(in repository: CodeRepository) async throws -> [CodeTag] { [] }
    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] { [] }
    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun] { [] }
    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun? { nil }
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] { [] }
    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String? { nil }
    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment] { [] }
    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent] { [] }
}

/// Hands out `provider` for any credentials.
final class MockIssueProviderFactory: CodeHostProviderMaking, @unchecked Sendable {
    let provider: any CodeHostProviding

    init(provider: any CodeHostProviding) {
        self.provider = provider
    }

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        provider
    }
}

enum CodeIssueFixtures {

    static func issue(_ number: Int, title: String = "Issue", state: CodeIssueState = .open, author: String = "octocat",
                      body: String? = nil, labels: [CodeLabel] = []) -> CodeIssue {
        CodeIssue(number: number, title: title, state: state, author: author, labels: labels, body: body)
    }

    static func page(_ numbers: [Int], next: String? = nil, state: CodeIssueState = .open) -> Result<CodePage<CodeIssue>, CodeHostError> {
        .success(CodePage(items: numbers.map { issue($0, state: state) }, nextCursor: next))
    }

    static let taskBody = "## Scope\n\n- [ ] One\n- [ ] Two\n- [x] Three"
}
