import XCTest
import StackProtocols
@testable import StackConnect

/// The account wizard for the code hosts: the parameters per kind, the step
/// template (token → repositories → review; reconnect = token only), and the
/// wizard driving `CodeHostConnectionViewModel` end to end with a mock host.
@MainActor
final class CodeHostWizardTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var factory: MockCodeHostProviderFactory!
    private var syncRequests = 0

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        factory = MockCodeHostProviderFactory(provider: provider)
        syncRequests = 0
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        factory = nil
        try await super.tearDown()
    }

    private var allOn: FeatureFlags {
        .testing([.githubAccounts: true, .gitlabAccounts: true, .azureDevOpsAccounts: true])
    }

    private func makeSUT(_ entry: AccountWizardEntry = .chooseKind) -> AccountWizardViewModel {
        AccountWizardViewModel(
            entry: entry,
            storage: storage,
            keychain: keychain,
            analytics: analytics,
            featureFlags: allOn,
            googleAuth: MockGoogleAuthService(),
            connectionGuide: ConnectionGuideStore(defaults: UserDefaults(suiteName: "CodeHostWizardTests.\(UUID().uuidString)") ?? .standard),
            makeCodeHost: { [unowned self] host, account in
                CodeHostConnectionViewModel(host: host, reconnectAccount: account, storage: self.storage, keychain: self.keychain,
                                            analytics: self.analytics, providers: self.factory)
            },
            requestSync: { [unowned self] in self.syncRequests += 1 }
        )
    }

    // MARK: - Config

    func testEveryHostHasOneTokenMethodAndARepositoriesStep() {
        for provider in [ProviderType.github, .gitlab, .azureDevOps] {
            let config = AccountWizardConfig.kindConfig(for: provider, appleIdSignIn: true, googleSignIn: true)

            XCTAssertEqual(config.methods, [.accessToken], "\(provider)")
            XCTAssertFalse(config.showsMethodStep)
            XCTAssertFalse(config.supportsRole)
            XCTAssertEqual(config.selection?.kind, .repositories)
            XCTAssertEqual(AccountWizardFlow.steps(entry: .chooseKind, kind: config, method: nil), [.type, .credentials, .items, .review])
            XCTAssertEqual(AccountWizardFlow.steps(entry: .kind(.provider(provider)), kind: config, method: .accessToken), [.credentials, .items, .review])
        }
    }

    func testReconnectIsTheTokenOnly() throws {
        let account = CodeHostFixtures.account(.gitlab)

        XCTAssertEqual(AccountWizardConfig.reconnectMethod(for: account), .accessToken)
        XCTAssertTrue(AccountWizardConfig.canReconnect(account))
        let kind = try XCTUnwrap(AccountWizardConfig.reconnectKind(for: account))
        XCTAssertEqual(AccountWizardFlow.steps(entry: .reconnect(account), kind: kind, method: .accessToken), [.credentials])
    }

    func testAMissingTokenOffersUpdateToken() {
        let account = CodeHostFixtures.account(.github)

        XCTAssertEqual(AccountReconnect.method(for: account, status: .of(.missingCredentials), keychain: keychain), .accessToken,
                       "no token stored: Update Token")
        XCTAssertNil(AccountReconnect.method(for: account, status: nil, keychain: keychain))
    }

    // MARK: - Wizard flow

    func testChoosingGitHubOpensTheTokenForm() {
        let sut = makeSUT()

        sut.chooseKind(.provider(.github))

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.method, .accessToken)
        XCTAssertEqual(sut.codeHost?.uiState.host, .github)
        XCTAssertNil(sut.connection)
        XCTAssertFalse(sut.canContinue, "no token yet")
        XCTAssertTrue(analytics.trackedEvents.contains(.buttonTap(.githubProvider, on: .accountWizardType)))
    }

    func testTheWholeFlowSavesTheAccountWithItsTokenInTheKeychain() async throws {
        provider.repositoriesResult = .success([
            CodeHostFixtures.repository(path: "octo/one", id: "1"),
            CodeHostFixtures.repository(path: "octo/two", id: "2")
        ])
        let sut = makeSUT()
        sut.chooseKind(.provider(.github))
        sut.codeHost?.uiState.token = "  ghp_token \n"

        await sut.primaryAction()   // validate
        XCTAssertEqual(sut.uiState.step, .items)
        XCTAssertEqual(factory.requestedCredentials.first?.token, "ghp_token")
        sut.codeHost?.toggleRepository("github:octo/two")
        await sut.primaryAction()   // items → review
        XCTAssertEqual(sut.uiState.step, .review)
        XCTAssertEqual(sut.codeHost?.uiState.accountName, "The Octocat")
        await sut.primaryAction()   // connect

        let result = try XCTUnwrap(sut.uiState.result)
        XCTAssertEqual(result.provider, .github)
        XCTAssertEqual(result.names, ["The Octocat"])
        let accounts = try await storage.fetchAll(AccountModel.self)
        let account = try XCTUnwrap(accounts.first)
        XCTAssertEqual(account.providerType, .github)
        XCTAssertEqual(account.authMethod, .accessToken)
        XCTAssertEqual(account.appsBundles, ["octo/one"])
        XCTAssertEqual(CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.token, "ghp_token")
        let cache = try await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: account.id))
        XCTAssertEqual(cache?.repositories.map(\.fullPath), ["octo/one"])
        XCTAssertFalse(accounts.contains { $0.name.contains("ghp_") }, "the token is never stored as data")
    }

    func testAllRepositoriesTickedSavesNoScope() async throws {
        provider.repositoriesResult = .success([CodeHostFixtures.repository(path: "octo/one", id: "1")])
        let sut = makeSUT(.kind(.provider(.github)))
        sut.codeHost?.uiState.token = "ghp_token"

        await sut.primaryAction()
        await sut.primaryAction()
        await sut.primaryAction()

        let accounts = try await storage.fetchAll(AccountModel.self)
        let account = try XCTUnwrap(accounts.first)
        XCTAssertNil(account.appsBundles, "repositories added later show up too")
    }

    func testARejectedTokenStaysOnCredentialsWithTheHostsMessage() async {
        provider.user = .failure(.invalidToken)
        let sut = makeSUT(.kind(.provider(.github)))
        sut.codeHost?.uiState.token = "bad"

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.codeHost?.uiState.errorMessage, CodeHostError.invalidToken.message(host: .github))
        XCTAssertEqual(analytics.results(of: .createAccount), [.failure])
    }

    func testReconnectReplacesTheTokenAndFinishes() async throws {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        try await storage.save(account, id: account.id)
        CodeHostCredentials(host: .github, token: "old").save(accountId: account.id, keychain: keychain)
        let sut = makeSUT(.reconnect(account))
        XCTAssertEqual(sut.uiState.step, .credentials)
        sut.codeHost?.uiState.token = "new"

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.result?.isReconnect, true)
        XCTAssertEqual(CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.token, "new")
        XCTAssertEqual(provider.repositoriesCalls, 0, "reconnect asks for no repositories")
        XCTAssertEqual(syncRequests, 1)
        XCTAssertEqual(analytics.results(of: .updateToken), [.success])
    }

    // MARK: - Connection engine

    private func makeEngine(_ host: CodeHostKind, reconnect: AccountModel? = nil) -> CodeHostConnectionViewModel {
        CodeHostConnectionViewModel(host: host, reconnectAccount: reconnect, storage: storage, keychain: keychain,
                                    analytics: analytics, providers: factory)
    }

    func testGitLabValidatesAgainstTheTypedInstance() async {
        let sut = makeEngine(.gitlab)
        sut.uiState.token = "glpat"
        sut.uiState.instanceURL = "git.example.com/"

        let valid = await sut.validate()

        XCTAssertTrue(valid)
        XCTAssertEqual(factory.requestedCredentials.first?.instanceURL?.absoluteString, "https://git.example.com")
    }

    func testGitLabBlankInstanceIsGitLabDotCom() async {
        let sut = makeEngine(.gitlab)
        sut.uiState.token = "glpat"

        _ = await sut.validate()

        XCTAssertEqual(factory.requestedCredentials.first?.instanceURL, CodeHostInput.defaultGitLabInstance)
    }

    func testAzureNeedsAnOrganization() async {
        let sut = makeEngine(.azureDevOps)
        sut.uiState.token = "pat"
        XCTAssertFalse(sut.uiState.canValidate)

        sut.uiState.organization = "https://dev.azure.com/northwind/Mobile"
        let valid = await sut.validate()

        XCTAssertTrue(valid)
        XCTAssertEqual(factory.requestedCredentials.first?.organization, "northwind")
    }

    func testAnInvalidAzureOrganizationNeverReachesTheNetwork() async {
        let sut = makeEngine(.azureDevOps)
        sut.uiState.token = "pat"
        sut.uiState.organization = "north wind"

        let valid = await sut.validate()

        XCTAssertFalse(valid)
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertTrue(factory.requestedCredentials.isEmpty)
    }

    func testTheSameTokenTwiceIsADuplicate() async throws {
        let existing = CodeHostFixtures.account(.github, id: "gh-1")
        try await storage.save(existing, id: existing.id)
        CodeHostCredentials(host: .github, token: "same").save(accountId: existing.id, keychain: keychain)
        let sut = makeEngine(.github)
        sut.uiState.token = "same"

        let valid = await sut.validate()

        XCTAssertFalse(valid)
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertTrue(factory.requestedCredentials.isEmpty)
    }

    func testSelectNoneBlocksTheItemsStep() async {
        provider.repositoriesResult = .success([CodeHostFixtures.repository()])
        let sut = makeEngine(.github)
        sut.uiState.token = "t"
        _ = await sut.validate()

        sut.setAllRepositoriesSelected(false)

        XCTAssertFalse(sut.uiState.hasSelection)
        XCTAssertFalse(sut.uiState.canSave)
        sut.setAllRepositoriesSelected(true)
        XCTAssertTrue(sut.uiState.areAllSelected)
        XCTAssertNil(sut.uiState.scope)
    }

    func testValidationErrorsMapToAnalyticsFailures() {
        XCTAssertEqual(CodeHostConnectionViewModel.failure(for: .invalidToken).category, .invalidCredentials)
        XCTAssertEqual(CodeHostConnectionViewModel.failure(for: .missingScope).category, .forbidden)
        XCTAssertEqual(CodeHostConnectionViewModel.failure(for: .offline).category, .network)
    }

    func testTokenPages() {
        XCTAssertEqual(CodeHostKind.github.tokenPageURL()?.absoluteString, "https://github.com/settings/personal-access-tokens/new?name=StackConnect&description=Read-only%20access%20for%20the%20StackConnect%20app&metadata=read&contents=read&pull_requests=read&actions=read")
        XCTAssertEqual(CodeHostKind.gitlab.tokenPageURL(instanceURL: URL(string: "https://git.example.com"))?.absoluteString,
                       "https://git.example.com/-/user_settings/personal_access_tokens?name=StackConnect&description=Read-only%20access%20for%20the%20StackConnect%20app&scopes=read_api")
        XCTAssertEqual(CodeHostKind.azureDevOps.tokenPageURL(organization: "northwind")?.absoluteString,
                       "https://dev.azure.com/northwind/_usersSettings/tokens")
    }

    // MARK: - Copy the token page link

    /// "Copy Link" next to "Create a Token on …" copies the same address the
    /// link opens: GitHub's fixed page, the GitLab instance typed (gitlab.com
    /// when blank, self-managed otherwise), the Azure DevOps organization.
    func testCopyTokenPageLinkCopiesTheTokenPageForEachHost() {
        let cases: [(host: CodeHostKind, instanceURL: String, organization: String, expected: String)] = [
            (.github, "", "", "https://github.com/settings/personal-access-tokens/new?name=StackConnect&description=Read-only%20access%20for%20the%20StackConnect%20app&metadata=read&contents=read&pull_requests=read&actions=read"),
            (.gitlab, "", "", "https://gitlab.com/-/user_settings/personal_access_tokens?name=StackConnect&description=Read-only%20access%20for%20the%20StackConnect%20app&scopes=read_api"),
            (.gitlab, " git.example.com/api/v4/ ", "", "https://git.example.com/-/user_settings/personal_access_tokens?name=StackConnect&description=Read-only%20access%20for%20the%20StackConnect%20app&scopes=read_api"),
            (.gitlab, "https://code.example.org/gitlab", "", "https://code.example.org/gitlab/-/user_settings/personal_access_tokens?name=StackConnect&description=Read-only%20access%20for%20the%20StackConnect%20app&scopes=read_api"),
            (.azureDevOps, "", "northwind", "https://dev.azure.com/northwind/_usersSettings/tokens"),
            (.azureDevOps, "", "https://dev.azure.com/northwind/Trailhead", "https://dev.azure.com/northwind/_usersSettings/tokens"),
            (.azureDevOps, "", "", "https://dev.azure.com")
        ]

        for item in cases {
            let url = AccountWizardCodeHostHelp.tokenPageURL(for: item.host, instanceURL: item.instanceURL, organization: item.organization)
            XCTAssertEqual(url?.absoluteString, item.expected, "\(item.host) \(item.instanceURL) \(item.organization)")
            guard let url else { continue }

            let link = StackExternalLink(
                title: AccountWizardCodeHostHelp.tokenPageTitle(for: item.host),
                systemImage: "safari",
                destination: url,
                button: .tokenPage,
                screen: .accountWizardCredentials,
                copyButton: .copyTokenPage
            )
            XCTAssertEqual(link.copyText, item.expected, "The copied text is the link's address")
            XCTAssertEqual(link.copyText, item.host.tokenPageURL(
                instanceURL: CodeHostInput.normalizedInstanceURL(item.instanceURL),
                organization: CodeHostInput.normalizedOrganization(item.organization)
            )?.absoluteString)
        }
    }

    /// An unusable GitLab address (e.g. `http://`, refused) points the link,
    /// and the text copied, at gitlab.com's token page.
    func testAnUnusableGitLabAddressFallsBackToGitLabDotCom() {
        XCTAssertEqual(AccountWizardCodeHostHelp.tokenPageURL(for: .gitlab, instanceURL: "http://git.example.com", organization: "")?.absoluteString,
                       "https://gitlab.com/-/user_settings/personal_access_tokens?name=StackConnect&description=Read-only%20access%20for%20the%20StackConnect%20app&scopes=read_api",
                       "An unusable address falls back to gitlab.com, as the link does")
    }

    func testCopyTokenPageIsTrackedWithoutTheURL() {
        StackExternalLink.trackCopy(.copyTokenPage, on: .accountWizardCredentials, with: analytics)

        XCTAssertEqual(analytics.trackedEvents, [.buttonTap(.copyTokenPage, on: .accountWizardCredentials)])
        XCTAssertEqual(AnalyticsButton.copyTokenPage.rawValue, "copy_token_page")
    }

    func testTheExternalLinkHasNoCopyButtonByDefault() {
        let link = StackExternalLink(
            title: "Privacy Policy",
            systemImage: "hand.raised.fill",
            destination: ProjectLinks.privacyPolicy,
            button: .privacyPolicy,
            screen: .connectionGuide
        )
        XCTAssertNil(link.copyButton)
    }
}
