import Foundation

/// Reads one CI run straight from its code host, for a CI Live Activity's
/// tap (`stackconnect://run/…`) on a run the sync doesn't store (an
/// unwatched repository): the relay starts activities for every repository
/// turned on in Settings › Push, watched or not.
@MainActor
struct CodeHostRunLookup {

    let storage: PersistentStorable
    var keychain: KeyStorable = KeychainStorable.shared
    var providers: (any CodeHostProviderMaking)? = nil

    /// The run and its repository; `nil` when the account, its token, the
    /// repository or the run can't be found or read.
    func run(id runId: String, accountId: String, repositoryId: String) async -> (run: CodePipelineRun, repository: CodeRepository)? {
        guard let account = (try? await storage.fetch(AccountModel.self, id: accountId)) ?? nil,
              let provider = (providers ?? BackendEnvironment.codeHostProviders).makeProvider(for: account, keychain: keychain),
              let repository = await repository(id: repositoryId, accountId: accountId)
        else { return nil }
        do {
            guard let run = try await provider.pipelineRun(id: runId, in: repository) else { return nil }
            return (run, repository)
        } catch {
            Log.print.notice("[LiveActivity] Run not read: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    /// From Today's snapshot of the repository, else the account's
    /// repository list, else (GitHub, GitLab) the id itself, else (Azure
    /// DevOps) the repository turned on in Settings › Push.
    private func repository(id repositoryId: String, accountId: String) async -> CodeRepository? {
        let snapshotId = CodeHostRepositorySnapshot.storageId(accountId: accountId, repositoryId: repositoryId)
        if let snapshot = (try? await storage.fetch(CodeHostRepositorySnapshot.self, id: snapshotId)) ?? nil {
            return snapshot.repository
        }
        let cache = (try? await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: accountId))) ?? nil
        if let repository = cache?.repositories.first(where: { CodeRepository.isSameId($0.id, repositoryId) }) ?? CodeHostDeepLinkResolver.repository(fromId: repositoryId) {
            return repository
        }
        return await CodeHostDeepLinkResolver.pushRepository(id: repositoryId, accountId: accountId, storage: storage)
    }
}
