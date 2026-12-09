import XCTest
import StackProtocols
@testable import StackConnect

/// "Update Token" for an existing code host account (plan
/// `code-navigation.md`, phase 5): the reconnect engine keeps the token of
/// the same user / organization only and writes it to the Keychain; the
/// account detail offers it with `codeHostCIWrites`; the wizard copy and
/// token help follow the flag.
@MainActor
final class CodeHostUpdateTokenTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var factory: MockCodeHostProviderFactory!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github, user: .success(CodeHostUser(login: "octocat", displayName: "The Octocat")))
        factory = MockCodeHostProviderFactory(provider: provider)
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        factory = nil
        try await super.tearDown()
    }

    private func engine(for account: AccountModel, host: CodeHostKind = .github) -> CodeHostConnectionViewModel {
        CodeHostConnectionViewModel(host: host, reconnectAccount: account, storage: storage, keychain: keychain,
                                    analytics: analytics, providers: factory)
    }

    private func storeSnapshot(of account: AccountModel, login: String) async throws {
        let snapshot = CodeHostAccountSnapshot(accountId: account.id, user: CodeHostUser(login: login), watchedRepositoryIds: [])
        try await storage.save(snapshot, id: CodeHostAccountSnapshot.storageId(accountId: account.id))
    }

    // MARK: - Same owner

    func testATokenOfTheSameUserReplacesTheOneInTheKeychain() async throws {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        CodeHostCredentials(host: .github, token: "ghp_old").save(accountId: account.id, keychain: keychain)
        try await storeSnapshot(of: account, login: "OctoCat")
        let sut = engine(for: account)
        sut.uiState.token = "  ghp_new\n"

        let replaced = await sut.reconnect()

        XCTAssertTrue(replaced)
        XCTAssertEqual(CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.token, "ghp_new")
        XCTAssertEqual(sut.uiState.token, "", "No copy of the token stays in memory")
        XCTAssertNil(sut.uiState.validatedCredentials)
        XCTAssertEqual(analytics.results(of: .updateToken), [.success])
    }

    func testATokenOfAnotherUserIsRefusedAndTheOldOneKept() async throws {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        CodeHostCredentials(host: .github, token: "ghp_old").save(accountId: account.id, keychain: keychain)
        try await storeSnapshot(of: account, login: "mona")
        let sut = engine(for: account)
        sut.uiState.token = "ghp_other"

        let replaced = await sut.reconnect()

        XCTAssertFalse(replaced)
        XCTAssertEqual(CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.token, "ghp_old")
        XCTAssertTrue(sut.uiState.errorMessage?.contains("mona") == true)
        XCTAssertEqual(analytics.results(of: .updateToken), [.failure])
    }

    func testAnotherAzureOrganizationIsRefusedBeforeAnyCall() async {
        let account = CodeHostFixtures.account(.azureDevOps, id: "az-1")
        CodeHostCredentials(host: .azureDevOps, token: "old", organization: "northwind").save(accountId: account.id, keychain: keychain)
        let sut = engine(for: account, host: .azureDevOps)
        XCTAssertEqual(sut.uiState.organization, "northwind", "Prefilled")
        sut.uiState.token = "new"
        sut.uiState.organization = "southwind"

        let replaced = await sut.reconnect()

        XCTAssertFalse(replaced)
        XCTAssertTrue(factory.requestedCredentials.isEmpty, "The new token is never sent")
        XCTAssertTrue(sut.uiState.errorMessage?.contains("dev.azure.com/northwind") == true)
        XCTAssertEqual(CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.token, "old")
    }

    func testWithoutAKnownUserTheTokenIsAccepted() async {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        CodeHostCredentials(host: .github, token: "ghp_old").save(accountId: account.id, keychain: keychain)
        let sut = engine(for: account)
        sut.uiState.token = "ghp_new"

        let replaced = await sut.reconnect()

        XCTAssertTrue(replaced)
        XCTAssertEqual(CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.token, "ghp_new")
    }

    // MARK: - Account detail

    func testTheAccountDetailOffersUpdateTokenOnlyWithTheFlag() {
        let token = CodeHostFixtures.account(.github, id: "gh-1")
        let on = CodeCIFixtures.writesOn
        let off = CodeCIFixtures.writesOff

        XCTAssertTrue(SettingsAccountDetailViewModel.canUpdateToken(token, reconnectMethod: nil, featureFlags: on))
        XCTAssertFalse(SettingsAccountDetailViewModel.canUpdateToken(token, reconnectMethod: nil, featureFlags: off))
        XCTAssertFalse(SettingsAccountDetailViewModel.canUpdateToken(token, reconnectMethod: .accessToken, featureFlags: on),
                       "Already offered as the fix of a broken token")
        let appStore = AccountModel(id: "asc", name: "ASC", providerType: .apple, authMethod: .keyFile)
        XCTAssertFalse(SettingsAccountDetailViewModel.canUpdateToken(appStore, reconnectMethod: nil, featureFlags: on))
        let imported = AccountModel(id: "gh-2", name: "Octo", providerType: .github, origin: .imported, authMethod: .accessToken)
        XCTAssertFalse(SettingsAccountDetailViewModel.canUpdateToken(imported, reconnectMethod: nil, featureFlags: on))
    }

    // MARK: - Wizard copy

    func testTheWizardCaptionFollowsTheFlag() {
        XCTAssertEqual(AccountWizardCopy.accessTokenCaption(featureFlags: CodeCIFixtures.writesOff),
                       String(localized: "Read-only: StackConnect never changes anything on your repositories."))
        let on = AccountWizardCopy.accessTokenCaption(featureFlags: CodeCIFixtures.writesOn)
        XCTAssertEqual(on, "Read-only by default. Add CI write access only if you want to restart or run pipelines from the app.")
    }

    func testTheTokenHelpAddsTheOptionalWritePermissionWithTheFlag() {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let off = AccountWizardCodeHostHelp.permissions(for: host, featureFlags: CodeCIFixtures.writesOff)
            let on = AccountWizardCodeHostHelp.permissions(for: host, featureFlags: CodeCIFixtures.writesOn)
            XCTAssertEqual(on.count, off.count + 1, "\(host)")
            XCTAssertEqual(on.last?.text, AccountWizardCodeHostHelp.optionalWritePermission(for: host), "\(host)")
            XCTAssertFalse(off.contains { $0.text == AccountWizardCodeHostHelp.optionalWritePermission(for: host) }, "\(host)")
        }
        let gitlabOff = AccountWizardCodeHostHelp.permissions(for: .gitlab, featureFlags: CodeCIFixtures.writesOff)
        XCTAssertTrue(gitlabOff.contains { $0.text.contains("Nothing is ever changed") }, "OFF keeps the old copy")
        let gitlabOn = AccountWizardCodeHostHelp.permissions(for: .gitlab, featureFlags: CodeCIFixtures.writesOn)
        XCTAssertFalse(gitlabOn.contains { $0.text.contains("Nothing is ever changed") })
        XCTAssertTrue(AccountWizardCodeHostHelp.optionalWritePermission(for: .github).contains("repo"))
        XCTAssertTrue(AccountWizardCodeHostHelp.optionalWritePermission(for: .gitlab).contains("api"))
        XCTAssertTrue(AccountWizardCodeHostHelp.optionalWritePermission(for: .azureDevOps).contains("Read & execute"))
    }
}
