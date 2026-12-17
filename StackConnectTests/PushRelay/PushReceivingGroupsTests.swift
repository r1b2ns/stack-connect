import XCTest
@testable import StackConnect

// MARK: - Split

/// `PushReceivingGroups.split`: the "Receiving alerts" group first, then the
/// other items by account.
final class PushReceivingGroupsTests: XCTestCase {

    private struct Row: Identifiable, Equatable {
        let id: String
        var isOn = false
    }

    private struct Group: Identifiable, Equatable {
        let id: String
        var rows: [Row]
    }

    private func split(_ groups: [Group]) -> PushReceivingGroups<Group, Row> {
        .split(groups, rows: \.rows, isReceiving: \.isOn)
    }

    func testItemsOnComeFirstInTheAccountsOrderThenTheOthersByAccount() {
        let groups = split([
            Group(id: "a", rows: [Row(id: "a1"), Row(id: "a2", isOn: true), Row(id: "a3")]),
            Group(id: "b", rows: [Row(id: "b1", isOn: true), Row(id: "b2"), Row(id: "b3", isOn: true)])
        ])

        XCTAssertEqual(groups.receiving.map(\.row.id), ["a2", "b1", "b3"], "Account order, then each account's order")
        XCTAssertEqual(groups.receiving.map(\.section.id), ["a", "b", "b"], "Each item keeps its account")
        XCTAssertEqual(groups.receiving.map(\.id), ["a/a2", "b/b1", "b/b3"])
        XCTAssertEqual(groups.others.map(\.id), ["a", "b"])
        XCTAssertEqual(groups.others.map { $0.rows.map(\.id) }, [["a1", "a3"], ["b2"]], "Original order kept")
        XCTAssertTrue(groups.showsReceiving)
    }

    func testNothingOnHidesTheReceivingGroup() {
        let groups = split([Group(id: "a", rows: [Row(id: "a1"), Row(id: "a2")])])

        XCTAssertTrue(groups.receiving.isEmpty)
        XCTAssertFalse(groups.showsReceiving)
        XCTAssertEqual(groups.others.map { $0.rows.map(\.id) }, [["a1", "a2"]], "Unchanged")
    }

    func testAnAccountWithEveryItemOnHides() {
        let groups = split([
            Group(id: "a", rows: [Row(id: "a1", isOn: true), Row(id: "a2", isOn: true)]),
            Group(id: "b", rows: [Row(id: "b1")])
        ])

        XCTAssertEqual(groups.receiving.map(\.row.id), ["a1", "a2"])
        XCTAssertEqual(groups.others.map(\.id), ["b"], "Nothing left in a: its group hides")
    }

    func testAnAccountWithoutItemsStaysForItsNotice() {
        let groups = split([Group(id: "empty", rows: [])])

        XCTAssertEqual(groups.others.map(\.id), ["empty"])
        XCTAssertFalse(groups.showsReceiving)
    }

    func testTheReceivingItemsCarryTheirAccountWithoutItsRows() {
        let groups = split([Group(id: "a", rows: [Row(id: "a1", isOn: true), Row(id: "a2")])])

        XCTAssertEqual(groups.receiving.first?.section, Group(id: "a", rows: []))
    }

    func testTheSameRowIdInTwoAccountsStaysDistinct() {
        let groups = split([Group(id: "a", rows: [Row(id: "r", isOn: true)]), Group(id: "b", rows: [Row(id: "r", isOn: true)])])

        XCTAssertEqual(Set(groups.receiving.map(\.id)).count, 2)
    }
}

// MARK: - App Store Connect

/// Settings › Push › App Store Connect: the apps receiving alerts first.
@MainActor
final class AppStorePushReceivingGroupsTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var service: MockAppStorePushService!
    private var relay: MockPushRelayClient!
    private let northwind = AccountModel(name: "Northwind", providerType: .apple)
    private let zephyr = AccountModel(name: "Zephyr", providerType: .apple)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        service = MockAppStorePushService()
        relay = MockPushRelayClient()
        service.relay = relay
        for account in [northwind, zephyr] {
            try await storage.save(account, id: account.id)
        }
        try await saveApp(.ascFixture(id: "alpha", name: "Alpha", accountId: northwind.id))
        try await saveApp(.ascFixture(id: "beta", name: "Beta", accountId: northwind.id))
        try await saveApp(.ascFixture(id: "gamma", name: "Gamma", accountId: zephyr.id))
    }

    private func saveApp(_ app: AppModel) async throws {
        try await storage.save(app, id: "\(app.accountId).\(app.id)")
    }

    private func makeViewModel(accountScope: String? = nil) -> AppStorePushSettingsViewModel {
        AppStorePushSettingsViewModel(storage: storage, service: service, relay: relay, analytics: MockAnalyticsTracker(),
                                      areActivitiesEnabled: { true },
                                      notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                      showsOwnerId: false, accountScope: accountScope)
    }

    func testAppsOnComeFirstWithTheirAccountThenTheOthersByAccount() async {
        service.items = [.fixture(hookId: "h-b", accountId: northwind.id, appId: "beta"),
                         .fixture(hookId: "h-g", accountId: zephyr.id, appId: "gamma")]
        let sut = makeViewModel()

        await sut.load()

        let groups = sut.uiState.groupedApps
        XCTAssertEqual(groups.receiving.map(\.row.id), ["beta", "gamma"])
        XCTAssertEqual(groups.receiving.map(\.section.account.name), ["Northwind", "Zephyr"])
        XCTAssertEqual(groups.others.map(\.account.name), ["Northwind"], "Zephyr has every app on: its group hides")
        XCTAssertEqual(groups.others.first?.apps.map(\.id), ["alpha"])
    }

    func testNothingOnShowsTheAccountsAsBefore() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertFalse(sut.uiState.groupedApps.showsReceiving)
        XCTAssertEqual(sut.uiState.groupedApps.others, sut.uiState.accounts)
    }

    func testRevenueAlertsAloneCountAsReceiving() {
        var row = AppStorePushAppRow(app: .ascFixture(id: "alpha", accountId: northwind.id))
        XCTAssertFalse(AppStorePushSettingsUiState.isReceiving(row))

        row.revenueEntry = AppStoreRevenueHookEntry(hookId: "r", accountId: northwind.id, appId: "alpha", appName: "Alpha",
                                                    url: "https://relay.test/revenue/r", enabledAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(AppStorePushSettingsUiState.isReceiving(row))
    }

    func testAPendingToggleKeepsTheRowWhereItWas() {
        var row = AppStorePushAppRow(app: .ascFixture(id: "alpha", accountId: northwind.id))
        row.inFlight = .enable

        let groups = AppStorePushSettingsUiState.grouped([AppStorePushAccountSection(account: northwind, apps: [row])])

        XCTAssertTrue(groups.receiving.isEmpty, "Moves once the change went through")
    }

    func testSearchFiltersBothGroups() async {
        service.items = [.fixture(hookId: "h-b", accountId: northwind.id, appId: "beta")]
        let sut = makeViewModel()
        await sut.load()

        sut.uiState.searchQuery = "a"
        XCTAssertEqual(sut.uiState.groupedApps.receiving.map(\.row.id), ["beta"])
        XCTAssertEqual(sut.uiState.groupedApps.others.flatMap { $0.apps.map(\.id) }, ["alpha", "gamma"])

        sut.uiState.searchQuery = "gamma"
        XCTAssertTrue(sut.uiState.groupedApps.receiving.isEmpty, "Beta doesn't match")
        XCTAssertEqual(sut.uiState.groupedApps.others.map(\.account.name), ["Zephyr"])

        sut.uiState.searchQuery = "beta"
        XCTAssertEqual(sut.uiState.groupedApps.receiving.map(\.row.id), ["beta"])
        XCTAssertTrue(sut.uiState.groupedApps.others.isEmpty, "Northwind's only match is on")
        XCTAssertEqual(sut.uiState.receivingAppIds, ["\(northwind.id)/beta"], "The animation key ignores the search")
    }

    func testTurningAnAppOnMovesItAndOffMovesItBack() async {
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(true, appId: "alpha", accountId: northwind.id)

        XCTAssertEqual(sut.uiState.groupedApps.receiving.map(\.row.id), ["alpha"])
        XCTAssertEqual(sut.uiState.groupedApps.others.first?.apps.map(\.id), ["beta"])

        await sut.setEnabled(false, appId: "alpha", accountId: northwind.id)

        XCTAssertTrue(sut.uiState.groupedApps.receiving.isEmpty)
        XCTAssertEqual(sut.uiState.groupedApps.others.first?.apps.map(\.id), ["alpha", "beta"], "Back in its place")
    }

    func testAFailedToggleStaysWithItsError() async {
        service.enableError = .tooManyWebhooks
        let sut = makeViewModel()
        await sut.load()

        await sut.setEnabled(true, appId: "alpha", accountId: northwind.id)

        XCTAssertTrue(sut.uiState.groupedApps.receiving.isEmpty)
        let row = sut.uiState.groupedApps.others.first?.apps.first
        XCTAssertEqual(row?.id, "alpha")
        XCTAssertEqual(row?.errorMessage, AppStorePushError.tooManyWebhooks.message, "The message moves with the row")
    }

    func testAScopedScreenGroupsOnlyItsAccount() async {
        service.items = [.fixture(hookId: "h-a", accountId: northwind.id, appId: "alpha"),
                         .fixture(hookId: "h-g", accountId: zephyr.id, appId: "gamma")]
        let sut = makeViewModel(accountScope: northwind.id)

        await sut.load()

        XCTAssertEqual(sut.uiState.groupedApps.receiving.map(\.row.id), ["alpha"])
        XCTAssertEqual(sut.uiState.groupedApps.others.map(\.account.name), ["Northwind"])
        XCTAssertEqual(sut.uiState.groupedApps.others.first?.apps.map(\.id), ["beta"])
    }
}

// MARK: - Code hosts

/// Settings › Push › GitHub, GitLab or Azure DevOps: the repositories
/// receiving alerts first.
@MainActor
final class CodeHostPushReceivingGroupsTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var relay: MockPushRelayClient!
    private var service: MockCIPushSubscriptionService!
    private let octo = AccountModel(id: "gh.1", name: "Octo", providerType: .github, authMethod: .accessToken)
    private let acme = AccountModel(id: "gh.2", name: "Acme", providerType: .github, authMethod: .accessToken)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        relay = MockPushRelayClient()
        service = MockCIPushSubscriptionService()
        service.relay = relay
        try await save(octo, paths: ["octo/app", "octo/web"])
        try await save(acme, paths: ["acme/api"])
    }

    private func save(_ account: AccountModel, paths: [String]) async throws {
        try await storage.save(account, id: account.id)
        let repositories = paths.enumerated().map { CodeHostFixtures.repository(.github, path: $1, id: "\(account.id).\($0)") }
        try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: repositories, fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: account.id))
    }

    private func makeViewModel(accountScope: String? = nil) -> PushSettingsViewModel {
        PushSettingsViewModel(storage: storage, keychain: MockKeyStorable(), service: service, relay: relay,
                              providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .github)),
                              analytics: MockAnalyticsTracker(), areActivitiesEnabled: { true },
                              notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                              showsOwnerId: false, accountScope: accountScope)
    }

    func testRepositoriesOnComeFirstWithTheirAccount() async {
        service.items = [.fixture(accountId: acme.id, path: "acme/api"), .fixture(accountId: octo.id, path: "octo/web")]
        let sut = makeViewModel()

        await sut.load()

        let groups = sut.uiState.groupedRepositories
        XCTAssertEqual(groups.receiving.map(\.row.repository.fullPath), ["acme/api", "octo/web"], "Accounts by name: Acme, Octo")
        XCTAssertEqual(groups.receiving.map(\.section.account.name), ["Acme", "Octo"])
        XCTAssertEqual(groups.others.map(\.account.name), ["Octo"], "Acme has every repository on: its group hides")
        XCTAssertEqual(groups.others.first?.repositories.map(\.repository.fullPath), ["octo/app"])
    }

    func testNothingOnShowsTheAccountsAsBefore() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertFalse(sut.uiState.groupedRepositories.showsReceiving)
        XCTAssertEqual(sut.uiState.groupedRepositories.others, sut.uiState.accounts)
    }

    func testSearchFiltersBothGroups() async {
        service.items = [.fixture(accountId: octo.id, path: "octo/web")]
        let sut = makeViewModel()
        await sut.load()

        sut.uiState.searchQuery = "octo"
        XCTAssertEqual(sut.uiState.groupedRepositories.receiving.map(\.row.repository.fullPath), ["octo/web"])
        XCTAssertEqual(sut.uiState.groupedRepositories.others.map(\.account.name), ["Octo"])
        XCTAssertEqual(sut.uiState.groupedRepositories.others.first?.repositories.map(\.repository.fullPath), ["octo/app"])

        sut.uiState.searchQuery = "api"
        XCTAssertTrue(sut.uiState.groupedRepositories.receiving.isEmpty)
        XCTAssertEqual(sut.uiState.groupedRepositories.others.map(\.account.name), ["Acme"])
        XCTAssertEqual(sut.uiState.receivingRepositoryIds.count, 1, "The animation key ignores the search")
    }

    func testTurningARepositoryOnMovesItAndAFailureKeepsItWithItsError() async throws {
        let sut = makeViewModel()
        await sut.load()
        let app = try XCTUnwrap(sut.uiState.accounts.first { $0.id == octo.id }?.repositories.first { $0.repository.fullPath == "octo/app" })

        await sut.setEnabled(true, repositoryId: app.id, accountId: octo.id)

        XCTAssertEqual(sut.uiState.groupedRepositories.receiving.map(\.row.repository.fullPath), ["octo/app"])

        let api = try XCTUnwrap(sut.uiState.accounts.first { $0.id == acme.id }?.repositories.first)
        service.enableError = .relay(.offline)
        await sut.setEnabled(true, repositoryId: api.id, accountId: acme.id)

        XCTAssertEqual(sut.uiState.groupedRepositories.receiving.map(\.row.repository.fullPath), ["octo/app"], "The failed one stays")
        let failed = sut.uiState.groupedRepositories.others.first { $0.id == acme.id }?.repositories.first
        XCTAssertEqual(failed?.id, api.id)
        XCTAssertNotNil(failed?.errorMessage, "The message moves with the row")

        service.enableError = nil
        await sut.setEnabled(false, repositoryId: app.id, accountId: octo.id)

        XCTAssertTrue(sut.uiState.groupedRepositories.receiving.isEmpty)
    }

    func testAPendingToggleKeepsTheRowWhereItWas() {
        var row = PushSettingsRepositoryRow(repository: CodeHostFixtures.repository(.github, path: "octo/app"), isWatched: false)
        row.inFlight = .enable(.mine)

        let groups = PushSettingsUiState.grouped([PushSettingsAccountSection(account: octo, repositories: [row])])

        XCTAssertTrue(groups.receiving.isEmpty, "Moves once the change went through")
    }

    func testAScopedScreenGroupsOnlyItsAccount() async {
        service.items = [.fixture(accountId: octo.id, path: "octo/web"), .fixture(accountId: acme.id, path: "acme/api")]
        let sut = makeViewModel(accountScope: octo.id)

        await sut.load()

        XCTAssertEqual(sut.uiState.groupedRepositories.receiving.map(\.row.repository.fullPath), ["octo/web"])
        XCTAssertEqual(sut.uiState.groupedRepositories.others.map(\.account.name), ["Octo"])
    }
}
