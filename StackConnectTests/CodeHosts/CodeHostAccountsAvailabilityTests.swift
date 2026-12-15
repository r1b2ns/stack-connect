import XCTest
@testable import StackConnect

/// Code host accounts (GitHub, GitLab, Azure DevOps) are always available:
/// every entry point offers them (wizard Type step, wizard entry for the
/// kind, sidebar, Settings "Add", sync, fake data), whatever the other flags
/// say. Also the Code group of the accounts lists and the network audit
/// catalog.
final class CodeHostAccountsAvailabilityTests: XCTestCase {

    private let codeHosts: [ProviderType] = [.github, .gitlab, .azureDevOps]

    // MARK: - Provider policy

    func testNewAccountsOfEveryCodeHostCanAlwaysBeAdded() {
        for flags in [FeatureFlags.testing([:]), .testing([.googlePlayAccounts: false]), .testing([.today: true])] {
            for provider in codeHosts {
                XCTAssertTrue(flags.canAddAccounts(of: provider), "\(provider)")
                XCTAssertTrue(flags.showsProvider(provider, accounts: []), "\(provider) shown without a stored account")
            }
            XCTAssertEqual(flags.providersForNewAccounts.filter { $0.category == .code }, codeHosts)
        }
    }

    func testNoRemoteConfigKeyGatesTheCodeHosts() {
        let keys = FeatureFlag.allCases.compactMap(\.remoteConfigKey)
        for removed in ["github_accounts_enabled", "gitlab_accounts_enabled", "azure_devops_accounts_enabled"] {
            XCTAssertFalse(keys.contains(removed), removed)
        }
    }

    // MARK: - Wizard

    func testWizardTypeStepListsEveryCodeHostInTheCodeSection() {
        let config = AccountWizardConfig.make(entry: .chooseKind, featureFlags: .testing([:]), isGoogleSignInConfigured: false)

        XCTAssertEqual(config.codeKinds.map(\.kind), [.provider(.github), .provider(.gitlab), .provider(.azureDevOps)],
                       "in the display order")
        for provider in codeHosts {
            XCTAssertFalse(config.serviceKinds.contains { $0.kind == .provider(provider) }, "\(provider) in the Code section only")
        }
    }

    func testWizardEntryForACodeHostOpensItsKind() {
        for provider in codeHosts {
            let config = AccountWizardConfig.make(entry: .kind(.provider(provider)), featureFlags: .testing([:]),
                                                  isGoogleSignInConfigured: false)

            XCTAssertEqual(config.initialKind?.kind, .provider(provider), "\(provider)")
        }
    }

    // MARK: - Sidebar

    func testSidebarShowsEveryCodeHostSectionWithAnAddButton() {
        let sections = RootSidebarViewModel.sections(from: [], featureFlags: .testing([:]))

        for provider in codeHosts {
            let section = sections.first { $0.provider == provider }
            XCTAssertNotNil(section, "\(provider)")
            XCTAssertEqual(section?.canAddAccounts, true, "\(provider)")
        }
    }

    // MARK: - Fake data

    func testFakeDataSeedsOneAccountPerRequestedHost() {
        let clock = FakeClock(now: Date(timeIntervalSince1970: 1_790_000_000))
        let none = FakeDataSeeder.accounts(clock: clock)
        let some = FakeDataSeeder.accounts(clock: clock, codeHosts: [.github, .azureDevOps])

        XCTAssertFalse(none.contains { $0.providerType.category == .code })
        XCTAssertEqual(some.filter { $0.providerType.category == .code }.map(\.providerType), [.github, .azureDevOps])
        XCTAssertTrue(some.filter { $0.providerType.category == .code }.allSatisfy { $0.authMethod == .accessToken })
        XCTAssertNotEqual(FakeDataSeeder.seedMarker(includesGooglePlay: true),
                          FakeDataSeeder.seedMarker(includesGooglePlay: true, codeHosts: [.github]),
                          "changing the seeded hosts re-seeds")
    }

    func testFakeDataWritesATokenOnlyForSeededHosts() {
        let keys = FakeKeyStorable()

        FakeDataSeeder.writeCredentials(into: keys, codeHosts: [.gitlab])

        let gitlab = CodeHostCredentials.load(accountId: FakeDataSeeder.AccountID.northwindGitLab, keychain: keys)
        XCTAssertEqual(gitlab?.host, .gitlab)
        XCTAssertEqual(gitlab?.instanceURL, FakeCodeHostCatalog.gitLabInstance)
        XCTAssertNil(CodeHostCredentials.load(accountId: FakeDataSeeder.AccountID.northwindGitHub, keychain: keys))
    }

    func testFakeCatalogHasATrailheadRepositoryPerHost() {
        let clock = FakeClock(now: Date(timeIntervalSince1970: 1_790_000_000))
        for host in CodeHostKind.allCases {
            let repositories = FakeCodeHostCatalog.repositories(for: host, clock: clock).map(\.repository)
            XCTAssertTrue(repositories.contains { $0.name.lowercased().contains("trailhead") }, "\(host)")
            XCTAssertTrue(repositories.allSatisfy { $0.host == host })
        }
    }

    // MARK: - Accounts lists

    func testCodeHostsShareOneCodeGroupAfterTheStores() {
        let apple = AccountModel(id: "a", name: "ASC", providerType: .apple)
        let gitlab = CodeHostFixtures.account(.gitlab, id: "gl")
        let github = AccountModel(id: "gh", name: "Zeta", providerType: .github, authMethod: .accessToken)
        let azure = CodeHostFixtures.account(.azureDevOps, id: "az")

        let groups = AccountsListing.groups(of: [azure, gitlab, apple, github])

        XCTAssertEqual(groups.map(\.id), ["apple", "code"])
        let code = groups[1]
        XCTAssertNil(code.provider)
        XCTAssertEqual(code.accounts.map(\.id), ["gh", "gl", "az"], "by host, then name")
        XCTAssertEqual(code.providers, [.github, .gitlab, .azureDevOps])
        XCTAssertEqual(code.title, AccountCategory.code.groupTitle)

        let summary = AccountsSummary(accounts: [azure, gitlab, apple, github], statuses: [:])
        XCTAssertEqual(summary.providers.map(\.provider), [.apple, .github, .gitlab, .azureDevOps])
    }

    func testSearchMatchesTheCodeGroupTitle() {
        let groups = AccountsListing.groups(of: [CodeHostFixtures.account(.github)])
        let title = AccountCategory.code.groupTitle ?? "Code"

        XCTAssertEqual(AccountsListing.filter(groups, query: title).first?.accounts.count, 1)
    }

    // MARK: - Network audit

    func testEveryCodeHostAPIIsInTheNetworkAuditCatalog() {
        XCTAssertEqual(NetworkAuditHostCatalog.entry(host: "api.github.com").category, .code)
        XCTAssertEqual(NetworkAuditHostCatalog.entry(host: "gitlab.com").category, .code)
        XCTAssertEqual(NetworkAuditHostCatalog.entry(host: "git.example.com", path: "/api/v4/projects").category, .code)
        XCTAssertEqual(NetworkAuditHostCatalog.entry(host: "dev.azure.com").category, .code)
        XCTAssertEqual(NetworkAuditHostCatalog.entry(host: "northwind.visualstudio.com").category, .code)
        XCTAssertFalse(NetworkAuditHostCatalog.entry(host: "api.github.com").purpose.isEmpty)
    }

    func testThePrivateTokenAndAzureBasicHeadersAreMasked() {
        let gitlab = NetworkAuditSecretMasker.maskHeader(name: "PRIVATE-TOKEN", value: "glpat-secret")
        let azure = NetworkAuditSecretMasker.maskHeader(name: "Authorization", value: "Basic OmF6ZG8tc2VjcmV0")

        XCTAssertTrue(gitlab.isSecret)
        XCTAssertFalse(gitlab.value.contains("glpat-secret"))
        XCTAssertFalse(azure.value.contains("OmF6ZG8tc2VjcmV0"))
        XCTAssertFalse(NetworkAuditSecretMasker.maskHeader(name: "X-GitHub-Api-Version", value: "2022-11-28").isSecret)
    }
}
