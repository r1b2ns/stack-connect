import XCTest
@testable import StackConnect

/// Settings › Push › GitHub (`PushSettingsViewModel`): Live Activities off, the relay
/// status (not registered, not allowlisted, ready), the repositories of the
/// GitHub accounts (watched first) and the toggles.
@MainActor
final class PushSettingsViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var relay: MockPushRelayClient!
    private var service: MockCIPushSubscriptionService!
    private var analytics: MockAnalyticsTracker!
    private let github = CodeHostFixtures.account(.github, id: "gh.1")
    private var notificationCenter = StubNotificationAuthorizationCenter(status: .authorized)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        relay = MockPushRelayClient()
        service = MockCIPushSubscriptionService()
        service.relay = relay
        analytics = MockAnalyticsTracker()
        try await storage.save(github, id: github.id)
        let older = CodeHostFixtures.repository(.github, path: "octo/older")
        var newest = CodeHostFixtures.repository(.github, path: "octo/newest")
        newest.lastActivityAt = Date(timeIntervalSince1970: 1_900_000_000)
        let watched = CodeHostFixtures.repository(.github, path: "octo/watched")
        try await storage.save(CodeRepositoryListCache(accountId: github.id, repositories: [older, newest, watched], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: github.id))
        try await storage.save(CodeHostAccountSnapshot(accountId: github.id, watchedRepositoryIds: [watched.id]),
                               id: CodeHostAccountSnapshot.storageId(accountId: github.id))
    }

    private var access: MockPushAccessResolver!

    private func makeViewModel(activitiesEnabled: Bool = true, showsOwnerId: Bool = true,
                               accountScope: String? = nil) -> PushSettingsViewModel {
        if access == nil { access = MockPushAccessResolver() }
        return PushSettingsViewModel(storage: storage, keychain: keychain, service: service, relay: relay, access: access,
                              providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .github)),
                              analytics: analytics, areActivitiesEnabled: { activitiesEnabled },
                              notificationAuthorization: notificationCenter, showsOwnerId: showsOwnerId,
                              accountScope: accountScope)
    }

    // MARK: - Header and status

    func testLiveActivitiesDisabledIsShown() async {
        let sut = makeViewModel(activitiesEnabled: false)

        await sut.load()

        XCTAssertFalse(sut.uiState.areActivitiesEnabled)
    }

    func testNotRegisteredBeforeTheFirstRepository() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.status, .notRegistered)
    }

    func testNotAllowlistedShowsTheOwnerId() async {
        relay.identity = .fixture
        relay.status = PushRelayDeviceStatus(ownerId: "owner-1", deviceId: "device-1", environment: .sandbox,
                                             canPush: false, hasPushToStartToken: true)
        let sut = makeViewModel(showsOwnerId: true)

        await sut.load()

        XCTAssertEqual(sut.uiState.status, .subscriptionRequired(ownerId: "owner-1"))
        XCTAssertTrue(sut.uiState.showsOwnerId)
    }

    // MARK: - Subscription (push-billing A3)

    func testSubscribedButNotLinkedShowsActivatingAndRetries() async {
        relay.identity = .fixture
        relay.status = .fixture(canPush: false)
        access = MockPushAccessResolver()
        access.blockedStatus = .activating(isRetrying: false)
        let sut = makeViewModel()
        await sut.load()
        XCTAssertEqual(sut.uiState.status, .activating(isRetrying: false))

        relay.status = .fixture(canPush: true)
        await sut.retryActivation()

        XCTAssertEqual(sut.uiState.status, .ready)
        XCTAssertEqual(access.statusReads, 2, "The retry reads the status again")
    }

    func testRetryActivationDoesNothingOutsideTheActivatingState() async {
        relay.identity = .fixture
        let sut = makeViewModel()
        await sut.load()

        await sut.retryActivation()

        XCTAssertEqual(sut.uiState.status, .ready)
    }

    func testSeePlansBuildsTheSubscriptionFlow() async {
        let sut = makeViewModel()

        let request = await sut.subscriptionFlowRequest()

        XCTAssertEqual(request.context.origin, .pushSettings)
        XCTAssertEqual(access.flowRequests, 1)
    }

    func testLapsedSubscriptionShowsThePromptAndOpensTheRemovalScreen() async {
        relay.identity = .fixture
        relay.status = .fixture(canPush: false)
        access = MockPushAccessResolver()
        access.prompt = PushSettingsLapsePrompt(lapsedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let sut = makeViewModel()
        await sut.load()
        XCTAssertNotNil(sut.uiState.lapsePrompt)

        await sut.answerLapsePrompt(removeWebhooks: true)

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertNotNil(sut.uiState.webhookRemoval)
        XCTAssertTrue(sut.uiState.webhookRemoval?.remover === access.webhooks, "The removal screen runs the resolver's remover")
        XCTAssertEqual(access.webhooks.calls, 0, "Nothing is removed before the screen runs")

        await sut.webhookRemovalClosed()

        XCTAssertNil(sut.uiState.webhookRemoval)
    }

    func testKeepingTheWebhooksRemovesNothing() async {
        relay.identity = .fixture
        relay.status = .fixture(canPush: false)
        access = MockPushAccessResolver()
        access.prompt = PushSettingsLapsePrompt(lapsedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let sut = makeViewModel()
        await sut.load()

        await sut.answerLapsePrompt(removeWebhooks: false)

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertNil(sut.uiState.webhookRemoval, "Keep never opens the removal screen")
        XCTAssertEqual(access.webhooks.calls, 0)
    }

    func testOwnerIdIsHiddenOutsideDebug() async {
        let sut = makeViewModel(showsOwnerId: false)

        XCTAssertFalse(sut.uiState.showsOwnerId)
    }

    func testAllowlistedDeviceIsReady() async {
        relay.identity = .fixture
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.status, .ready)
    }

    func testRelayFailureIsUnavailable() async {
        relay.identity = .fixture
        relay.statusError = .server(statusCode: 500)
        let sut = makeViewModel()

        await sut.load()

        guard case .unavailable(let message) = sut.uiState.status else {
            return XCTFail("Expected unavailable, got \(sut.uiState.status)")
        }
        XCTAssertFalse(message.isEmpty)
    }

    // MARK: - Repositories

    func testRepositoriesWatchedFirstThenMostRecent() async {
        let sut = makeViewModel()

        await sut.load()

        let section = try? XCTUnwrap(sut.uiState.accounts.first)
        XCTAssertEqual(section?.repositories.map(\.repository.fullPath), ["octo/watched", "octo/newest", "octo/older"])
        XCTAssertEqual(section?.repositories.map(\.isWatched), [true, false, false])
        XCTAssertEqual(section?.repositories.map(\.isOn), [false, false, false])
        XCTAssertEqual(section?.repositories.map(\.scope), [.mine, .mine, .mine], "My runs by default")
    }

    func testSubscriptionsShowOnWithTheirScope() async {
        service.items = [.fixture(accountId: github.id, path: "octo/older", scope: .all)]
        let sut = makeViewModel()

        await sut.load()

        let row = sut.uiState.accounts.first?.repositories.first { $0.repository.fullPath == "octo/older" }
        XCTAssertEqual(row?.isOn, true)
        XCTAssertEqual(row?.scope, .all)
    }

    func testOnlyGitHubAccountsListRepositories() async throws {
        try await storage.save(CodeHostFixtures.account(.gitlab, id: "gl.1"), id: "gl.1")
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [github.id], "GitLab is a coming soon row on Settings › Push")
    }

    // MARK: - GitLab screen

    func testTheGitLabScreenListsTheGitLabAccountsOnly() async throws {
        let gitlab = CodeHostFixtures.account(.gitlab, id: "gl.1")
        try await storage.save(gitlab, id: gitlab.id)
        let project = CodeHostFixtures.repository(.gitlab, path: "group/app", id: "15")
        try await storage.save(CodeRepositoryListCache(accountId: gitlab.id, repositories: [project], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: gitlab.id))
        let sut = PushSettingsViewModel(host: .gitlab, storage: storage, keychain: keychain, service: service, relay: relay,
                                        providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .gitlab)),
                                        analytics: analytics, areActivitiesEnabled: { true },
                                        notificationAuthorization: notificationCenter, showsOwnerId: false)

        await sut.load()

        XCTAssertEqual(sut.uiState.host, .gitlab)
        XCTAssertEqual(sut.uiState.accounts.map(\.id), [gitlab.id])
        XCTAssertEqual(sut.uiState.accounts.first?.repositories.map(\.id), ["gitlab:group/app"])
        XCTAssertTrue(sut.uiState.hasAccounts)

        await sut.setEnabled(true, repositoryId: "gitlab:group/app", accountId: gitlab.id)

        let event = try XCTUnwrap(analytics.actions(of: .enableCIPush).first)
        XCTAssertEqual(event.parameters["screen_name"], .string("push_settings_gitlab"))
        XCTAssertEqual(event.parameters["kind"], .string(ProviderType.gitlab.rawValue))
    }

    func testTheGitLabScreenHidesTheSecurityAlertToggle() {
        var state = PushSettingsUiState()
        XCTAssertTrue(state.shownCategories(of: .releasesAndSecurity).contains(.securityAlert))

        state.host = .gitlab

        XCTAssertEqual(state.shownCategories(of: .releasesAndSecurity), [.release], "GitLab sends no security alerts")
        XCTAssertEqual(state.shownCategories(of: .deployments), PushAlertCategoryGroup.deployments.categories)
    }

    /// Only GitHub has a star webhook: the "Community" section (its only
    /// toggle) shows on the GitHub screen alone, never empty elsewhere.
    func testTheNewStarsToggleShowsOnlyOnGitHub() {
        var state = PushSettingsUiState()
        XCTAssertEqual(state.shownCategories(of: .community), [.star])
        XCTAssertEqual(state.shownGroups, [.pullRequests, .ci, .deployments, .releasesAndSecurity, .community],
                       "Community comes after Releases & security")

        for host in [CodeHostKind.gitlab, .azureDevOps] {
            state.host = host
            XCTAssertEqual(state.shownCategories(of: .community), [], "\(host.rawValue) has no star webhook")
            XCTAssertFalse(state.shownGroups.contains(.community), "\(host.rawValue): no empty Community section")
            XCTAssertFalse(state.shownGroups.flatMap { state.shownCategories(of: $0) }.contains(.star))
        }
    }

    /// Regression: before the relay answers, a toggle showed on whatever its
    /// default; "New stars" (off by default) must not flash on.
    func testBeforeThePreferencesLoadEachToggleShowsItsDefault() {
        let state = PushSettingsUiState()
        XCTAssertNil(state.alertPreferences)
        XCTAssertFalse(state.isAlertCategoryOn(.star))
        XCTAssertTrue(state.isAlertCategoryOn(.reviewRequested))
        XCTAssertTrue(PushAlertCategory.codeHost.allSatisfy { state.isAlertCategoryOn($0) == $0.isOnByDefault })
    }

    func testRegisteredDeviceShowsNewStarsOffUntilTurnedOn() async {
        relay.identity = .fixture
        relay.preferences = PushAlertPreferences(categories: [.reviewRequested: true])
        let sut = makeViewModel()

        await sut.load()

        XCTAssertFalse(sut.uiState.isAlertCategoryOn(.star), "Missing means the relay's default: off")

        await sut.setAlertCategory(.star, isOn: true)

        XCTAssertTrue(sut.uiState.isAlertCategoryOn(.star))
        XCTAssertEqual(relay.preferenceChanges.last, [.star: true])
        let event = analytics.actions(of: .toggleAlertCategory).last
        XCTAssertEqual(event?.parameters["kind"], .string("star"))
        XCTAssertEqual(event?.parameters["enabled"], .bool(true))
    }

    func testNoGitHubAccountShowsTheConnectNotice() async throws {
        try await storage.delete(AccountModel.self, id: github.id)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertFalse(sut.uiState.hasGitHubAccounts)
    }

    // MARK: - Search

    /// A second GitHub account ("gh.2") with "acme/café-web" and "acme/tools".
    private func addSecondAccount() async throws {
        // Named apart from the first ("Octo"): the list is sorted by name, so
        // two equal names would make the order depend on storage iteration.
        let second = AccountModel(id: "gh.2", name: "Octo 2", providerType: .github, authMethod: .accessToken)
        try await storage.save(second, id: second.id)
        let cafe = CodeHostFixtures.repository(.github, path: "acme/café-web")
        let tools = CodeHostFixtures.repository(.github, path: "acme/tools")
        try await storage.save(CodeRepositoryListCache(accountId: second.id, repositories: [cafe, tools], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: second.id))
    }

    private func visiblePaths(_ sut: PushSettingsViewModel) -> [String] {
        sut.uiState.visibleAccounts.flatMap { $0.repositories.map(\.repository.fullPath) }
    }

    func testEmptyQueryShowsEveryRepository() async throws {
        try await addSecondAccount()
        let sut = makeViewModel()
        await sut.load()

        sut.uiState.searchQuery = "   "

        XCTAssertFalse(sut.uiState.isSearching, "Whitespace is not a search")
        XCTAssertEqual(sut.uiState.visibleAccounts, sut.uiState.accounts)
        XCTAssertEqual(sut.uiState.visibleRepositoryCount, 5)
        XCTAssertFalse(sut.uiState.showsNoResults)
    }

    func testSearchMatchesTheFullName() async throws {
        try await addSecondAccount()
        let sut = makeViewModel()
        await sut.load()

        sut.uiState.searchQuery = "octo/new"

        XCTAssertEqual(visiblePaths(sut), ["octo/newest"])
    }

    func testSearchMatchesTheShortNameKeepingTheOrder() async throws {
        let sut = makeViewModel()
        await sut.load()

        sut.uiState.searchQuery = "e"

        XCTAssertEqual(visiblePaths(sut), ["octo/watched", "octo/newest", "octo/older"], "Rows keep their order")
        sut.uiState.searchQuery = "older"
        XCTAssertEqual(visiblePaths(sut), ["octo/older"])
    }

    func testSearchIgnoresCaseAndDiacritics() async throws {
        try await addSecondAccount()
        let sut = makeViewModel()
        await sut.load()

        sut.uiState.searchQuery = "CAFE"
        XCTAssertEqual(visiblePaths(sut), ["acme/café-web"])

        sut.uiState.searchQuery = "  Wätched "
        XCTAssertEqual(visiblePaths(sut), ["octo/watched"])
    }

    func testSearchHidesAccountsWithoutAMatch() async throws {
        try await addSecondAccount()
        let sut = makeViewModel()
        await sut.load()

        sut.uiState.searchQuery = "tools"

        XCTAssertEqual(sut.uiState.visibleAccounts.map(\.id), ["gh.2"])
        XCTAssertEqual(visiblePaths(sut), ["acme/tools"])
        XCTAssertEqual(sut.uiState.accounts.count, 2, "The accounts themselves are untouched")
    }

    func testSearchWithoutAMatchShowsNoResults() async throws {
        try await addSecondAccount()
        let sut = makeViewModel()
        await sut.load()

        sut.uiState.searchQuery = "nothing-like-this"

        XCTAssertTrue(sut.uiState.isSearching)
        XCTAssertTrue(sut.uiState.visibleAccounts.isEmpty)
        XCTAssertEqual(sut.uiState.visibleRepositoryCount, 0)
        XCTAssertTrue(sut.uiState.showsNoResults)
    }

    func testTogglingAFilteredRowActsOnThatRepository() async throws {
        try await addSecondAccount()
        let sut = makeViewModel()
        await sut.load()
        sut.uiState.searchQuery = "tools"
        let section = try XCTUnwrap(sut.uiState.visibleAccounts.first)
        let row = try XCTUnwrap(section.repositories.first)

        await sut.setEnabled(true, repositoryId: row.id, accountId: section.id)

        XCTAssertEqual(service.enableCalls.map(\.repositoryId), ["github:acme/tools"])
        let stored = sut.uiState.accounts.first { $0.id == "gh.2" }?.repositories.first { $0.id == "github:acme/tools" }
        XCTAssertEqual(stored?.isOn, true)
        XCTAssertEqual(sut.uiState.visibleAccounts.first?.repositories.first?.isOn, true, "The filtered row shows it on")
        XCTAssertTrue(sut.uiState.accounts.first { $0.id == github.id }?.repositories.allSatisfy { !$0.isOn } ?? false)
    }

    // MARK: - Account scope (Settings › Accounts › an account › Push Notifications)

    func testWithoutAScopeEveryAccountOfTheHostIsListed() async throws {
        try await addSecondAccount()
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [github.id, "gh.2"])
        XCTAssertNil(sut.uiState.scopedAccountName, "Titled with the host")
    }

    func testAScopeListsOnlyThatAccountAndItsRepositories() async throws {
        try await addSecondAccount()
        let sut = makeViewModel(accountScope: "gh.2")

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), ["gh.2"], "No other account's section")
        XCTAssertEqual(visiblePaths(sut), ["acme/café-web", "acme/tools"], "The account's repositories only")
        XCTAssertEqual(sut.uiState.scopedAccountName, "Octo 2", "Titled with the account")
    }

    func testAScopeOnAnotherHostsAccountListsNothing() async throws {
        try await storage.save(CodeHostFixtures.account(.gitlab, id: "gl.1"), id: "gl.1")
        let sut = makeViewModel(accountScope: "gl.1")

        await sut.load()

        XCTAssertTrue(sut.uiState.accounts.isEmpty)
        XCTAssertFalse(sut.uiState.hasAccounts, "The screen's connect notice")
    }

    func testAScopedAccountWithoutRepositoriesHasAnEmptySection() async throws {
        let empty = CodeHostFixtures.account(.github, id: "gh.empty")
        try await storage.save(empty, id: empty.id)
        try await storage.save(CodeRepositoryListCache(accountId: empty.id, repositories: [], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: empty.id))
        let sut = makeViewModel(accountScope: empty.id)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [empty.id])
        XCTAssertEqual(sut.uiState.accounts.first?.repositories, [])
        XCTAssertNil(sut.uiState.accounts.first?.errorMessage, "The 'no repositories' notice, not an error")
    }

    func testTogglingInAScopedScreenActsOnTheAccountsRepository() async throws {
        try await addSecondAccount()
        let sut = makeViewModel(accountScope: "gh.2")
        await sut.load()

        await sut.setEnabled(true, repositoryId: "github:acme/tools", accountId: "gh.2")

        XCTAssertEqual(service.enableCalls.map(\.repositoryId), ["github:acme/tools"])
        XCTAssertEqual(sut.uiState.accounts.first?.repositories.first { $0.id == "github:acme/tools" }?.isOn, true)
    }

    // MARK: - Toggling

    func testTurningOnEnablesWithTheSelectedScopeAndRegistersTheDevice() async {
        let sut = makeViewModel()
        await sut.load()

        await sut.setScope(.all, repositoryId: "github:octo/newest", accountId: github.id)
        XCTAssertTrue(service.enableCalls.isEmpty, "Off: the scope is only remembered")
        await sut.setEnabled(true, repositoryId: "github:octo/newest", accountId: github.id)

        XCTAssertEqual(service.enableCalls.map(\.repositoryId), ["github:octo/newest"])
        XCTAssertEqual(service.enableCalls.map(\.scope), [.all])
        let row = sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/newest" }
        XCTAssertEqual(row?.isOn, true)
        XCTAssertNil(row?.inFlight)
        XCTAssertEqual(sut.uiState.status, .ready, "The status follows the first registration")
        let event = analytics.actions(of: .enableCIPush).first
        XCTAssertEqual(event?.parameters["result"], .string("success"))
        XCTAssertEqual(event?.parameters["scope"], .string("all"))
        XCTAssertEqual(event?.parameters["kind"], .string("github"))
        XCTAssertEqual(event?.parameters["screen_name"], .string("push_settings_github"), "Reported on the GitHub screen")
    }

    func testChangingTheScopeOfAnEnabledRepositoryUpdatesIt() async {
        service.items = [.fixture(accountId: github.id, path: "octo/older", scope: .mine)]
        let sut = makeViewModel()
        await sut.load()

        await sut.setScope(.all, repositoryId: "github:octo/older", accountId: github.id)

        XCTAssertEqual(service.enableCalls.map(\.scope), [.all])
        XCTAssertEqual(sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/older" }?.scope, .all)
    }

    func testTurningOffDisables() async {
        service.items = [.fixture(accountId: github.id, path: "octo/older")]
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(false, repositoryId: "github:octo/older", accountId: github.id)

        XCTAssertEqual(service.disableCalls, ["github:octo/older"])
        XCTAssertEqual(sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/older" }?.isOn, false)
        XCTAssertEqual(analytics.actions(of: .disableCIPush).count, 1)
    }

    func testFailureShowsTheRegistrarMessageAndRetryRunsItAgain() async {
        service.enableError = .missingPermission(.github)
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(true, repositoryId: "github:octo/watched", accountId: github.id)

        var row = sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/watched" }
        XCTAssertEqual(row?.isOn, false)
        XCTAssertEqual(row?.errorMessage, CIWebhookError.missingPermission(.github).message)
        XCTAssertEqual(row?.failedAction, .enable(.mine))
        XCTAssertEqual(row?.permissionRequest,
                       CodeHostPermissionRequest(kind: .manageWebhooks, host: .github, repositoryPath: "octo/watched"))
        XCTAssertEqual(analytics.actions(of: .enableCIPush).first?.parameters["error_category"], .string("forbidden"))

        service.enableError = nil
        await sut.retry(repositoryId: "github:octo/watched", accountId: github.id)

        row = sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/watched" }
        XCTAssertEqual(row?.isOn, true)
        XCTAssertNil(row?.permissionRequest, "A new attempt clears Ask an Admin")
        XCTAssertNil(row?.errorMessage)
        XCTAssertNil(row?.failedAction)
        XCTAssertEqual(service.enableCalls.count, 2)
    }

    func testFailedScopeChangeKeepsTheScopeInEffect() async {
        service.items = [.fixture(accountId: github.id, path: "octo/older", scope: .mine)]
        service.enableError = .codeHost(.server(statusCode: 500), .github)
        let sut = makeViewModel()
        await sut.load()

        await sut.setScope(.all, repositoryId: "github:octo/older", accountId: github.id)

        let row = sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/older" }
        XCTAssertEqual(row?.scope, .mine)
        XCTAssertEqual(row?.failedAction, .enable(.all))
        XCTAssertNil(row?.permissionRequest, "A server error isn't a permission: no Ask an Admin")
    }

    func testAnInvalidTokenOffersNoAskAnAdmin() async throws {
        service.enableError = .invalidToken(.github)
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(true, repositoryId: "github:octo/watched", accountId: github.id)

        let row = try XCTUnwrap(sut.uiState.accounts.first?.repositories.first { $0.id == "github:octo/watched" })
        XCTAssertNotNil(row.errorMessage)
        XCTAssertNil(row.permissionRequest)
    }
}

// MARK: - Notifications (Phase 3)

extension PushSettingsViewModelTests {

    func testNotificationsAreHiddenBeforeTheDeviceRegisters() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertFalse(sut.uiState.showsNotifications)
        XCTAssertNil(sut.uiState.alertPreferences)
    }

    func testRegisteredDeviceLoadsTheAlertCategories() async {
        relay.identity = .fixture
        relay.preferences = PushAlertPreferences(categories: [.reviewRequested: true, .release: false])
        let sut = makeViewModel()

        await sut.load()

        XCTAssertTrue(sut.uiState.showsNotifications)
        XCTAssertTrue(sut.uiState.isAlertCategoryOn(.reviewRequested))
        XCTAssertFalse(sut.uiState.isAlertCategoryOn(.release))
        XCTAssertTrue(sut.uiState.isAlertCategoryOn(.securityAlert), "Missing means on (the relay's default)")
        await sut.webhookEventsTask?.value
        XCTAssertEqual(service.appliedPreferences, [relay.preferences], "The relay's map is stored and the webhooks follow")
    }

    func testUnreadableCategoriesTouchNoWebhook() async {
        relay.identity = .fixture
        relay.preferencesError = .offline
        let sut = makeViewModel()

        await sut.load()
        await sut.webhookEventsTask?.value

        XCTAssertTrue(service.appliedPreferences.isEmpty)
    }

    func testTheFirstRepositoryLoadsTheAlertCategories() async {
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(true, repositoryId: "github:octo/newest", accountId: github.id)

        XCTAssertNotNil(sut.uiState.alertPreferences)
    }

    func testTogglingACategorySendsOnlyThatChangeAndTracksIt() async throws {
        relay.identity = .fixture
        let sut = makeViewModel()
        await sut.load()

        await sut.setAlertCategory(.prComment, isOn: false)

        XCTAssertEqual(relay.preferenceChanges, [[.prComment: false]])
        XCTAssertFalse(sut.uiState.isAlertCategoryOn(.prComment))
        await sut.webhookEventsTask?.value
        XCTAssertEqual(service.appliedPreferences.last, relay.preferences, "The saved map goes to the webhooks")
        XCTAssertFalse(service.appliedPreferences.last?.isOn(.prComment) ?? true)
        XCTAssertTrue(sut.uiState.updatingCategories.isEmpty)
        let event = try XCTUnwrap(analytics.actions(of: .toggleAlertCategory).first)
        XCTAssertEqual(event.parameters["kind"], .string("pr_comment"))
        XCTAssertEqual(event.parameters["enabled"], .bool(false))
        XCTAssertEqual(event.parameters["result"], .string("success"))
        XCTAssertEqual(event.parameters["screen_name"], .string("push_settings_github"))
    }

    func testAFailedToggleIsPutBackWithAMessage() async throws {
        relay.identity = .fixture
        relay.updatePreferencesError = .offline
        let sut = makeViewModel()
        await sut.load()

        await sut.setAlertCategory(.release, isOn: false)

        XCTAssertTrue(sut.uiState.isAlertCategoryOn(.release))
        XCTAssertNotNil(sut.uiState.alertPreferencesError)
        await sut.webhookEventsTask?.value
        XCTAssertEqual(service.appliedPreferences.count, 1, "Only the map read on load: a refused save patches nothing")
        XCTAssertTrue(service.appliedPreferences.allSatisfy { $0.isOn(.release) })
        let event = try XCTUnwrap(analytics.actions(of: .toggleAlertCategory).first)
        XCTAssertEqual(event.parameters["result"], .string("failure"))
        XCTAssertEqual(event.parameters["error_category"], .string("network"))
    }

    func testTogglingToTheCurrentValueSendsNothing() async {
        relay.identity = .fixture
        let sut = makeViewModel()
        await sut.load()

        await sut.setAlertCategory(.release, isOn: true)

        XCTAssertTrue(relay.preferenceChanges.isEmpty)
    }

    func testUnreadableCategoriesShowAMessage() async {
        relay.identity = .fixture
        relay.preferencesError = .server(statusCode: 500)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertTrue(sut.uiState.showsNotifications)
        XCTAssertNil(sut.uiState.alertPreferences)
        XCTAssertNotNil(sut.uiState.alertPreferencesError)
    }

    func testDeniedNotificationsAreShownAndReadAgain() async {
        notificationCenter.status = .denied
        let sut = makeViewModel()

        await sut.load()
        XCTAssertTrue(sut.uiState.areNotificationsDenied)

        notificationCenter.status = .authorized
        await sut.refreshNotificationAuthorization()
        XCTAssertFalse(sut.uiState.areNotificationsDenied)
    }

    func testCategoriesAreGroupedAndEachAppearsOnce() {
        let grouped = PushAlertCategoryGroup.allCases.flatMap(\.categories)
        XCTAssertEqual(Set(grouped), Set(PushAlertCategory.allCases))
        XCTAssertEqual(grouped.count, 18)
        XCTAssertEqual(PushAlertCategory.allCases.map(\.rawValue), [
            "review_requested", "pr_review", "pr_merged", "pr_comment", "pr_check_failed",
            "ci_failed_default", "deployment", "deployment_approval", "release", "security_alert", "star",
            "app_version_status", "build_processing", "testflight_review", "testflight_feedback",
            "revenue", "revenue_renewals", "background_sync"
        ])
    }

    /// "Revenue" is on and "Subscription renewals" off until the relay says
    /// otherwise; neither needs a webhook event.
    func testRevenueCategoriesDefaults() {
        let unset = PushAlertPreferences()
        XCTAssertTrue(unset.isOn(.revenue))
        XCTAssertFalse(unset.isOn(.revenueRenewals))
        XCTAssertTrue(PushAlertPreferences(categories: [.revenueRenewals: true]).isOn(.revenueRenewals))
        XCTAssertEqual(PushAlertPreferences(wire: ["revenue": false, "revenue_renewals": true]).categories,
                       [.revenue: false, .revenueRenewals: true])
        XCTAssertEqual(AppStoreWebhookEvents.eventTypes(for: .revenue), [])
        XCTAssertEqual(AppStoreWebhookEvents.eventTypes(for: .revenueRenewals), [])
        XCTAssertEqual(PushWebhookEvents.events(for: .revenue), [])
        XCTAssertFalse(AppStorePushSettingsUiState().isAlertCategoryOn(.revenueRenewals), "Off before the relay answers")
    }

    /// "New stars" is off until the relay says otherwise, and the relay's
    /// `star` key decodes.
    func testStarCategoryDefaultsAndWire() {
        XCTAssertFalse(PushAlertCategory.star.isOnByDefault)
        XCTAssertFalse(PushAlertPreferences().isOn(.star))
        XCTAssertEqual(PushAlertCategory.star.group, .community)
        XCTAssertTrue(PushAlertCategoryGroup.community.isCodeHost)
        XCTAssertEqual(PushAlertPreferences(wire: ["star": true]).categories, [.star: true])
        XCTAssertEqual(PushAlertPreferences(wire: ["star": false, "release": true]).categories, [.star: false, .release: true])
        XCTAssertTrue(PushAlertPreferences(wire: ["star": true]).isOn(.star))
        XCTAssertEqual(AppStoreWebhookEvents.eventTypes(for: .star), [])
    }

    /// The GitHub screen keeps only the code host categories; App Store
    /// Connect's have their own screen.
    func testGitHubScreenGroupsLeaveOutAppStoreConnect() {
        XCTAssertFalse(PushAlertCategoryGroup.codeHost.contains(.appStoreConnect))
        XCTAssertEqual(PushAlertCategoryGroup.codeHost.flatMap(\.categories), PushAlertCategory.codeHost)
        XCTAssertEqual(PushAlertCategory.codeHost.count, 11)
        XCTAssertEqual(PushAlertCategoryGroup.community.categories, [.star])
        XCTAssertEqual(PushAlertCategory.appStoreConnect, [.appVersionStatus, .buildProcessing, .testFlightReview, .testFlightFeedback,
                                                           .revenue, .revenueRenewals])
        XCTAssertFalse(PushAlertCategoryGroup.codeHost.contains(.background))
        XCTAssertEqual(PushAlertCategoryGroup.background.categories, [.backgroundSync])
    }
}

/// `CIPushSubscriptionService`: the list kept on the device and the token
/// observer follow every change; the webhook events follow the stored alert
/// categories.
@MainActor
final class CIPushSubscriptionServiceTests: XCTestCase {

    private final class StubRegistrar: CIWebhookRegistering {
        var registerError: CIWebhookError?
        var unregisterError: CIWebhookError?
        private(set) var unregistered: [String] = []
        private(set) var registeredEvents: [[String]] = []
        /// The relay hook id `register` answers with.
        var registeredHookId = "hook-1"
        private(set) var registeredRepositories: [String] = []

        func register(repository: CodeRepository, account: AccountModel, scope: CIPushScope, events: [String]) async throws -> CIPushSubscription {
            registeredEvents.append(events)
            registeredRepositories.append(repository.id)
            if let registerError { throw registerError }
            return .fixture(accountId: account.id, path: repository.fullPath, scope: scope, hookId: registeredHookId)
        }

        func unregister(_ subscription: CIPushSubscription, account: AccountModel?) async throws {
            unregistered.append(subscription.repositoryId)
            if let unregisterError { throw unregisterError }
        }

        private(set) var updatedEvents: [String] = []
        private(set) var patchedEvents: [String: [String]] = [:]
        var updateEventsError: CIWebhookError?

        func updateEvents(of subscription: CIPushSubscription, account: AccountModel, events: [String]) async throws -> Bool {
            updatedEvents.append(subscription.repositoryId)
            patchedEvents[subscription.repositoryId] = events
            if let updateEventsError { throw updateEventsError }
            return true
        }

        /// The relay's CI hooks (`GET /v1/hooks`).
        var relayHookList: [PushRelayHookSummary] = []
        var relayHooksError: CIWebhookError?
        var deleteRelayHookError: CIWebhookError?
        var removeHostWebhookError: CIWebhookError?
        /// Every call, in order ("relay:<hookId>", "host:<url>").
        private(set) var calls: [String] = []
        private(set) var deletedRelayHookIds: [String] = []
        private(set) var removedHostWebhooks: [(url: String, repository: CodeRepository)] = []

        func relayHooks() async throws -> [PushRelayHookSummary] {
            if let relayHooksError { throw relayHooksError }
            return relayHookList
        }

        func deleteRelayHook(id: String) async throws {
            calls.append("relay:\(id)")
            deletedRelayHookIds.append(id)
            if let deleteRelayHookError { throw deleteRelayHookError }
        }

        func removeHostWebhook(url: String, in repository: CodeRepository, account: AccountModel) async throws {
            calls.append("host:\(url)")
            removedHostWebhooks.append((url, repository))
            if let removeHostWebhookError { throw removeHostWebhookError }
        }

        var releaseAzureProjectError: CIWebhookError?
        /// Every project released ("project:<id>" in `calls` too).
        private(set) var releasedProjects: [String] = []

        func releaseAzureProject(projectId: String, repository: CodeRepository, account: AccountModel?) async throws {
            calls.append("project:\(projectId)")
            releasedProjects.append(projectId)
            if let releaseAzureProjectError { throw releaseAzureProjectError }
        }

        /// Projects whose stale subscriptions were removed, with what was kept.
        private(set) var cleanedProjects: [(projectId: String, keeping: Set<String>)] = []
        var cleanUpErrors: [String: CIWebhookError] = [:]
        var projectHookURLs: [String: String] = [:]

        func removeStaleAzureSubscriptions(projectId: String, repository: CodeRepository, account: AccountModel,
                                           keeping: Set<String>) async throws -> Int {
            cleanedProjects.append((projectId, keeping))
            if let error = cleanUpErrors[projectId] { throw error }
            return 0
        }

        func azureProjectHookURL(projectId: String) async -> String? { projectHookURLs[projectId] }
    }

    private var preferences: InMemoryPushAlertPreferencesStore!

    override func setUp() async throws {
        try await super.setUp()
        preferences = InMemoryPushAlertPreferencesStore()
    }

    private func makeService(registrar: StubRegistrar = StubRegistrar(),
                             store: InMemoryCIPushSubscriptionStore = InMemoryCIPushSubscriptionStore(),
                             observer: MockTokenObserver = MockTokenObserver(),
                             alerts: MockAlertTokenRefresher = MockAlertTokenRefresher(),
                             storage: MockPersistentStorable = MockPersistentStorable()) -> CIPushSubscriptionService {
        CIPushSubscriptionService(registrar: registrar, store: store, observer: observer, alerts: alerts,
                                  storage: storage, preferences: preferences)
    }

    func testEnableSavesAndRefreshesTheObserver() async throws {
        let store = InMemoryCIPushSubscriptionStore()
        let observer = MockTokenObserver()
        let sut = makeService(store: store, observer: observer)

        _ = try await sut.enable(repository: CodeHostFixtures.repository(), account: CodeHostFixtures.account(), scope: .all)

        XCTAssertEqual(store.items.map(\.repositoryId), ["github:octo/hello"])
        XCTAssertEqual(observer.refreshCalls, 1)
    }

    func testEnableUsesTheEventsOfTheStoredCategories() async throws {
        preferences.stored = .all(false, except: [.release: true])
        let registrar = StubRegistrar()
        let sut = makeService(registrar: registrar)

        _ = try await sut.enable(repository: CodeHostFixtures.repository(), account: CodeHostFixtures.account(), scope: .mine)

        XCTAssertEqual(registrar.registeredEvents, [["workflow_run", "workflow_job", "release"]])
    }

    func testEnableWithNothingStoredUsesTheRelayDefaults() async throws {
        let registrar = StubRegistrar()
        let sut = makeService(registrar: registrar)

        _ = try await sut.enable(repository: CodeHostFixtures.repository(), account: CodeHostFixtures.account(), scope: .mine)

        XCTAssertEqual(registrar.registeredEvents, [PushWebhookEvents.all.filter { $0 != "star" }],
                       "Nothing known yet: the relay's defaults, every category on but \"New stars\"")
    }

    func testFailedEnableSavesNothing() async {
        let registrar = StubRegistrar()
        registrar.registerError = .missingPermission(.github)
        let store = InMemoryCIPushSubscriptionStore()
        let sut = makeService(registrar: registrar, store: store)

        _ = try? await sut.enable(repository: CodeHostFixtures.repository(), account: CodeHostFixtures.account(), scope: .mine)

        XCTAssertTrue(store.items.isEmpty)
    }

    func testDisableRemovesAndRefreshesTheObserver() async throws {
        let store = InMemoryCIPushSubscriptionStore([.fixture()])
        let observer = MockTokenObserver()
        let sut = makeService(store: store, observer: observer)

        try await sut.disable(.fixture(), account: CodeHostFixtures.account())

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(observer.refreshCalls, 1)
    }

    func testRemoveAllOfAnAccountIsBestEffortAndKeepsOtherAccounts() async {
        let registrar = StubRegistrar()
        registrar.removeHostWebhookError = .codeHost(.offline, .github)
        let store = InMemoryCIPushSubscriptionStore([
            .fixture(accountId: "code.1", path: "octo/a", hookId: "h-a"),
            .fixture(accountId: "code.1", path: "octo/b", hookId: "h-b"),
            .fixture(accountId: "other", path: "octo/c", hookId: "h-c")
        ])
        let sut = makeService(registrar: registrar, store: store)

        await sut.removeAll(of: CodeHostFixtures.account(.github, id: "code.1"), repositories: [])

        XCTAssertEqual(registrar.deletedRelayHookIds, ["h-a", "h-b"])
        XCTAssertEqual(registrar.removedHostWebhooks.map(\.url), ["https://relay.test/ci/github/h-a", "https://relay.test/ci/github/h-b"])
        XCTAssertEqual(store.items.map(\.repositoryId), ["github:octo/c"])
    }

    // MARK: - Account deletion (regression: a deleted account's relay hooks
    // stayed, so a re-added account's run started two Live Activities)

    func testRemoveAllDeletesEveryRelayHookBeforeTheHostWebhooks() async {
        let registrar = StubRegistrar()
        let store = InMemoryCIPushSubscriptionStore([
            .fixture(accountId: "code.1", path: "octo/a", hookId: "h-a"),
            .fixture(accountId: "code.1", path: "octo/b", hookId: "h-b")
        ])
        let sut = makeService(registrar: registrar, store: store)

        await sut.removeAll(of: CodeHostFixtures.account(.github, id: "code.1"), repositories: [])

        XCTAssertEqual(registrar.calls, ["relay:h-a", "relay:h-b",
                                         "host:https://relay.test/ci/github/h-a", "host:https://relay.test/ci/github/h-b"])
        XCTAssertTrue(registrar.unregistered.isEmpty, "Deletion never waits on the host to remove the relay hook")
    }

    func testRemoveAllDeletesTheRelayHookWhenTheHostFails() async {
        for hostError in [CIWebhookError.codeHost(.offline, .azureDevOps), .missingPermission(.azureDevOps), .invalidToken(.azureDevOps)] {
            let registrar = StubRegistrar()
            registrar.removeHostWebhookError = hostError
            let store = InMemoryCIPushSubscriptionStore([Self.azureSubscription(path: "CONTOSO/Fleet/ios", hookId: "h-ios")])
            let sut = makeService(registrar: registrar, store: store)

            await sut.removeAll(of: CodeHostFixtures.account(.azureDevOps, id: "az.1"), repositories: [])

            XCTAssertEqual(registrar.deletedRelayHookIds, ["h-ios"], "\(hostError)")
            XCTAssertEqual(registrar.removedHostWebhooks.count, 1)
            XCTAssertTrue(store.items.isEmpty)
        }
    }

    func testRemoveAllKeepsGoingWhenOneRelayDeletionFails() async {
        let registrar = StubRegistrar()
        registrar.deleteRelayHookError = .relay(.server(statusCode: 500))
        let store = InMemoryCIPushSubscriptionStore([
            .fixture(accountId: "code.1", path: "octo/a", hookId: "h-a"),
            .fixture(accountId: "code.1", path: "octo/b", hookId: "h-b")
        ])
        let sut = makeService(registrar: registrar, store: store)

        await sut.removeAll(of: CodeHostFixtures.account(.github, id: "code.1"), repositories: [])

        XCTAssertEqual(registrar.deletedRelayHookIds, ["h-a", "h-b"])
        XCTAssertEqual(registrar.removedHostWebhooks.count, 2)
        XCTAssertTrue(store.items.isEmpty)
    }

    func testRemoveAllDeletesTheRelayHooksOfTheAccountsRepositoriesTheListLost() async {
        let registrar = StubRegistrar()
        registrar.relayHookList = [
            Self.relayHook(id: "h-ios", host: "azureDevOps", repositoryId: "azureDevOps:CONTOSO/Fleet/ios"),
            // Spelled another way by an older build: the same repository.
            Self.relayHook(id: "h-android", host: "azureDevOps", repositoryId: "azureDevOps:contoso/fleet/android"),
            // Not one of the account's repositories.
            Self.relayHook(id: "h-else", host: "azureDevOps", repositoryId: "azureDevOps:other/p/r"),
            // Another host.
            Self.relayHook(id: "h-gh", host: "github", repositoryId: "github:CONTOSO/Fleet/ios")
        ]
        let sut = makeService(registrar: registrar, store: InMemoryCIPushSubscriptionStore())
        let repositories = [
            CodeHostFixtures.repository(.azureDevOps, path: "CONTOSO/Fleet/ios", id: "guid-ios"),
            CodeHostFixtures.repository(.azureDevOps, path: "CONTOSO/Fleet/android", id: "guid-android")
        ]

        await sut.removeAll(of: CodeHostFixtures.account(.azureDevOps, id: "az.1"), repositories: repositories)

        XCTAssertEqual(registrar.deletedRelayHookIds, ["h-ios", "h-android"])
        XCTAssertEqual(registrar.removedHostWebhooks.map(\.url), ["https://relay.test/ci/azureDevOps/h-ios", "https://relay.test/ci/azureDevOps/h-android"])
        XCTAssertEqual(registrar.removedHostWebhooks.map(\.repository.externalId), ["guid-ios", "guid-android"])
    }

    func testRemoveAllLeavesTheRelayHooksOfRepositoriesAnotherAccountTurnedOn() async {
        let registrar = StubRegistrar()
        registrar.relayHookList = [
            Self.relayHook(id: "h-shared", host: "azureDevOps", repositoryId: "azureDevOps:CONTOSO/Fleet/ios")
        ]
        let store = InMemoryCIPushSubscriptionStore([
            // The same repository, the relay's same hook, both accounts.
            Self.azureSubscription(accountId: "az.old", path: "CONTOSO/Fleet/ios", hookId: "h-shared"),
            Self.azureSubscription(accountId: "az.new", path: "contoso/Fleet/ios", hookId: "h-shared")
        ])
        let sut = makeService(registrar: registrar, store: store)

        await sut.removeAll(of: CodeHostFixtures.account(.azureDevOps, id: "az.old"),
                            repositories: [CodeHostFixtures.repository(.azureDevOps, path: "CONTOSO/Fleet/ios", id: "guid-ios")])

        XCTAssertTrue(registrar.deletedRelayHookIds.isEmpty, "The remaining account still uses it")
        XCTAssertTrue(registrar.removedHostWebhooks.isEmpty)
        XCTAssertEqual(store.items.map(\.accountId), ["az.new"])
    }

    func testRemoveAllMatchesTheRelayHooksByAccountWhenTheRelayListsIt() async {
        let registrar = StubRegistrar()
        var mine = Self.relayHook(id: "h-mine", host: "github", repositoryId: "github:octo/unknown")
        mine.accountId = "code.1"
        var theirs = Self.relayHook(id: "h-theirs", host: "github", repositoryId: "github:octo/a")
        theirs.accountId = "code.2"
        registrar.relayHookList = [mine, theirs]
        let sut = makeService(registrar: registrar, store: InMemoryCIPushSubscriptionStore())

        await sut.removeAll(of: CodeHostFixtures.account(.github, id: "code.1"),
                            repositories: [CodeHostFixtures.repository(.github, path: "octo/a")])

        XCTAssertEqual(registrar.deletedRelayHookIds, ["h-mine"])
    }

    func testRemoveAllStillRemovesTheListedHooksWhenTheRelayListFails() async {
        let registrar = StubRegistrar()
        registrar.relayHooksError = .relay(.offline)
        let store = InMemoryCIPushSubscriptionStore([.fixture(accountId: "code.1", path: "octo/a", hookId: "h-a")])
        let sut = makeService(registrar: registrar, store: store)

        await sut.removeAll(of: CodeHostFixtures.account(.github, id: "code.1"), repositories: [])

        XCTAssertEqual(registrar.deletedRelayHookIds, ["h-a"])
        XCTAssertTrue(store.items.isEmpty)
    }

    private static func azureSubscription(accountId: String = "az.1", path: String, hookId: String,
                                          projectId: String? = nil) -> CIPushSubscription {
        CIPushSubscription(accountId: accountId, host: .azureDevOps, repositoryId: "azureDevOps:\(path)", repositoryName: path,
                           scope: .mine, hookId: hookId, hookURL: "https://relay.test/ci/azureDevOps/\(hookId)",
                           enabledAt: Date(timeIntervalSince1970: 1_800_000_000), externalId: "guid-\(hookId)",
                           externalProjectId: projectId)
    }

    // MARK: - Azure DevOps project pipeline set

    func testDisablingTheLastRepositoryOfAProjectReleasesItsPipelineSet() async throws {
        let registrar = StubRegistrar()
        let last = Self.azureSubscription(path: "org/P/a", hookId: "h-a", projectId: "PROJ-1")
        let store = InMemoryCIPushSubscriptionStore([last, Self.azureSubscription(path: "org/Q/b", hookId: "h-b", projectId: "proj-2")])
        let sut = makeService(registrar: registrar, store: store)

        try await sut.disable(last, account: CodeHostFixtures.account(.azureDevOps, id: "az.1"))

        XCTAssertEqual(registrar.releasedProjects, ["proj-1"])
        XCTAssertEqual(store.items.map(\.hookId), ["h-b"])
    }

    func testDisablingARepositoryKeepsThePipelineSetWhileAnotherOfTheProjectIsOn() async throws {
        let registrar = StubRegistrar()
        let first = Self.azureSubscription(path: "org/P/a", hookId: "h-a", projectId: "proj-1")
        // Another account of the same organization shares the project.
        let store = InMemoryCIPushSubscriptionStore([first, Self.azureSubscription(accountId: "az.2", path: "org/P/b", hookId: "h-b",
                                                                                   projectId: "PROJ-1")])
        let sut = makeService(registrar: registrar, store: store)

        try await sut.disable(first, account: CodeHostFixtures.account(.azureDevOps, id: "az.1"))

        XCTAssertTrue(registrar.releasedProjects.isEmpty)
        XCTAssertEqual(registrar.unregistered, ["azureDevOps:org/P/a"])
    }

    func testDisablingWithSubscriptionsLeftOnAzureFinishesThenThrows() async throws {
        let registrar = StubRegistrar()
        registrar.unregisterError = .subscriptionsLeftOnHost(.azureDevOps)
        let last = Self.azureSubscription(path: "org/P/a", hookId: "h-a", projectId: "proj-1")
        let store = InMemoryCIPushSubscriptionStore([last])
        let observer = MockTokenObserver()
        let sut = makeService(registrar: registrar, store: store, observer: observer)

        do {
            try await sut.disable(last, account: CodeHostFixtures.account(.azureDevOps, id: "az.1"))
            XCTFail("Expected subscriptionsLeftOnHost")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .subscriptionsLeftOnHost(.azureDevOps))
        }
        XCTAssertTrue(store.items.isEmpty, "The repository is off")
        XCTAssertEqual(registrar.releasedProjects, ["proj-1"], "The project set is still released")
        XCTAssertEqual(observer.refreshCalls, 1)
    }

    func testARefusedProjectReleaseIsSurfacedOnDisable() async throws {
        let registrar = StubRegistrar()
        registrar.releaseAzureProjectError = .subscriptionsLeftOnHost(.azureDevOps)
        let last = Self.azureSubscription(path: "org/P/a", hookId: "h-a", projectId: "proj-1")
        let store = InMemoryCIPushSubscriptionStore([last])
        let sut = makeService(registrar: registrar, store: store)

        do {
            try await sut.disable(last, account: CodeHostFixtures.account(.azureDevOps, id: "az.1"))
            XCTFail("Expected subscriptionsLeftOnHost")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .subscriptionsLeftOnHost(.azureDevOps))
        }
        XCTAssertTrue(store.items.isEmpty)
    }

    func testOtherDisableFailuresStillThrowAndKeepTheRepository() async {
        let registrar = StubRegistrar()
        registrar.unregisterError = .codeHost(.offline, .azureDevOps)
        let subscription = Self.azureSubscription(path: "org/P/a", hookId: "h-a", projectId: "proj-1")
        let store = InMemoryCIPushSubscriptionStore([subscription])
        let sut = makeService(registrar: registrar, store: store)

        try? await sut.disable(subscription, account: CodeHostFixtures.account(.azureDevOps, id: "az.1"))

        XCTAssertEqual(store.items.count, 1, "Retry stays possible")
        XCTAssertTrue(registrar.releasedProjects.isEmpty)
    }

    func testRemoveAllReleasesTheProjectsNoOtherAccountUsesOnce() async {
        let registrar = StubRegistrar()
        let store = InMemoryCIPushSubscriptionStore([
            Self.azureSubscription(path: "org/P/a", hookId: "h-a", projectId: "proj-1"),
            Self.azureSubscription(path: "org/P/b", hookId: "h-b", projectId: "proj-1"),
            Self.azureSubscription(path: "org/Q/c", hookId: "h-c", projectId: "proj-2"),
            Self.azureSubscription(accountId: "az.2", path: "org/Q/d", hookId: "h-d", projectId: "proj-2")
        ])
        let sut = makeService(registrar: registrar, store: store)

        let report = await sut.removeAll(of: CodeHostFixtures.account(.azureDevOps, id: "az.1"), repositories: [])

        XCTAssertEqual(registrar.releasedProjects, ["proj-1"], "proj-2 is still used by the other account")
        XCTAssertEqual(report.total, 4, "Three repositories and one project")
        XCTAssertTrue(report.leftovers.isEmpty)
    }

    func testRemoveAllReportsAProjectSetAzureRefusedToDelete() async {
        let registrar = StubRegistrar()
        registrar.releaseAzureProjectError = .subscriptionsLeftOnHost(.azureDevOps)
        let store = InMemoryCIPushSubscriptionStore([Self.azureSubscription(path: "org/P/a", hookId: "h-a", projectId: "proj-1")])
        let sut = makeService(registrar: registrar, store: store)

        let report = await sut.removeAll(of: CodeHostFixtures.account(.azureDevOps, id: "az.1"), repositories: [])

        XCTAssertEqual(report.total, 2)
        XCTAssertEqual(report.leftovers.map(\.name), ["org/P"])
        XCTAssertEqual(report.leftovers.map(\.isDisconnected), [true], "The relay project hook went anyway")
        XCTAssertEqual(report.leftovers.map(\.itemId), ["azure-project:proj-1"])
        XCTAssertTrue(store.items.isEmpty)
    }

    private static func relayHook(id: String, host: String, repositoryId: String) -> PushRelayHookSummary {
        PushRelayHookSummary(hookId: id, host: host, repositoryId: repositoryId,
                             repositoryName: String(repositoryId.split(separator: ":").last ?? ""), scope: .mine,
                             url: "https://relay.test/ci/\(host)/\(id)")
    }

    func testEnableAndDisableRefreshTheAlertToken() async throws {
        let alerts = MockAlertTokenRefresher()
        let sut = makeService(alerts: alerts)

        _ = try await sut.enable(repository: CodeHostFixtures.repository(), account: CodeHostFixtures.account(), scope: .mine)
        try await sut.disable(.fixture(), account: CodeHostFixtures.account())

        XCTAssertEqual(alerts.refreshCalls, 2)
    }

    // MARK: - Webhook events

    private func storageWithAccount() async throws -> MockPersistentStorable {
        let storage = MockPersistentStorable()
        let account = CodeHostFixtures.account(.github, id: "code.1")
        try await storage.save(account, id: account.id)
        return storage
    }

    func testSyncWebhookEventsUpdatesEveryRepositoryOfAStoredAccountBestEffort() async throws {
        let registrar = StubRegistrar()
        registrar.updateEventsError = .codeHost(.offline, .github)
        let store = InMemoryCIPushSubscriptionStore([
            .fixture(accountId: "code.1", path: "octo/a"),
            .fixture(accountId: "gone", path: "octo/b"),
            .fixture(accountId: "code.1", path: "octo/c")
        ])
        let sut = makeService(registrar: registrar, store: store, storage: try await storageWithAccount())

        await sut.syncWebhookEvents()

        XCTAssertEqual(registrar.updatedEvents, ["github:octo/a", "github:octo/c"], "A failure doesn't stop the others; an unknown account is skipped")
        XCTAssertEqual(store.items.count, 3, "Nothing removed")
    }

    func testSyncWebhookEventsUsesTheStoredCategories() async throws {
        preferences.stored = .all(false, except: [.deployment: true, .securityAlert: true])
        let registrar = StubRegistrar()
        let store = InMemoryCIPushSubscriptionStore([.fixture(accountId: "code.1", path: "octo/a")])
        let sut = makeService(registrar: registrar, store: store, storage: try await storageWithAccount())

        await sut.syncWebhookEvents()

        XCTAssertEqual(registrar.patchedEvents["github:octo/a"], [
            "workflow_run", "workflow_job", "deployment_status", "dependabot_alert", "code_scanning_alert", "secret_scanning_alert"
        ])
        XCTAssertEqual(preferences.saveCalls, 0, "The launch sync only reads the stored map")
    }

    // MARK: - Re-registration (relay forgot the device)

    /// Regression: after the relay forgot the device and the client
    /// registered it again, every turned-on repository gets a new relay hook
    /// and host webhook; the webhook of the dead URL goes and the row keeps
    /// its scope and date.
    func testRecreateHooksAfterReRegistrationRegistersEveryRepositoryAgain() async throws {
        let registrar = StubRegistrar()
        registrar.registeredHookId = "hook-new"
        let observer = MockTokenObserver()
        let alerts = MockAlertTokenRefresher()
        let old = CIPushSubscription.fixture(accountId: "code.1", path: "octo/a", scope: .all, hookId: "hook-old")
        let store = InMemoryCIPushSubscriptionStore([old, .fixture(accountId: "gone", path: "octo/b", hookId: "hook-gone")])
        let sut = makeService(registrar: registrar, store: store, observer: observer, alerts: alerts,
                              storage: try await storageWithAccount())

        await sut.recreateHooksAfterReRegistration()

        XCTAssertEqual(registrar.registeredRepositories, ["github:octo/a"], "An account no longer stored is skipped")
        XCTAssertEqual(registrar.removedHostWebhooks.map(\.url), [old.hookURL], "The webhook of the old URL goes")
        let renewed = try XCTUnwrap(store.items.first { $0.repositoryId == "github:octo/a" })
        XCTAssertEqual(renewed.hookId, "hook-new")
        XCTAssertEqual(renewed.scope, .all)
        XCTAssertEqual(renewed.enabledAt, old.enabledAt)
        XCTAssertEqual(store.items.count, 2, "Nothing removed")
        XCTAssertEqual(observer.refreshCalls, 1)
        XCTAssertEqual(alerts.refreshCalls, 1)
    }

    func testRecreateHooksAfterReRegistrationKeepsTheRowOnFailure() async throws {
        let registrar = StubRegistrar()
        registrar.registerError = .codeHost(.offline, .github)
        let old = CIPushSubscription.fixture(accountId: "code.1", path: "octo/a", hookId: "hook-old")
        let store = InMemoryCIPushSubscriptionStore([old])
        let sut = makeService(registrar: registrar, store: store, storage: try await storageWithAccount())

        await sut.recreateHooksAfterReRegistration()

        XCTAssertEqual(store.items, [old])
        XCTAssertTrue(registrar.removedHostWebhooks.isEmpty)
    }

    /// Regression: after the rebuild, each Azure DevOps project's stale
    /// relay subscriptions go; the URLs in use stay, and one project failing
    /// doesn't stop the next.
    func testRecreateRemovesStaleAzureSubscriptionsPerProjectBestEffort() async throws {
        let registrar = StubRegistrar()
        registrar.registerError = .codeHost(.offline, .azureDevOps)
        registrar.cleanUpErrors["project-a"] = .codeHost(.offline, .azureDevOps)
        registrar.projectHookURLs = ["project-a": "https://relay.test/ci/azure-project/ph-a"]
        func azure(_ path: String, project: String, hookId: String) -> CIPushSubscription {
            CIPushSubscription(accountId: "code.1", host: .azureDevOps, repositoryId: "azureDevOps:\(path)", repositoryName: path,
                               scope: .mine, hookId: hookId, hookURL: "https://relay.test/ci/azure/\(hookId)",
                               enabledAt: Date(timeIntervalSince1970: 1_800_000_000), externalId: "repo-\(hookId)",
                               externalProjectId: project)
        }
        let store = InMemoryCIPushSubscriptionStore([
            azure("org/A/app", project: "PROJECT-A", hookId: "h-a"),
            azure("org/B/app", project: "project-b", hookId: "h-b"),
            .fixture(accountId: "code.1", path: "octo/a")
        ])
        let sut = makeService(registrar: registrar, store: store, storage: try await storageWithAccount())

        await sut.recreateHooksAfterReRegistration()

        XCTAssertEqual(registrar.cleanedProjects.map(\.projectId), ["project-a", "project-b"], "A failure doesn't stop the next project")
        XCTAssertEqual(registrar.cleanedProjects.first?.keeping, [
            "https://relay.test/ci/azure/h-a", "https://relay.test/ci/azure/h-b", "https://relay.test/ci/azure-project/ph-a"
        ], "The hooks in use stay")
    }

    func testReRegistrationNotificationRecreatesTheHooks() async throws {
        let registrar = StubRegistrar()
        registrar.registeredHookId = "hook-new"
        let store = InMemoryCIPushSubscriptionStore([.fixture(accountId: "code.1", path: "octo/a", hookId: "hook-old")])
        let sut = makeService(registrar: registrar, store: store, storage: try await storageWithAccount())
        let center = NotificationCenter()
        sut.startObservingRelayReRegistration(center: center)

        center.post(name: .pushRelayDeviceReRegistered, object: nil)

        for _ in 0..<200 where store.items.first?.hookId != "hook-new" {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(store.items.first?.hookId, "hook-new")
    }

    func testChangedCategoriesAreStoredAndPatchEveryRepository() async throws {
        let registrar = StubRegistrar()
        let store = InMemoryCIPushSubscriptionStore([
            .fixture(accountId: "code.1", path: "octo/a"),
            .fixture(accountId: "code.1", path: "octo/b")
        ])
        let sut = makeService(registrar: registrar, store: store, storage: try await storageWithAccount())
        let changed = PushAlertPreferences.all(true, except: [.release: false])

        await sut.applyAlertPreferences(changed)

        XCTAssertEqual(preferences.stored, changed)
        let expected = PushWebhookEvents.all.filter { $0 != "release" }
        XCTAssertEqual(registrar.patchedEvents, ["github:octo/a": expected, "github:octo/b": expected])
    }

    func testGitLabRepositoriesGetGitLabFlags() async throws {
        let storage = try await storageWithAccount()
        let gitlab = CodeHostFixtures.account(.gitlab, id: "gl.1")
        try await storage.save(gitlab, id: gitlab.id)
        let onGitLab = CIPushSubscription(accountId: gitlab.id, host: .gitlab, repositoryId: "gitlab:group/app", repositoryName: "group/app",
                                          scope: .mine, hookId: "h2", hookURL: "https://relay.test/ci/gitlab/h2",
                                          enabledAt: Date(timeIntervalSince1970: 1_800_000_000), externalId: "15")
        let registrar = StubRegistrar()
        let store = InMemoryCIPushSubscriptionStore([.fixture(accountId: "code.1", path: "octo/a"), onGitLab])
        let sut = makeService(registrar: registrar, store: store, storage: storage)

        await sut.applyAlertPreferences(.all(true, except: [.prComment: false]))

        XCTAssertEqual(registrar.patchedEvents["gitlab:group/app"],
                       ["pipeline_events", "job_events", "merge_requests_events", "deployment_events", "releases_events", "tag_push_events"])
        XCTAssertEqual(registrar.patchedEvents["github:octo/a"],
                       PushWebhookEvents.all.filter { !["pull_request_review_comment", "issue_comment"].contains($0) })
    }

    func testAGitHubOnlyChangeLeavesTheGitLabHooksAlone() async throws {
        let storage = try await storageWithAccount()
        let gitlab = CodeHostFixtures.account(.gitlab, id: "gl.1")
        try await storage.save(gitlab, id: gitlab.id)
        let onGitLab = CIPushSubscription(accountId: gitlab.id, host: .gitlab, repositoryId: "gitlab:group/app", repositoryName: "group/app",
                                          scope: .mine, hookId: "h2", hookURL: "https://relay.test/ci/gitlab/h2",
                                          enabledAt: Date(timeIntervalSince1970: 1_800_000_000))
        let registrar = StubRegistrar()
        let store = InMemoryCIPushSubscriptionStore([.fixture(accountId: "code.1", path: "octo/a"), onGitLab])
        let sut = makeService(registrar: registrar, store: store, storage: storage)

        // Security alerts: GitHub events only.
        await sut.applyAlertPreferences(.all(true, except: [.securityAlert: false]))

        XCTAssertEqual(registrar.updatedEvents, ["github:octo/a"])
    }

    /// "New stars" is a GitHub-only event: turning it on patches the GitHub
    /// hooks with `star` and leaves the GitLab and Azure DevOps ones alone.
    func testTurningNewStarsOnUpdatesTheGitHubHooksOnly() async throws {
        let storage = try await storageWithAccount()
        let gitlab = CodeHostFixtures.account(.gitlab, id: "gl.1")
        try await storage.save(gitlab, id: gitlab.id)
        let onGitLab = CIPushSubscription(accountId: gitlab.id, host: .gitlab, repositoryId: "gitlab:group/app", repositoryName: "group/app",
                                          scope: .mine, hookId: "h2", hookURL: "https://relay.test/ci/gitlab/h2",
                                          enabledAt: Date(timeIntervalSince1970: 1_800_000_000))
        let registrar = StubRegistrar()
        let store = InMemoryCIPushSubscriptionStore([.fixture(accountId: "code.1", path: "octo/a"), onGitLab])
        let sut = makeService(registrar: registrar, store: store, storage: storage)
        var starOn = PushAlertPreferences()
        starOn.categories[.star] = true

        await sut.applyAlertPreferences(starOn)

        XCTAssertEqual(registrar.updatedEvents, ["github:octo/a"])
        XCTAssertEqual(registrar.patchedEvents["github:octo/a"], PushWebhookEvents.all)
        XCTAssertNil(registrar.patchedEvents["gitlab:group/app"])

        // And off again: `star` leaves the GitHub hook, GitLab still untouched.
        starOn.categories[.star] = false
        await sut.applyAlertPreferences(starOn)

        XCTAssertEqual(registrar.updatedEvents, ["github:octo/a", "github:octo/a"])
        XCTAssertEqual(registrar.patchedEvents["github:octo/a"], PushWebhookEvents.all.filter { $0 != "star" })
        XCTAssertNil(registrar.patchedEvents["gitlab:group/app"])
    }

    func testCategoriesNeedingTheSameEventsAreStoredWithoutPatching() async throws {
        let registrar = StubRegistrar()
        let store = InMemoryCIPushSubscriptionStore([.fixture(accountId: "code.1", path: "octo/a")])
        let sut = makeService(registrar: registrar, store: store, storage: try await storageWithAccount())
        // CI failure alerts ride on the always-on workflow events ("New
        // stars" stays at its default, off, as nothing was stored).
        let changed = PushAlertPreferences.all(true, except: [.ciFailedDefault: false, .star: false])

        await sut.applyAlertPreferences(changed)

        XCTAssertEqual(preferences.stored, changed)
        XCTAssertTrue(registrar.updatedEvents.isEmpty)
    }

    // MARK: - Stores

    func testStoreRoundTripsThroughStorage() async {
        let store = CIPushSubscriptionStore(storage: MockPersistentStorable())

        await store.save(.fixture(path: "octo/a"))
        await store.save(.fixture(path: "octo/b", scope: .all))
        await store.save(.fixture(path: "octo/a", scope: .all))
        await store.remove(repositoryId: "github:octo/b", accountId: "code.1")

        let items = await store.subscriptions()
        XCTAssertEqual(items.map(\.repositoryId), ["github:octo/a"])
        XCTAssertEqual(items.first?.scope, .all)
    }

    func testPreferencesStoreDefaultsToEveryCategoryOnAndRoundTrips() async {
        let store = PushAlertPreferencesStore(storage: MockPersistentStorable())

        let empty = await store.preferences()
        XCTAssertTrue(PushAlertCategory.allCases.allSatisfy { empty.isOn($0) == $0.isOnByDefault },
                      "Nothing stored: the relay's defaults (all on but subscription renewals)")
        XCTAssertFalse(empty.isOn(.revenueRenewals))

        let saved = PushAlertPreferences.all(true, except: [.prComment: false, .release: false])
        await store.save(saved)

        let read = await store.preferences()
        XCTAssertEqual(read, saved)
    }
}

// MARK: - No account (empty state)

/// Settings › Push › GitHub / GitLab / Azure DevOps without an account: the
/// empty state and its "Connect … Account", which opens the wizard on the
/// screen's host.
extension PushSettingsViewModelTests {

    private func makeEmptyViewModel(host: CodeHostKind, accountScope: String? = nil) -> PushSettingsViewModel {
        PushSettingsViewModel(host: host, storage: MockPersistentStorable(), keychain: keychain, service: service, relay: relay,
                              providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: host)),
                              analytics: analytics, areActivitiesEnabled: { true },
                              notificationAuthorization: notificationCenter, showsOwnerId: false,
                              accountScope: accountScope)
    }

    func testNoAccountShowsTheEmptyStateWithoutSearchOnceLoaded() async {
        let sut = makeEmptyViewModel(host: .github)
        XCTAssertFalse(sut.uiState.showsEmptyState, "Never before the accounts are read")
        XCTAssertTrue(sut.uiState.showsSearch)

        await sut.load()

        XCTAssertTrue(sut.uiState.showsEmptyState)
        XCTAssertFalse(sut.uiState.showsSearch)
        XCTAssertEqual(sut.uiState.provider, .github)
    }

    func testAnAccountShowsTheContentAndTheSearch() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
        XCTAssertTrue(sut.uiState.showsSearch)
        XCTAssertTrue(sut.uiState.hasAccounts)
    }

    /// One account's screen (from its settings) whose account is gone keeps
    /// its notice: connecting another account wouldn't show there.
    func testAScopedScreenWithoutItsAccountShowsNoEmptyState() async {
        let sut = makeEmptyViewModel(host: .github, accountScope: "gone")

        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    func testConnectOpensTheWizardOnTheScreensHostAndIsTracked() async {
        for host in CodeHostKind.allCases {
            let sut = makeEmptyViewModel(host: host)
            await sut.load()

            XCTAssertEqual(sut.connectAccount(), .kind(.provider(host.providerType)), "\(host)")

            let tap = analytics.taps(of: .pushSettingsConnectAccount).last
            XCTAssertEqual(tap?.parameters[AnalyticsParameterKey.screenName], .string(host.pushSettingsScreen.rawValue))
            XCTAssertEqual(tap?.parameters[AnalyticsParameterKey.kind], .string(host.providerType.rawValue))
        }
        XCTAssertEqual(analytics.taps(of: .pushSettingsConnectAccount).count, CodeHostKind.allCases.count)
    }

    /// Back from the wizard with a new account: the next load shows it.
    func testLoadingAgainAfterConnectingShowsTheContent() async throws {
        let emptyStorage = MockPersistentStorable()
        let sut = PushSettingsViewModel(storage: emptyStorage, keychain: keychain, service: service, relay: relay,
                                        providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .github)),
                                        analytics: analytics, areActivitiesEnabled: { true },
                                        notificationAuthorization: notificationCenter, showsOwnerId: false)
        await sut.load()
        XCTAssertTrue(sut.uiState.showsEmptyState)

        try await emptyStorage.save(github, id: github.id)
        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
        XCTAssertEqual(sut.uiState.accounts.map(\.id), [github.id])
        XCTAssertTrue(sut.uiState.showsSearch)
    }
}
