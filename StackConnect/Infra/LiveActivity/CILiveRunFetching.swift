import Foundation
import StackProtocols

/// Reads CI runs straight from the code host, for what the sync doesn't
/// store: the run a workflow dispatch created (its id unknown yet) and the
/// runs of a repository the sync doesn't watch.
@MainActor
protocol CILiveRunFetching: AnyObject {
    /// The runs of `repositoryId` started since `since` (newest first), with
    /// the repository; `nil` when it can't be read.
    func recentRuns(accountId: String, repositoryId: String, since: Date) async -> (repository: CodeRepository, runs: [CodePipelineRun])?
    /// Run `runId` with its stages; `nil` when it can't be read.
    func run(id runId: String, accountId: String, repositoryId: String) async -> CILiveRunCandidate?
}

/// The live adapters (`CodeHostProviding`), with the account's token.
@MainActor
final class CodeHostCILiveRunFetcher: CILiveRunFetching {

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let providers: (any CodeHostProviderMaking)?
    private let now: () -> Date

    init(storage: PersistentStorable, keychain: KeyStorable = KeychainStorable.shared,
         providers: (any CodeHostProviderMaking)? = nil, now: @escaping () -> Date = { Date() }) {
        self.storage = storage
        self.keychain = keychain
        self.providers = providers
        self.now = now
    }

    func recentRuns(accountId: String, repositoryId: String, since: Date) async -> (repository: CodeRepository, runs: [CodePipelineRun])? {
        guard let (provider, repository) = await resolve(accountId: accountId, repositoryId: repositoryId) else { return nil }
        do {
            let runs = try await provider.recentPipelineRuns(in: repository, since: since)
            return (repository, runs.sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) })
        } catch {
            Log.print.notice("[LiveActivity] Recent runs not read: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    func run(id runId: String, accountId: String, repositoryId: String) async -> CILiveRunCandidate? {
        guard let (provider, repository) = await resolve(accountId: accountId, repositoryId: repositoryId) else { return nil }
        do {
            guard let run = try await provider.pipelineRun(id: runId, in: repository) else { return nil }
            var progress: CodePipelineRunProgress?
            if run.isLive, let jobs = try? await provider.pipelineJobs(of: run, in: repository) {
                progress = CodePipelineRunProgress(run: run, jobs: jobs, fetchedAt: now())
            }
            return CILiveRunCandidate(accountId: accountId, repository: repository, run: run, progress: progress)
        } catch {
            Log.print.notice("[LiveActivity] Run not read: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    /// The account's provider and the repository, found in the stored
    /// snapshot or in the account's repository list.
    private func resolve(accountId: String, repositoryId: String) async -> (any CodeHostProviding, CodeRepository)? {
        guard let account = (try? await storage.fetch(AccountModel.self, id: accountId)) ?? nil,
              let provider = (providers ?? BackendEnvironment.codeHostProviders).makeProvider(for: account, keychain: keychain)
        else { return nil }
        let snapshotId = CodeHostRepositorySnapshot.storageId(accountId: accountId, repositoryId: repositoryId)
        if let snapshot = (try? await storage.fetch(CodeHostRepositorySnapshot.self, id: snapshotId)) ?? nil {
            return (provider, snapshot.repository)
        }
        let cache = (try? await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: accountId))) ?? nil
        guard let repository = cache?.repositories.first(where: { $0.id == repositoryId }) else { return nil }
        return (provider, repository)
    }
}
