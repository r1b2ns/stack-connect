import Foundation

/// Builds the `CodeHostProviding` of a code host account from its
/// credentials. The one seam between the code host screens and the hosts'
/// REST APIs: production uses `LiveCodeHostProviderFactory`; the DEBUG fake
/// data mode serves invented repositories instead (`BackendEnvironment`,
/// `FakeDataBootstrap`).
protocol CodeHostProviderMaking: Sendable {
    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding
}

extension CodeHostProviderMaking {

    /// The provider of `account`'s stored credentials, or `nil` when they are
    /// gone from the Keychain.
    @MainActor
    func makeProvider(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostProviding)? {
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return nil }
        return makeProvider(credentials: credentials)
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
