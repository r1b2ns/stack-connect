import Foundation
@testable import StackConnect

// MARK: - Browser mock

/// `CodeHostBrowsing` with scripted answers and recorded calls, for the code
/// navigation screens' view models. No network.
final class MockCodeHostBrowser: CodeHostBrowsing, @unchecked Sendable {

    let host: CodeHostKind
    var branchesResult: Result<[CodeBranch], CodeHostError> = .success([])
    /// Keyed by `pageKey(branch:cursor:)`; missing ⇒ an empty last page.
    var commitPages: [String: Result<CodePage<CodeCommit>, CodeHostError>] = [:]
    /// The answer of every `commitStatuses` call (filtered to the SHAs asked).
    var statusesResult: Result<[String: CodePipelineStatus], CodeHostError> = .success([:])
    /// Each `commits` call waits this long first (race tests).
    var commitsDelayNanoseconds: UInt64 = 0
    /// The answer of every `commitDetail` call.
    var detailResult: Result<CodeCommitDetail, CodeHostError> = .failure(.notFound)
    /// Keyed by file path; missing ⇒ `.notFound`.
    var diffResults: [String: Result<CodeDiff, CodeHostError>] = [:]
    /// The answer of every `pipelineRuns` call without a `runPages` entry.
    var runsResult: Result<CodePage<CodePipelineRun>, CodeHostError> = .success(.empty)
    /// Keyed by `runsKey(filter:cursor:)`; missing ⇒ `runsResult`.
    var runPages: [String: Result<CodePage<CodePipelineRun>, CodeHostError>] = [:]
    /// Each `pipelineRuns` call waits this long first (loading state tests).
    var runsDelayNanoseconds: UInt64 = 0
    /// The answer of every `tagList` call.
    var tagsResult: Result<[CodeTag], CodeHostError> = .success([])

    private let lock = NSLock()
    private var _branchesCalls = 0
    private var _commitsCalls: [String] = []
    private var _statusCalls: [(shas: [String], branch: String?)] = []
    private var _detailCalls: [String] = []
    private var _diffCalls: [String] = []
    private var _runsCalls: [CodeRunFilter] = []
    private var _runsCursors: [String?] = []
    private var _tagsCalls = 0
    private var _commitRefs: [CodeRef] = []
    private var _statusRefs: [CodeRef?] = []

    var branchesCalls: Int { lock.withLock { _branchesCalls } }
    /// `pageKey`s asked, in order.
    var commitsCalls: [String] { lock.withLock { _commitsCalls } }
    var statusCalls: [(shas: [String], branch: String?)] { lock.withLock { _statusCalls } }
    /// SHAs asked, in order.
    var detailCalls: [String] { lock.withLock { _detailCalls } }
    /// File paths asked, in order.
    var diffCalls: [String] { lock.withLock { _diffCalls } }
    var runsCalls: [CodeRunFilter] { lock.withLock { _runsCalls } }
    /// The cursor of each `pipelineRuns` call, in order.
    var runsCursors: [String?] { lock.withLock { _runsCursors } }
    var tagsCalls: Int { lock.withLock { _tagsCalls } }
    /// The ref of every `commits(in:ref:cursor:)` call, in order.
    var commitRefs: [CodeRef] { lock.withLock { _commitRefs } }
    /// The ref of every `commitStatuses(for:ref:in:)` call, in order.
    var statusRefs: [CodeRef?] { lock.withLock { _statusRefs } }

    init(host: CodeHostKind = .github) {
        self.host = host
    }

    static func pageKey(branch: String, cursor: String?) -> String {
        "\(branch)@\(cursor ?? "")"
    }

    /// "<status or all>@<cursor>", e.g. "failed@", "all@30".
    static func runsKey(status: CodeRunStatusFilter? = nil, cursor: String? = nil) -> String {
        "\(status?.rawValue ?? "all")@\(cursor ?? "")"
    }

    func branches(in repository: CodeRepository) async throws -> [CodeBranch] {
        lock.withLock { _branchesCalls += 1 }
        return try branchesResult.get()
    }

    func tagList(in repository: CodeRepository) async throws -> [CodeTag] {
        lock.withLock { _tagsCalls += 1 }
        return try tagsResult.get()
    }

    func commits(in repository: CodeRepository, ref: CodeRef, cursor: String?) async throws -> CodePage<CodeCommit> {
        lock.withLock { _commitRefs.append(ref) }
        return try await commits(in: repository, branch: ref.name, cursor: cursor)
    }

    func commitStatuses(for shas: [String], ref: CodeRef?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus] {
        lock.withLock { _statusRefs.append(ref) }
        return try await commitStatuses(for: shas, branch: ref?.name, in: repository)
    }

    func commits(in repository: CodeRepository, branch: String, cursor: String?) async throws -> CodePage<CodeCommit> {
        let key = Self.pageKey(branch: branch, cursor: cursor)
        lock.withLock { _commitsCalls.append(key) }
        if commitsDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: commitsDelayNanoseconds)
        }
        return try (commitPages[key] ?? .success(.empty)).get()
    }

    func commitDetail(sha: String, in repository: CodeRepository) async throws -> CodeCommitDetail {
        lock.withLock { _detailCalls.append(sha) }
        return try detailResult.get()
    }

    func fileDiff(of file: CodeFileChange, in commit: CodeCommitDetail, repository: CodeRepository) async throws -> CodeDiff {
        lock.withLock { _diffCalls.append(file.path) }
        return try (diffResults[file.path] ?? .failure(.notFound)).get()
    }

    func pipelineRuns(in repository: CodeRepository, filter: CodeRunFilter, cursor: String?) async throws -> CodePage<CodePipelineRun> {
        lock.withLock {
            _runsCalls.append(filter)
            _runsCursors.append(cursor)
        }
        if runsDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: runsDelayNanoseconds)
        }
        return try (runPages[Self.runsKey(status: filter.status, cursor: cursor)] ?? runsResult).get()
    }

    func commitStatuses(for shas: [String], branch: String?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus] {
        lock.withLock { _statusCalls.append((shas, branch)) }
        let all = try statusesResult.get()
        return all.filter { shas.contains($0.key) }
    }
}

/// Hands out `provider` (`CodeHostProviding`) and `browser`
/// (`CodeHostBrowsing`) for any credentials.
final class MockCodeBrowsingProviderFactory: CodeHostProviderMaking, @unchecked Sendable {
    let provider: MockCodeHostProvider
    let browser: MockCodeHostBrowser

    init(provider: MockCodeHostProvider, browser: MockCodeHostBrowser) {
        self.provider = provider
        self.browser = browser
    }

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        provider
    }

    func makeBrowser(credentials: CodeHostCredentials) -> (any CodeHostBrowsing)? {
        browser
    }
}

// MARK: - Fixtures

enum CodeBrowsingFixtures {

    static func commit(_ index: Int, author: String = "octocat", date: Date? = nil) -> CodeCommit {
        CodeCommit(sha: String(format: "%040d", index), title: "Commit \(index)", author: author, date: date,
                   webURL: URL(string: "https://example.com/commit/\(index)"))
    }

    static func commits(_ range: Range<Int>, author: String = "octocat", date: Date? = nil) -> [CodeCommit] {
        range.map { commit($0, author: author, date: date) }
    }

    static func branch(_ name: String, sha: String? = nil, isDefault: Bool = false, isProtected: Bool = false,
                       author: String? = nil, login: String? = nil, date: Date? = nil) -> CodeBranch {
        CodeBranch(name: name, commitSHA: sha ?? "sha-\(name)", isDefault: isDefault, isProtected: isProtected,
                   lastCommitAuthor: author, lastCommitAuthorLogin: login, lastCommitDate: date,
                   lastCommitTitle: nil, aheadCount: nil, behindCount: nil, webURL: nil)
    }
}

// MARK: - Pasteboard

final class MockCodePasteboard: CodePasteboardWriting, @unchecked Sendable {
    private let lock = NSLock()
    private var _copied: [String] = []

    /// Every text copied, in order.
    var copied: [String] { lock.withLock { _copied } }

    func copy(_ text: String) {
        lock.withLock { _copied.append(text) }
    }
}

// MARK: - Commit detail fixtures

extension CodeBrowsingFixtures {

    static let patch = """
    @@ -1,4 +1,5 @@ struct App
     import Foundation
    -let columns = 2
    +let columns = 1
    +let rows = 3
     
     struct App {}
    """

    static func file(_ path: String, kind: CodeFileChangeKind = .modified, additions: Int? = 2, deletions: Int? = 1,
                     previousPath: String? = nil) -> CodeFileChange {
        CodeFileChange(path: path, previousPath: previousPath, kind: kind, additions: additions, deletions: deletions,
                       patch: additions == nil ? nil : patch)
    }

    static func detail(sha: String = String(format: "%040d", 7), files: [CodeFileChange]? = nil,
                       parents: [String] = [String(format: "%040d", 6)]) -> CodeCommitDetail {
        let commit = CodeCommit(sha: sha, title: "fix(app): one column", author: "Octo Cat", date: nil,
                                webURL: URL(string: "https://example.com/commit/\(sha)"))
        return CodeCommitDetail(commit: commit, message: "fix(app): one column\n\nThe grid used two columns.\n",
                                authorLogin: "octocat", authorEmail: nil, parentSHAs: parents,
                                files: files ?? [file("Sources/App.swift"), file("Sources/View.swift"), file("README.md")])
    }

    static func run(_ id: String, name: String, workflow: String, sha: String?, status: CodePipelineConclusion?,
                    state: CodePipelineState = .completed, startedAt: Date? = nil) -> CodePipelineRun {
        CodePipelineRun(id: id, name: name, branch: "main", commitSHA: sha, state: state, conclusion: status,
                        rawStatus: status?.rawValue ?? state.rawValue, startedAt: startedAt, finishedAt: nil,
                        webURL: URL(string: "https://example.com/run/\(id)"), workflowId: workflow)
    }
}
