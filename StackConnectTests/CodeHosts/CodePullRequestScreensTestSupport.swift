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

    private let lock = NSLock()
    private var _detailCalls: [Int] = []
    private var _viewers: [CodeHostUser?] = []
    private var _summaryCalls: [[Int]] = []

    /// Numbers asked, in order.
    var detailCalls: [Int] { lock.withLock { _detailCalls } }
    /// The viewer of every detail call, in order.
    var viewers: [CodeHostUser?] { lock.withLock { _viewers } }
    /// The numbers of every `reviewSummaries` call.
    var summaryCalls: [[Int]] { lock.withLock { _summaryCalls } }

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
        .empty
    }

    func fileDiff(of file: CodeFileChange, in pullRequest: CodePullRequestDetail, repository: CodeRepository) async throws -> CodeDiff {
        throw CodeHostError.notFound
    }

    func reviewers(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodePullRequestReviewer] {
        try reviewersResult.get()
    }

    func conversation(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodeReviewThread] {
        try conversationResult.get()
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

/// Hands out `provider`, `browser` and `reader` for any credentials.
final class MockCodePullRequestProviderFactory: CodeHostProviderMaking, @unchecked Sendable {
    let provider: MockCodeHostProvider
    let browser: MockCodeHostBrowser
    let reader: MockCodePullRequestReader

    init(provider: MockCodeHostProvider, browser: MockCodeHostBrowser, reader: MockCodePullRequestReader) {
        self.provider = provider
        self.browser = browser
        self.reader = reader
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
