import XCTest
@testable import StackConnect

/// Azure DevOps over a token-aware stub: the service hook list answers 200
/// for the tokens that carry the push scopes, 401 for the others.
private final class TokenScopedTransport: CodeHostHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _grantedTokens: Set<String> = []
    private var _failureStatus: Int?
    private var _tokens: [String] = []

    var grantedTokens: Set<String> {
        get { lock.withLock { _grantedTokens } }
        set { lock.withLock { _grantedTokens = newValue } }
    }

    /// Every request answers this status (an outage).
    var failureStatus: Int? {
        get { lock.withLock { _failureStatus } }
        set { lock.withLock { _failureStatus = newValue } }
    }

    /// The token of every request, in order.
    var tokens: [String] { lock.withLock { _tokens } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let header = request.value(forHTTPHeaderField: "Authorization") ?? ""
        let encoded = header.replacingOccurrences(of: "Basic ", with: "")
        let token = Data(base64Encoded: encoded).map { String(decoding: $0, as: UTF8.self) }.map { String($0.dropFirst()) } ?? ""
        let status: Int = lock.withLock {
            _tokens.append(token)
            return _failureStatus ?? (_grantedTokens.contains(token) ? 200 : 401)
        }
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                                     headerFields: ["Content-Type": "application/json"]))
        return (Data(#"{"count":0,"value":[]}"#.utf8), response)
    }
}

/// Settings › Push › Azure DevOps (`PushSettingsViewModel` for
/// `.azureDevOps`): turning a repository on first checks the token's push
/// scopes; without them nothing is turned on and the "This Token Only
/// Reads" sheet offers "Update Token" (the account's token wizard); once it
/// closes the scopes are checked again with the new token and the
/// repository is turned on. The toggles Azure sends no alert for hide.
@MainActor
final class AzurePushSettingsViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var relay: MockPushRelayClient!
    private var service: MockCIPushSubscriptionService!
    private var analytics: MockAnalyticsTracker!
    private var transport: TokenScopedTransport!
    private let azure = CodeHostFixtures.account(.azureDevOps, id: "az.1")
    private let repositoryId = "azureDevOps:fabrikam/Fabrikam/app"

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        relay = MockPushRelayClient()
        service = MockCIPushSubscriptionService()
        service.relay = relay
        analytics = MockAnalyticsTracker()
        transport = TokenScopedTransport()
        try await storage.save(azure, id: azure.id)
        let repository = CodeHostFixtures.repository(.azureDevOps, path: "fabrikam/Fabrikam/app", id: "repo-guid")
        try await storage.save(CodeRepositoryListCache(accountId: azure.id, repositories: [repository], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: azure.id))
        saveToken("read-only")
    }

    private func saveToken(_ token: String) {
        CodeHostCredentials(host: .azureDevOps, token: token, organization: "fabrikam").save(accountId: azure.id, keychain: keychain)
    }

    private func makeViewModel() async -> PushSettingsViewModel {
        let sut = PushSettingsViewModel(host: .azureDevOps, storage: storage, keychain: keychain, service: service, relay: relay,
                                        providers: LiveCodeHostProviderFactory(transport: transport), analytics: analytics,
                                        areActivitiesEnabled: { true },
                                        notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                        showsOwnerId: false)
        await sut.load()
        return sut
    }

    private func row(_ sut: PushSettingsViewModel) -> PushSettingsRepositoryRow? {
        sut.uiState.accounts.first?.repositories.first { $0.id == repositoryId }
    }

    /// "Update Token" on the sheet, then the sheet goes away: the wizard opens.
    private func tapUpdateToken(_ sut: PushSettingsViewModel) {
        sut.closeTokenSheet(updateToken: true)
        // SwiftUI writes `false` through the binding too: ignored.
        sut.closeTokenSheet(updateToken: false)
        sut.tokenSheetDidDismiss()
    }

    // MARK: - Screen

    func testTheAzureScreenListsItsAccountsAndHidesWhatAzureNeverSends() async {
        let sut = await makeViewModel()

        XCTAssertEqual(sut.uiState.host, .azureDevOps)
        XCTAssertEqual(sut.uiState.accounts.map(\.id), [azure.id])
        XCTAssertEqual(sut.uiState.shownCategories(of: .releasesAndSecurity), [.release], "No security alerts on Azure DevOps")
        XCTAssertEqual(sut.uiState.shownCategories(of: .deployments), [.deploymentApproval], "No deployment alerts on Azure DevOps")
        XCTAssertEqual(sut.uiState.shownCategories(of: .pullRequests), PushAlertCategoryGroup.pullRequests.categories)
    }

    // MARK: - Scopes

    func testATokenWithThePushScopesTurnsTheRepositoryOnAndIsCheckedOnce() async throws {
        transport.grantedTokens = ["read-only"]
        let sut = await makeViewModel()

        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)

        XCTAssertEqual(service.enableCalls.map(\.repositoryId), [repositoryId])
        XCTAssertEqual(row(sut)?.isOn, true)
        XCTAssertFalse(sut.uiState.tokenFlow.isShowingSheet)
        let event = try XCTUnwrap(analytics.actions(of: .enableCIPush).first)
        XCTAssertEqual(event.parameters["screen_name"], .string("push_settings_azure_devops"))
        XCTAssertEqual(event.parameters["kind"], .string(ProviderType.azureDevOps.rawValue))

        await sut.setEnabled(false, repositoryId: repositoryId, accountId: azure.id)
        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)

        XCTAssertEqual(transport.tokens.count, 1, "Checked once per account")
    }

    func testMissingScopesShowTheSheetAndTurnNothingOn() async throws {
        let sut = await makeViewModel()

        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)

        XCTAssertTrue(service.enableCalls.isEmpty, "Nothing is registered with a token that can't manage service hooks")
        XCTAssertTrue(sut.uiState.tokenFlow.isShowingSheet)
        XCTAssertEqual(sut.uiState.tokenAccount?.id, azure.id)
        XCTAssertEqual(row(sut)?.isOn, false)
        XCTAssertNil(row(sut)?.inFlight)
        let event = try XCTUnwrap(analytics.actions(of: .enableCIPush).first)
        XCTAssertEqual(event.parameters["result"], .string("failure"))
        XCTAssertEqual(event.parameters["error_category"], .string(AnalyticsErrorCategory.forbidden.rawValue))
    }

    func testTheSheetNamesTheScopesToAdd() {
        let message = CodeWritePurpose.push.readOnlyMessage(.azureDevOps)
        XCTAssertTrue(message.contains("Service Hooks"), message)
        XCTAssertTrue(message.contains("Build"), message)
        XCTAssertEqual(CodeWritePurpose.push.writePermission(.azureDevOps), "Service Hooks: Read & write · Build: Read & execute")
        XCTAssertFalse(message.lowercased().contains("relay"), "No infrastructure in the copy")
        XCTAssertFalse(PushSettingsCopy.missingPushScopes(.azureDevOps).lowercased().contains("relay"))
    }

    func testUpdateTokenChecksTheNewTokenAndTurnsTheRepositoryOn() async throws {
        let sut = await makeViewModel()
        await sut.setScope(.all, repositoryId: repositoryId, accountId: azure.id)
        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)
        tapUpdateToken(sut)
        XCTAssertTrue(sut.uiState.tokenFlow.isShowingTokenUpdate, "The account's token wizard opens")

        // The wizard stores the pasted token in the Keychain.
        saveToken("with-hooks")
        transport.grantedTokens = ["with-hooks"]
        await sut.tokenUpdateDidFinish()
        // The cover's binding reports the close as well: ignored.
        await sut.tokenUpdateDidFinish()

        XCTAssertFalse(sut.uiState.tokenFlow.isShowingTokenUpdate)
        XCTAssertNil(sut.uiState.tokenAccount)
        XCTAssertEqual(service.enableCalls.map(\.repositoryId), [repositoryId], "Turned on once")
        XCTAssertEqual(service.enableCalls.map(\.scope), [.all], "With the scope picked before")
        XCTAssertEqual(row(sut)?.isOn, true)
        XCTAssertEqual(transport.tokens, ["read-only", "with-hooks"], "Checked again with the new token")
    }

    func testATokenStillWithoutTheScopesLeavesTheRepositoryOffWithRetry() async throws {
        let sut = await makeViewModel()
        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)
        tapUpdateToken(sut)

        saveToken("still-read-only")
        await sut.tokenUpdateDidFinish()

        XCTAssertTrue(service.enableCalls.isEmpty)
        XCTAssertEqual(row(sut)?.errorMessage, PushSettingsCopy.missingPushScopes(.azureDevOps))
        XCTAssertEqual(row(sut)?.failedAction, .enable(.mine))

        transport.grantedTokens = ["still-read-only"]
        await sut.retry(repositoryId: repositoryId, accountId: azure.id)

        XCTAssertEqual(service.enableCalls.map(\.repositoryId), [repositoryId], "Retry checks the scopes again")
        XCTAssertNil(row(sut)?.errorMessage)
    }

    func testNotNowLeavesTheRepositoryOffWithTheScopesToAdd() async {
        let sut = await makeViewModel()
        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)

        sut.closeTokenSheet(updateToken: false)
        sut.tokenSheetDidDismiss()

        XCTAssertFalse(sut.uiState.tokenFlow.isShowingSheet)
        XCTAssertFalse(sut.uiState.tokenFlow.isShowingTokenUpdate)
        XCTAssertEqual(row(sut)?.errorMessage, PushSettingsCopy.missingPushScopes(.azureDevOps))
        XCTAssertTrue(service.enableCalls.isEmpty)
    }

    func testAScopeCheckThatFailsShowsOnTheRowWithRetry() async {
        transport.failureStatus = 503
        let sut = await makeViewModel()

        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)

        XCTAssertTrue(service.enableCalls.isEmpty)
        XCTAssertFalse(sut.uiState.tokenFlow.isShowingSheet, "An outage isn't a missing scope")
        XCTAssertNotNil(row(sut)?.errorMessage)
        XCTAssertEqual(row(sut)?.failedAction, .enable(.mine))
    }

    func testTurningOffNeverChecksTheScopes() async throws {
        service.items = [CIPushSubscription(accountId: azure.id, host: .azureDevOps, repositoryId: repositoryId,
                                            repositoryName: "fabrikam/Fabrikam/app", scope: .mine, hookId: "hook-1",
                                            hookURL: "https://relay.test/ci/azure/hook-1", enabledAt: Date(),
                                            externalId: "repo-guid", externalProjectId: "project-guid")]
        let sut = await makeViewModel()

        await sut.setEnabled(false, repositoryId: repositoryId, accountId: azure.id)

        XCTAssertEqual(service.disableCalls, [repositoryId])
        XCTAssertTrue(transport.tokens.isEmpty, "Reading and turning off work with any token")
    }

    func testGitHubIsNeverChecked() async throws {
        let github = CodeHostFixtures.account(.github, id: "gh.1")
        try await storage.save(github, id: github.id)
        try await storage.save(CodeRepositoryListCache(accountId: github.id, repositories: [CodeHostFixtures.repository(.github, path: "octo/app")],
                                                       fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: github.id))
        CodeHostCredentials(host: .github, token: "ghp").save(accountId: github.id, keychain: keychain)
        let sut = PushSettingsViewModel(host: .github, storage: storage, keychain: keychain, service: service, relay: relay,
                                        providers: LiveCodeHostProviderFactory(transport: transport), analytics: analytics,
                                        areActivitiesEnabled: { true },
                                        notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                        showsOwnerId: false)
        await sut.load()

        await sut.setEnabled(true, repositoryId: "github:octo/app", accountId: github.id)

        XCTAssertEqual(service.enableCalls.map(\.repositoryId), ["github:octo/app"])
        XCTAssertTrue(transport.tokens.isEmpty)
    }
}
