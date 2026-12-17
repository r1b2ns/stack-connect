import XCTest
import StackProtocols
@testable import StackConnect

/// "Update Token" for an existing code host account (plan
/// `code-navigation.md`, phase 5): the reconnect engine keeps the token of
/// the same user / organization only and writes it to the Keychain; the
/// account detail offers it; the wizard copy and token help (the Feed line
/// follows `codeFeed`).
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

    func testTheAccountDetailOffersUpdateTokenForAWorkingCodeHostToken() {
        let token = CodeHostFixtures.account(.github, id: "gh-1")

        XCTAssertTrue(SettingsAccountDetailViewModel.canUpdateToken(token, reconnectMethod: nil),
                      "CI writes, reviews and merges need the write scope")
        XCTAssertFalse(SettingsAccountDetailViewModel.canUpdateToken(token, reconnectMethod: .accessToken),
                       "Already offered as the fix of a broken token")
        let appStore = AccountModel(id: "asc", name: "ASC", providerType: .apple, authMethod: .keyFile)
        XCTAssertFalse(SettingsAccountDetailViewModel.canUpdateToken(appStore, reconnectMethod: nil))
        let imported = AccountModel(id: "gh-2", name: "Octo", providerType: .github, origin: .imported, authMethod: .accessToken)
        XCTAssertFalse(SettingsAccountDetailViewModel.canUpdateToken(imported, reconnectMethod: nil))
    }

    // MARK: - Wizard copy

    private let feedOff = FeatureFlags.testing([:])
    private let feedOn = FeatureFlags.testing([.codeFeed: true])

    func testTheWizardCaptionOffersOptionalWriteAccess() {
        XCTAssertEqual(AccountWizardCopy.accessTokenCaption,
                       "Read-only by default. Add write access only if you want to run pipelines, review or merge pull requests from the app.")
    }

    func testTheTokenHelpListsTheOptionalWritePermissions() {
        for host in [CodeHostKind.github, .azureDevOps] {
            let lines = AccountWizardCodeHostHelp.permissions(for: host, featureFlags: feedOff).map(\.text)
            XCTAssertEqual(Array(lines.suffix(4)), [
                AccountWizardCodeHostHelp.optionalWritePermission(for: host),
                AccountWizardCodeHostHelp.optionalReviewPermission(for: host),
                AccountWizardCodeHostHelp.optionalIssuesPermission(for: host),
                AccountWizardCodeHostHelp.optionalDiscoveryPermission(for: host)
            ], "\(host)")
        }
        // GitLab: the api scope covers every write, one line.
        let gitlabWrite = AccountWizardCodeHostHelp.optionalWritePermission(for: .gitlab)
        XCTAssertEqual(AccountWizardCodeHostHelp.optionalReviewPermission(for: .gitlab), gitlabWrite)
        let gitlab = AccountWizardCodeHostHelp.permissions(for: .gitlab, featureFlags: feedOff).map(\.text)
        XCTAssertEqual(gitlab.filter { $0 == gitlabWrite }.count, 1)
        XCTAssertFalse(gitlab.contains { $0.contains("Nothing is ever changed") })
        XCTAssertTrue(gitlabWrite.contains("api") && gitlabWrite.contains("Developer") && gitlabWrite.contains("Maintainer"))
        XCTAssertTrue(AccountWizardCodeHostHelp.optionalWritePermission(for: .github).contains("repo"))
        XCTAssertTrue(AccountWizardCodeHostHelp.optionalWritePermission(for: .azureDevOps).contains("Read & execute"))
        let github = AccountWizardCodeHostHelp.optionalReviewPermission(for: .github)
        XCTAssertTrue(github.contains("Pull requests") && github.contains("Contents") && github.contains("repo"))
        XCTAssertTrue(github.contains("Workflows") && github.contains("workflow scope"), "Merging workflow changes needs Workflows")
        XCTAssertTrue(AccountWizardCodeHostHelp.optionalReviewPermission(for: .azureDevOps).contains("Code with Read & write"))
    }

    func testTheTokenHelpAddsTheFeedLineWithItsFlag() {
        let github = AccountWizardCodeHostHelp.permissions(for: .github, featureFlags: feedOn).map(\.text)
        XCTAssertEqual(github.last, AccountWizardCodeHostHelp.optionalFeedPermission(for: .github))
        XCTAssertTrue(github.contains { $0.contains("Issues with read and write access") })
        XCTAssertTrue(github.contains { $0.contains("Starring") && $0.contains("Watching") && $0.contains("Administration") })
        XCTAssertTrue(github.contains { $0.contains("notifications scope") })
        let withoutFeed = AccountWizardCodeHostHelp.permissions(for: .github, featureFlags: feedOff).map(\.text)
        XCTAssertEqual(withoutFeed.count, github.count - 1)

        let azure = AccountWizardCodeHostHelp.permissions(for: .azureDevOps, featureFlags: feedOn).map(\.text)
        XCTAssertNil(AccountWizardCodeHostHelp.optionalFeedPermission(for: .azureDevOps), "Azure DevOps' Feed only reads: no line")
        XCTAssertEqual(azure.last, AccountWizardCodeHostHelp.optionalDiscoveryPermission(for: .azureDevOps))
        XCTAssertTrue(azure.contains { $0.contains("Work Items with Read & write") })
        XCTAssertTrue(azure.contains { $0.contains("Code with Read, write & manage") })
    }

    func testTheReadLinesListIssuesAndWorkItems() {
        let github = AccountWizardCodeHostHelp.permissions(for: .github, featureFlags: feedOff).map(\.text)
        XCTAssertTrue(github.contains("Read-only permissions: Metadata, Contents, Pull requests, Actions and Issues."))
        let gitlab = AccountWizardCodeHostHelp.permissions(for: .gitlab, featureFlags: feedOff).map(\.text)
        XCTAssertTrue(gitlab.contains("It reads projects, pipelines, merge requests, issues, releases and To-Dos."))
        let azure = AccountWizardCodeHostHelp.permissions(for: .azureDevOps, featureFlags: feedOff).map(\.text)
        XCTAssertTrue(azure.contains("Read scopes: Code, Build, Work Items, and Project and Team."))
    }

    func testTheMissingScopeMessageNamesIssuesOrWorkItems() {
        XCTAssertTrue(CodeHostError.missingScope.message(host: .github).contains("issues"))
        XCTAssertTrue(CodeHostError.missingScope.message(host: .gitlab).contains("issues"))
        XCTAssertTrue(CodeHostError.missingScope.message(host: .azureDevOps).contains("work items"))
    }
}
