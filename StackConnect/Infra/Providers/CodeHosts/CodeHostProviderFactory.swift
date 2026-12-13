import Foundation

/// Builds the `CodeHostProviding` of a code host account from its
/// credentials. The one seam between the code host screens and the hosts'
/// REST APIs: production uses `LiveCodeHostProviderFactory`; the DEBUG fake
/// data mode serves invented repositories instead (`BackendEnvironment`,
/// `FakeDataBootstrap`).
protocol CodeHostProviderMaking: Sendable {
    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding

    /// The browsing side of the account (code navigation), or `nil` when its
    /// provider has none. Default: the provider itself when it conforms to
    /// `CodeHostBrowsing` (the three adapters and the fake provider do).
    func makeBrowser(credentials: CodeHostCredentials) -> (any CodeHostBrowsing)?

    /// The CI write side of the account, or `nil` when its provider has
    /// none. Default: the provider itself when it conforms to
    /// `CodeHostCIWriting` (the three adapters and the fake provider do).
    func makeCIWriter(credentials: CodeHostCredentials) -> (any CodeHostCIWriting)?

    /// The pull request reading / writing sides of the account (plan
    /// `pull-request-reviews.md`), or `nil` when its provider has none.
    /// Default: the provider itself when it conforms
    /// (`CodePullRequestReviewing.swift`).
    func makePullRequestReader(credentials: CodeHostCredentials) -> (any CodePullRequestReading)?
    func makePullRequestWriter(credentials: CodeHostCredentials) -> (any CodePullRequestWriting)?

    /// The deployment approval side of the account (GitLab), or `nil` when
    /// its provider has none. Default: the provider itself when it conforms
    /// to `CodeHostDeploymentApproving`.
    func makeDeploymentApprover(credentials: CodeHostCredentials) -> (any CodeHostDeploymentApproving)?

    /// The blocked deployment lookup of the account (GitLab), or `nil` when
    /// its provider has none. Default: the provider itself when it conforms
    /// to `CodeHostBlockedDeploymentFinding`.
    func makeBlockedDeploymentFinder(credentials: CodeHostCredentials) -> (any CodeHostBlockedDeploymentFinding)?
}

extension CodeHostProviderMaking {

    func makeBrowser(credentials: CodeHostCredentials) -> (any CodeHostBrowsing)? {
        makeProvider(credentials: credentials) as? any CodeHostBrowsing
    }

    func makeCIWriter(credentials: CodeHostCredentials) -> (any CodeHostCIWriting)? {
        makeProvider(credentials: credentials) as? any CodeHostCIWriting
    }

    func makeDeploymentApprover(credentials: CodeHostCredentials) -> (any CodeHostDeploymentApproving)? {
        makeProvider(credentials: credentials) as? any CodeHostDeploymentApproving
    }

    func makeBlockedDeploymentFinder(credentials: CodeHostCredentials) -> (any CodeHostBlockedDeploymentFinding)? {
        makeProvider(credentials: credentials) as? any CodeHostBlockedDeploymentFinding
    }

    /// The provider of `account`'s stored credentials, or `nil` when they are
    /// gone from the Keychain.
    @MainActor
    func makeProvider(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostProviding)? {
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return nil }
        return makeProvider(credentials: credentials)
    }

    /// The browsing side of `account`, or `nil` when its credentials are
    /// gone from the Keychain (or the provider can't browse).
    @MainActor
    func makeBrowser(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostBrowsing)? {
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return nil }
        return makeBrowser(credentials: credentials)
    }

    /// The CI write side of `account`, or `nil` when its credentials are
    /// gone from the Keychain (or the provider can't write CI).
    @MainActor
    func makeCIWriter(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostCIWriting)? {
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return nil }
        return makeCIWriter(credentials: credentials)
    }
}

/// The real hosts, over `URLSessionCodeHostTransport.session` (no
/// cross-origin redirect).
struct LiveCodeHostProviderFactory: CodeHostProviderMaking {

    var transport: CodeHostHTTPTransport = URLSessionCodeHostTransport()

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        switch credentials.host {
        case .github:
            return GitHubCodeHostProvider(token: credentials.token, transport: transport)
        case .gitlab:
            return GitLabCodeHostProvider(
                token: credentials.token,
                instanceURL: credentials.instanceURL ?? CodeHostInput.defaultGitLabInstance,
                transport: transport
            )
        case .azureDevOps:
            return AzureDevOpsCodeHostProvider(
                token: credentials.token,
                organization: credentials.organization ?? "",
                transport: transport
            )
        }
    }
}
