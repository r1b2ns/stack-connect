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

    private let lock = NSLock()
    private var _branchesCalls = 0
    private var _commitsCalls: [String] = []
    private var _statusCalls: [(shas: [String], branch: String?)] = []

    var branchesCalls: Int { lock.withLock { _branchesCalls } }
    /// `pageKey`s asked, in order.
    var commitsCalls: [String] { lock.withLock { _commitsCalls } }
    var statusCalls: [(shas: [String], branch: String?)] { lock.withLock { _statusCalls } }

    init(host: CodeHostKind = .github) {
        self.host = host
    }

    static func pageKey(branch: String, cursor: String?) -> String {
        "\(branch)@\(cursor ?? "")"
    }

    func branches(in repository: CodeRepository) async throws -> [CodeBranch] {
        lock.withLock { _branchesCalls += 1 }
        return try branchesResult.get()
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
        throw CodeHostError.notFound
    }

    func fileDiff(of file: CodeFileChange, in commit: CodeCommitDetail, repository: CodeRepository) async throws -> CodeDiff {
        throw CodeHostError.notFound
    }

    func pipelineRuns(in repository: CodeRepository, filter: CodeRunFilter, cursor: String?) async throws -> CodePage<CodePipelineRun> {
        .empty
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
