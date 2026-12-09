import Foundation
@testable import StackConnect

// MARK: - Reader mock

/// `CodePullRequestReading` with scripted answers and recorded calls, for the
/// pull request list and detail view models. No network.
final class MockCodePullRequestReader: CodePullRequestReading, @unchecked Sendable {

    let host: CodeHostKind
    var detailResult: Result<CodePullRequestDetail, CodeHostError> = .failure(.notFound)
    var reviewersResult: Result<[CodePullRequestReviewer], CodeHostError> = .success([])
    var conversationResult: Result<[CodeReviewThread], CodeHostError> = .success([])
    var checksResult: Result<[CodePipelineRun], CodeHostError> = .success([])
    var summaries: [Int: CodePullRequestReviewSummary] = [:]
    /// Pages of changed files by cursor (`nil`: the first page).
    var filesPages: [String?: Result<CodePage<CodeFileChange>, CodeHostError>] = [:]
    /// Diffs by path.
    var diffResults: [String: Result<CodeDiff, CodeHostError>] = [:]

    private let lock = NSLock()
    private var _detailCalls: [Int] = []
    private var _viewers: [CodeHostUser?] = []
    private var _summaryCalls: [[Int]] = []
    private var _filesCalls: [String?] = []
    private var _diffCalls: [String] = []
    private var _conversationCalls = 0

    /// Numbers asked, in order.
    var detailCalls: [Int] { lock.withLock { _detailCalls } }
    /// The viewer of every detail call, in order.
    var viewers: [CodeHostUser?] { lock.withLock { _viewers } }
    /// The numbers of every `reviewSummaries` call.
    var summaryCalls: [[Int]] { lock.withLock { _summaryCalls } }
    /// The cursor of every `changedFiles` call.
    var filesCalls: [String?] { lock.withLock { _filesCalls } }
    /// The path of every `fileDiff` call.
    var diffCalls: [String] { lock.withLock { _diffCalls } }
    var conversationCalls: Int { lock.withLock { _conversationCalls } }

    init(host: CodeHostKind = .github) {
        self.host = host
    }

    func pullRequestDetail(number: Int, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> CodePullRequestDetail {
        lock.withLock {
            _detailCalls.append(number)
            _viewers.append(viewer)
        }
        return try detailResult.get()
    }

    func changedFiles(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeFileChange> {
        lock.withLock { _filesCalls.append(cursor) }
        guard let result = filesPages[cursor] else { return .empty }
        return try result.get()
    }

    func fileDiff(of file: CodeFileChange, in pullRequest: CodePullRequestDetail, repository: CodeRepository) async throws -> CodeDiff {
        lock.withLock { _diffCalls.append(file.path) }
        guard let result = diffResults[file.path] else { throw CodeHostError.notFound }
        return try result.get()
    }

    func reviewers(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodePullRequestReviewer] {
        try reviewersResult.get()
    }

    func conversation(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodeReviewThread] {
        lock.withLock { _conversationCalls += 1 }
        return try conversationResult.get()
    }

    func checks(of pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> [CodePipelineRun] {
        try checksResult.get()
    }

    func reviewSummaries(for pullRequests: [CodePullRequest], in repository: CodeRepository,
                         viewer: CodeHostUser?) async -> [Int: CodePullRequestReviewSummary] {
        lock.withLock { _summaryCalls.append(pullRequests.map(\.number)) }
        return summaries.filter { number, _ in pullRequests.contains { $0.number == number } }
    }
}

// MARK: - Writer mock

/// `CodePullRequestWriting` with scripted answers and recorded calls. No
/// network.
final class MockCodePullRequestWriter: CodePullRequestWriting, @unchecked Sendable {

    enum Call: Equatable {
        case addComment(String, CodeReviewLinePosition)
        case reply(String, threadId: String)
        case submitReview(CodeReviewSubmission)
        case generalComment(String)
        case merge(CodeMergeOptions)
    }

    let host: CodeHostKind
    var access: CodeHostWriteAccess = .unknown
    /// Thrown by every write when set (a `CodeHostError` or a
    /// `CodePullRequestWriteError`).
    var error: Error?

    private let lock = NSLock()
    private var _calls: [Call] = []
    private var _accessCalls = 0

    var calls: [Call] { lock.withLock { _calls } }
    var accessCalls: Int { lock.withLock { _accessCalls } }

    init(host: CodeHostKind = .github) {
        self.host = host
    }

    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess {
        lock.withLock { _accessCalls += 1 }
        return access
    }

    func submitReview(_ submission: CodeReviewSubmission, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws {
        lock.withLock { _calls.append(.submitReview(submission)) }
        if let error { throw error }
    }

    func addComment(_ body: String, at position: CodeReviewLinePosition, on pullRequest: CodePullRequestDetail,
                    in repository: CodeRepository) async throws -> CodeReviewThread {
        lock.withLock { _calls.append(.addComment(body, position)) }
        if let error { throw error }
        let comment = CodeReviewComment(id: "new-\(calls.count)", author: "me", body: body, createdAt: nil, isViewer: true)
        return CodeReviewThread(id: "thread-new-\(calls.count)", kind: .line, position: position, comments: [comment],
                                isResolved: nil, canReply: true)
    }

    func reply(_ body: String, to thread: CodeReviewThread, on pullRequest: CodePullRequestDetail,
               in repository: CodeRepository) async throws -> CodeReviewComment {
        lock.withLock { _calls.append(.reply(body, threadId: thread.id)) }
        if let error { throw error }
        return CodeReviewComment(id: "reply-\(calls.count)", author: "me", body: body, createdAt: nil, isViewer: true)
    }

    func postGeneralComment(_ body: String, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> CodeReviewComment {
        lock.withLock { _calls.append(.generalComment(body)) }
        if let error { throw error }
        return CodeReviewComment(id: "general", author: "me", body: body, createdAt: nil, isViewer: true)
    }

    func merge(_ pullRequest: CodePullRequestDetail, options: CodeMergeOptions, in repository: CodeRepository) async throws {
        lock.withLock { _calls.append(.merge(options)) }
        if let error { throw error }
    }
}

/// Hands out `provider`, `browser`, `reader` and `writer` for any
/// credentials.
final class MockCodePullRequestProviderFactory: CodeHostProviderMaking, @unchecked Sendable {
    let provider: MockCodeHostProvider
    let browser: MockCodeHostBrowser
    let reader: MockCodePullRequestReader
    let writer: MockCodePullRequestWriter

    init(provider: MockCodeHostProvider, browser: MockCodeHostBrowser, reader: MockCodePullRequestReader,
         writer: MockCodePullRequestWriter = MockCodePullRequestWriter()) {
        self.provider = provider
        self.browser = browser
        self.reader = reader
        self.writer = writer
    }

    func makePullRequestWriter(credentials: CodeHostCredentials) -> (any CodePullRequestWriting)? {
        writer
    }

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        provider
    }

    func makeBrowser(credentials: CodeHostCredentials) -> (any CodeHostBrowsing)? {
        browser
    }

    func makePullRequestReader(credentials: CodeHostCredentials) -> (any CodePullRequestReading)? {
        reader
    }
}

// MARK: - Fixtures

enum CodePullRequestFixtures {

    static func detail(_ number: Int = 48, state: CodePullRequestState = .open, body: String = "Lets you pick a **tag**.",
                       headSHA: String? = "head-sha", author: String = "ana-lima") -> CodePullRequestDetail {
        CodePullRequestDetail(
            number: number, title: "feat(code): select tags like branches", body: body, author: author, authorDisplayName: nil,
            state: state, sourceBranch: "feature/tags", targetBranch: "main", headSHA: headSHA, baseSHA: "base-sha",
            createdAt: Date(timeIntervalSince1970: 1_800_000_000), webURL: URL(string: "https://github.com/octo/hello/pull/\(number)"),
            isOwnedByTokenUser: false, mergeability: .unknown, allowedMergeMethods: [.merge], defaultMergeMethod: .merge,
            deletesSourceBranchByDefault: false, changedFilesCount: 4, additions: 38, deletions: 6
        )
    }

    static func reviewer(_ login: String, _ verdict: CodeReviewVerdict, viewer: Bool = false) -> CodePullRequestReviewer {
        CodePullRequestReviewer(id: login, login: login, displayName: nil, verdict: verdict, isViewer: viewer)
    }

    static func comment(_ id: String, author: String = "diego-s", at date: Date?, verdict: CodeReviewVerdict? = nil) -> CodeReviewComment {
        CodeReviewComment(id: id, author: author, body: "Body \(id)", createdAt: date, verdict: verdict)
    }

    static func thread(_ id: String, kind: CodeReviewThreadKind = .general, position: CodeReviewLinePosition? = nil,
                       comments: [CodeReviewComment], resolved: Bool? = nil) -> CodeReviewThread {
        CodeReviewThread(id: id, kind: kind, position: position, comments: comments, isResolved: resolved, canReply: true)
    }

    static func pull(_ number: Int, author: String = "octocat", reviewers: [String]? = nil, headSHA: String? = nil,
                     draft: Bool = false) -> CodePullRequest {
        var pull = CodeHostFixtures.pull(number, draft: draft)
        pull.author = author
        pull.requestedReviewers = reviewers
        pull.headSHA = headSHA
        return pull
    }
}
