import Foundation

/// Resolves the code host alert pushes' links (`pullRequest`, `repository`,
/// flag `ciLiveActivity`) into a Home route: the pull request detail (pull
/// request reviews ON) or the repository home. `nil` when the account is
/// gone or isn't the repository's host; the handler then opens the Home.
///
/// The repository comes from Today's snapshot, else the account's stored
/// list, else (GitHub and GitLab, whose calls can take the full path) from
/// the id itself, else (Azure DevOps, whose calls need the repository GUID)
/// from the repository turned on in Settings › Push: the relay alerts for
/// every repository turned on there, watched or not.
@MainActor
struct CodeHostDeepLinkResolver {

    let storage: PersistentStorable
    var featureFlags: FeatureFlags = .shared

    func route(for link: DeepLink) async -> HomeRoute? {
        switch link {
        case let .pullRequest(accountId, repositoryId, number):
            guard let (account, repository, snapshot) = await resolve(accountId: accountId, repositoryId: repositoryId) else { return nil }
            guard featureFlags.allowsCodePullRequestReviews else {
                return .codeRepositoryDetail(repository: repository, account: account)
            }
            let pull = snapshot?.pullRequests.first { $0.number == number } ?? Self.placeholder(number: number, in: repository)
            return .codePullRequestDetail(pull: pull, repository: repository, account: account)
        case let .repository(accountId, repositoryId):
            guard let (account, repository, _) = await resolve(accountId: accountId, repositoryId: repositoryId) else { return nil }
            return .codeRepositoryDetail(repository: repository, account: account)
        case .home, .reviews, .networkAudit, .testFlight, .remoteConfig, .certificates, .app, .review, .reimport,
             .analyticsDashboard, .today, .delivery, .pipelineRun, .revenue:
            return nil
        }
    }

    /// The row the detail shows until the pull request is read: its number.
    static func placeholder(number: Int, in repository: CodeRepository) -> CodePullRequest {
        CodePullRequest(number: number, title: repository.host.pullRequestReference(number), author: nil, createdAt: nil,
                        webURL: nil, isDraft: false, sourceBranch: nil, targetBranch: nil)
    }

    /// "github:owner/name" → a GitHub repository known by its path only.
    /// "gitlab:group/sub/app" → a GitLab project known by its path: its
    /// URL-encoded path stands for the project id (GitLab's API takes
    /// either).
    static func repository(fromId repositoryId: String) -> CodeRepository? {
        guard let separator = repositoryId.firstIndex(of: ":"),
              let host = CodeHostKind(rawValue: String(repositoryId[..<separator])) else { return nil }
        let fullPath = String(repositoryId[repositoryId.index(after: separator)...])
        let parts = fullPath.split(separator: "/", omittingEmptySubsequences: false)
        guard let name = parts.last, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        switch host {
        case .github:
            guard parts.count == 2 else { return nil }
            return CodeRepository(host: host, externalId: "", fullPath: fullPath, name: String(name), visibility: .private)
        case .gitlab:
            guard parts.count >= 2 else { return nil }
            return CodeRepository(host: host, externalId: CodeHostHTTPClient.segment(fullPath), fullPath: fullPath,
                                  name: String(name), visibility: .private)
        case .azureDevOps:
            return nil
        }
    }

    // MARK: - Private

    private func resolve(accountId: String, repositoryId: String) async
        -> (AccountModel, CodeRepository, CodeHostRepositorySnapshot?)? {
        guard var account = (try? await storage.fetch(AccountModel.self, id: accountId)) ?? nil,
              let host = account.providerType.codeHost else { return nil }
        account.fillMissingRules()
        let snapshotId = CodeHostRepositorySnapshot.storageId(accountId: accountId, repositoryId: repositoryId)
        let snapshot = (try? await storage.fetch(CodeHostRepositorySnapshot.self, id: snapshotId)) ?? nil
        if let snapshot {
            return (account, snapshot.repository, snapshot)
        }
        let cache = (try? await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: accountId))) ?? nil
        if let repository = cache?.repositories.first(where: { CodeRepository.isSameId($0.id, repositoryId) }) {
            return (account, repository, nil)
        }
        if let repository = Self.repository(fromId: repositoryId), repository.host == host {
            return (account, repository, nil)
        }
        guard let repository = await Self.pushRepository(id: repositoryId, accountId: accountId, storage: storage),
              repository.host == host else { return nil }
        return (account, repository, nil)
    }

    /// The repository turned on in Settings › Push, with its host id
    /// (Azure DevOps: the repository GUID); `nil` when it isn't on, or was
    /// stored without its id.
    static func pushRepository(id repositoryId: String, accountId: String, storage: PersistentStorable) async -> CodeRepository? {
        let subscription = await CIPushSubscriptionStore(storage: storage).subscriptions()
            .first { $0.accountId == accountId && CodeRepository.isSameId($0.repositoryId, repositoryId) }
        guard let subscription, let externalId = subscription.externalId, !externalId.isEmpty else { return nil }
        return CodeHostCIWebhookRegistrar.repository(of: subscription)
    }
}
