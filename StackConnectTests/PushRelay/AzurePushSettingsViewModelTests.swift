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

/// `CIPushSubscriptionManaging` over a real `CodeHostCIWebhookRegistrar`
/// (the Azure service hooks over a stub), for the errors it maps.
@MainActor
private final class RegistrarBackedSubscriptionService: CIPushSubscriptionManaging {
    private let registrar: CodeHostCIWebhookRegistrar

    init(registrar: CodeHostCIWebhookRegistrar) {
        self.registrar = registrar
    }

    func subscriptions() async -> [CIPushSubscription] { [] }

    func enable(repository: CodeRepository, account: AccountModel, scope: CIPushScope) async throws -> CIPushSubscription {
        try await registrar.register(repository: repository, account: account, scope: scope, events: PushWebhookEvents.AzureDevOps.all)
    }

    func disable(_ subscription: CIPushSubscription, account: AccountModel?) async throws {
        try await registrar.unregister(subscription, account: account)
    }

    func removeAll(of account: AccountModel, repositories: [CodeRepository]) async -> PushHookRemovalReport { .none }
    func syncWebhookEvents() async {}
    func applyAlertPreferences(_ preferences: PushAlertPreferences) async {}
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
        XCTAssertNil(row(sut)?.permissionRequest, "Token scopes are the person's own fix: no Ask an Admin")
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

    /// Turning off without "Delete subscriptions": the repository is off, the
    /// row says what stayed on Azure DevOps and offers "Ask an Admin", not
    /// Retry.
    func testTurningOffWithSubscriptionsLeftOnAzureShowsItOnTheRowOff() async throws {
        service.items = [CIPushSubscription(accountId: azure.id, host: .azureDevOps, repositoryId: repositoryId,
                                            repositoryName: "fabrikam/Fabrikam/app", scope: .mine, hookId: "hook-1",
                                            hookURL: "https://relay.test/ci/azure/hook-1", enabledAt: Date(),
                                            externalId: "repo-guid", externalProjectId: "project-guid")]
        service.disableError = .subscriptionsLeftOnHost(.azureDevOps)
        let sut = await makeViewModel()

        await sut.setEnabled(false, repositoryId: repositoryId, accountId: azure.id)

        XCTAssertEqual(row(sut)?.isOn, false)
        XCTAssertEqual(row(sut)?.errorMessage, CIWebhookError.subscriptionsLeftOnHost(.azureDevOps).message)
        XCTAssertNil(row(sut)?.failedAction, "Retrying can't help: a project admin can")
        XCTAssertNotNil(row(sut)?.permissionRequest)
    }

    // MARK: - Delete permission

    /// Regression: without the project's "Delete subscriptions", turning a
    /// repository on was refused (an orange error with Retry). It is now
    /// turned on, with a note instead of an error.
    func testTurningOnWithoutTheDeletePermissionTurnsItOnWithANote() async throws {
        transport.grantedTokens = ["read-only"]
        service.enableMissingDeletePermission = true
        let sut = await makeViewModel()

        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)

        let turnedOn = try XCTUnwrap(row(sut))
        XCTAssertTrue(turnedOn.isOn, "The toggle ends on")
        XCTAssertTrue(turnedOn.showsDeletePermissionWarning)
        XCTAssertNil(turnedOn.errorMessage, "A note, not an error")
        XCTAssertNil(turnedOn.failedAction, "No Retry")
        XCTAssertNil(turnedOn.permissionRequest)
        XCTAssertEqual(analytics.actions(of: .enableCIPush).first?.parameters["result"], .string("success"))
        XCTAssertFalse(PushSettingsCopy.missingDeletePermissionWarning.isEmpty)
    }

    func testTheNoteShowsForARepositoryAlreadyOnWithoutTheDeletePermission() async {
        var subscription = CIPushSubscription(accountId: azure.id, host: .azureDevOps, repositoryId: repositoryId,
                                              repositoryName: "fabrikam/Fabrikam/app", scope: .mine, hookId: "hook-1",
                                              hookURL: "https://relay.test/ci/azure/hook-1", enabledAt: Date(),
                                              externalId: "repo-guid", externalProjectId: "project-guid")
        subscription.missingDeletePermission = true
        service.items = [subscription]

        let sut = await makeViewModel()

        XCTAssertEqual(row(sut)?.showsDeletePermissionWarning, true)
        XCTAssertNil(row(sut)?.errorMessage)
    }

    func testTurningOffClearsTheNote() async throws {
        transport.grantedTokens = ["read-only"]
        service.enableMissingDeletePermission = true
        let sut = await makeViewModel()
        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)

        await sut.setEnabled(false, repositoryId: repositoryId, accountId: azure.id)

        XCTAssertEqual(row(sut)?.isOn, false)
        XCTAssertEqual(row(sut)?.showsDeletePermissionWarning, false)
        XCTAssertNil(row(sut)?.errorMessage)
    }

    func testNoNoteWithTheDeletePermission() async throws {
        transport.grantedTokens = ["read-only"]
        let sut = await makeViewModel()

        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)

        XCTAssertEqual(row(sut)?.isOn, true)
        XCTAssertEqual(row(sut)?.showsDeletePermissionWarning, false)
    }

    /// Over the real registrar: refused deletes when turning off are no error.
    func testTurningOffWithRefusedDeletesOverTheRegistrarLeavesNoError() async throws {
        let azureTransport = StubCodeHostTransport()
        let path = "/fabrikam/_apis/hooks/subscriptions"
        let hookURL = "https://relay.test/ci/azure/hook-1"
        azureTransport.on(path, method: "GET",
                          body: #"{"count":1,"value":[{"id":"a","eventType":"git.push","status":"enabled","consumerInputs":{"url":"\#(hookURL)"}}]}"#)
        azureTransport.on(path + "/a", method: "DELETE", status: 403, body: #"{"message":"denied"}"#)
        saveToken("azpat")
        let registrar = CodeHostCIWebhookRegistrar(relay: relay, providers: LiveCodeHostProviderFactory(transport: azureTransport),
                                                   keychain: keychain, storage: storage)
        let backed = RegistrarBackedSubscriptionService(registrar: registrar)
        let subscription = CIPushSubscription(accountId: azure.id, host: .azureDevOps, repositoryId: repositoryId,
                                              repositoryName: "fabrikam/Fabrikam/app", scope: .mine, hookId: "hook-1",
                                              hookURL: hookURL, enabledAt: Date(), externalId: "repo-guid",
                                              externalProjectId: "project-guid", missingDeletePermission: true)

        try await backed.disable(subscription, account: azure)

        XCTAssertEqual(relay.deletedHookIds, ["hook-1"], "The relay hook goes: Azure disables the subscription on its next delivery")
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

    // MARK: - Project permission

    /// Regression: the scope probe passed (Full access token), then Azure
    /// refused the subscription (403: the user lacks the service hook
    /// permissions in the project). The row says so, naming View, Edit and
    /// Delete subscriptions (on a device, Edit alone still answered 403); no
    /// token sheet; the subscription made before and the new relay hook are
    /// rolled back.
    func testACreateRefusedAfterTheProbeShowsTheProjectPermissionAndNoTokenSheet() async throws {
        let subscriptionsPath = "/fabrikam/_apis/hooks/subscriptions"
        let hooks = StubCodeHostTransport()
        hooks.on(subscriptionsPath, method: "GET", body: #"{"count":0,"value":[]}"#)
        hooks.on("/fabrikam/_apis/hooks/consumers/webHooks/actions/httpRequest", method: "GET",
                 body: #"{"inputDescriptors":[{"id":"basicAuthUsername"},{"id":"basicAuthPassword"}]}"#)
        hooks.on("/fabrikam/Fabrikam/_apis/git/repositories/repo-guid", method: "GET",
                 body: #"{"id":"repo-guid","name":"app","defaultBranch":"refs/heads/main","project":{"id":"PROJECT-GUID","name":"Fabrikam"}}"#)
        hooks.on("/fabrikam/_apis/connectionData", method: "GET", body: #"{"authenticatedUser":{"id":"user-guid"}}"#)
        hooks.on(subscriptionsPath, method: "POST", body: #"{"id":"sub-run","eventType":"ms.vss-pipelines.run-state-changed-event"}"#,
                 bodyContains: #""eventType":"ms.vss-pipelines.run-state-changed-event""#)
        hooks.on(subscriptionsPath, method: "POST", status: 403, body: #"{"message":"denied"}"#)
        hooks.on(subscriptionsPath + "/sub-run", method: "DELETE", status: 204, body: "")
        relay.hookToReturn = PushRelayHook(hookId: "hook-1", url: "https://relay.test/ci/azure/hook-1", secret: "whsec")
        let providers = LiveCodeHostProviderFactory(transport: hooks)
        let registrar = CodeHostCIWebhookRegistrar(relay: relay, providers: providers, keychain: keychain, storage: storage)
        let sut = PushSettingsViewModel(host: .azureDevOps, storage: storage, keychain: keychain,
                                        service: RegistrarBackedSubscriptionService(registrar: registrar), relay: relay,
                                        providers: providers, analytics: analytics, areActivitiesEnabled: { true },
                                        notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                        showsOwnerId: false)
        await sut.load()

        await sut.setEnabled(true, repositoryId: repositoryId, accountId: azure.id)

        XCTAssertFalse(sut.uiState.tokenFlow.isShowingSheet, "The token has the scope: no \"This Token Only Reads\" sheet")
        XCTAssertFalse(sut.uiState.tokenFlow.isShowingTokenUpdate)
        XCTAssertNil(sut.uiState.tokenAccount)
        XCTAssertEqual(row(sut)?.isOn, false)
        XCTAssertEqual(row(sut)?.errorMessage, CIWebhookError.missingProjectPermission(.azureDevOps).message)
        XCTAssertNotEqual(row(sut)?.errorMessage, PushSettingsCopy.missingPushScopes(.azureDevOps))
        XCTAssertEqual(row(sut)?.permissionRequest,
                       CodeHostPermissionRequest(kind: .manageWebhooks, host: .azureDevOps, repositoryPath: "fabrikam/Fabrikam/app"),
                       "Only a project admin grants the service hook permissions: Ask an Admin")
        let message = try XCTUnwrap(row(sut)?.errorMessage)
        for permission in ["View subscriptions", "Edit subscriptions", "Delete subscriptions"] {
            XCTAssertTrue(message.contains(permission), "\(permission): \(message)")
        }
        let adminText = PermissionRequestMessage.make(try XCTUnwrap(row(sut)?.permissionRequest)).text
        for permission in ["View subscriptions", "Edit subscriptions", "Delete subscriptions"] {
            XCTAssertTrue(adminText.contains(permission), "Ask an Admin text, \(permission): \(adminText)")
        }
        XCTAssertEqual(row(sut)?.failedAction, .enable(.mine))
        let deleted = hooks.requests.filter { $0.httpMethod == "DELETE" }.compactMap { $0.url?.lastPathComponent }
        XCTAssertEqual(deleted, ["sub-run"], "The subscription created before the refusal is rolled back")
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"], "The relay hook created just now goes")
        let event = try XCTUnwrap(analytics.actions(of: .enableCIPush).last)
        XCTAssertEqual(event.parameters["result"], .string("failure"))
        XCTAssertEqual(event.parameters["error_category"], .string(AnalyticsErrorCategory.forbidden.rawValue))
    }
}
