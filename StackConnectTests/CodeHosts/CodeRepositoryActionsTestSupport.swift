import Foundation
@testable import StackConnect

// MARK: - Discovery writer mock

/// A provider that only stars, watches and forks (plus the Starred list):
/// scripted answers, recorded calls. Its `CodeHostProviding` part answers
/// empty.
final class MockDiscoveryWriterProvider: CodeHostProviding, CodeRepositoryDiscoveryWriting, CodeRepositoryStarring, @unchecked Sendable {

    let host: CodeHostKind
    var starResult: Result<Void, CodeHostError> = .success(())
    var watchResult: Result<Void, CodeHostError> = .success(())
    var destinationsResult: Result<[CodeForkDestination], CodeHostError> = .success([])
    var forkResult: Result<CodeRepository, CodeHostError>?
    /// Answered in order by `forkReadiness`; the last one repeats.
    var readinessAnswers: [Result<CodeForkReadiness, CodeHostError>] = []
    var starredResult: Result<[CodeDiscoveredRepository], CodeHostError> = .success([])

    private let lock = NSLock()
    private var _calls: [String] = []
    private var readinessIndex = 0

    /// "star:true", "watch:false", "destinations", "fork:<namespace>|<name>|<defaultBranchOnly>",
    /// "readiness", "starred", in order.
    var calls: [String] { lock.withLock { _calls } }

    init(host: CodeHostKind) {
        self.host = host
    }

    private func record(_ call: String) {
        lock.withLock { _calls.append(call) }
    }

    func setStarred(_ starred: Bool, repository: CodeRepository) async throws {
        record("star:\(starred)")
        try starResult.get()
    }

    func setWatching(_ watching: Bool, repository: CodeRepository) async throws {
        record("watch:\(watching)")
        try watchResult.get()
    }

    func forkDestinations(for repository: CodeRepository) async throws -> [CodeForkDestination] {
        record("destinations")
        return try destinationsResult.get()
    }

    func fork(_ repository: CodeRepository, into namespace: String?, name: String?, defaultBranchOnly: Bool) async throws -> CodeRepository {
        record("fork:\(namespace ?? "-")|\(name ?? "-")|\(defaultBranchOnly)")
        if let forkResult { return try forkResult.get() }
        return CodeHostFixtures.repository(host, path: "\(namespace ?? "me")/\(name ?? repository.name)", id: "fork-1")
    }

    func forkReadiness(of fork: CodeRepository) async throws -> CodeForkReadiness {
        record("readiness")
        let answer: Result<CodeForkReadiness, CodeHostError> = lock.withLock {
            guard !readinessAnswers.isEmpty else { return .success(.ready(fork)) }
            defer { readinessIndex = min(readinessIndex + 1, readinessAnswers.count - 1) }
            return readinessAnswers[readinessIndex]
        }
        return try answer.get()
    }

    func starredRepositories() async throws -> [CodeDiscoveredRepository] {
        record("starred")
        return try starredResult.get()
    }

    // MARK: CodeHostProviding (unused)

    func currentUser() async throws -> CodeHostUser { CodeHostUser(login: "octocat", displayName: nil) }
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
final class MockDiscoveryWriterFactory: CodeHostProviderMaking, @unchecked Sendable {
    let provider: MockDiscoveryWriterProvider

    init(provider: MockDiscoveryWriterProvider) {
        self.provider = provider
    }

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        provider
    }
}
