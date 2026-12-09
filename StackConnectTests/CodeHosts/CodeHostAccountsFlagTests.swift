import XCTest
@testable import StackConnect

/// The three code host flags (`githubAccounts`, `gitlabAccounts`,
/// `azureDevOpsAccounts`): definition, default OFF, remote precedence, and
/// every entry point in both states (wizard Type step, wizard entry for the
/// kind, sidebar, Settings "Add", fake data). Stored accounts always show.
/// Also the Code group of the accounts lists and the network audit catalog.
final class CodeHostAccountsFlagTests: XCTestCase {

    private let hosts: [(flag: FeatureFlag, provider: ProviderType, remoteKey: String)] = [
        (.githubAccounts, .github, "github_accounts_enabled"),
        (.gitlabAccounts, .gitlab, "gitlab_accounts_enabled"),
        (.azureDevOpsAccounts, .azureDevOps, "azure_devops_accounts_enabled")
    ]

    private func flags(_ provider: ProviderType, on: Bool) -> FeatureFlags {
        guard let host = hosts.first(where: { $0.provider == provider }) else { return .testing([:]) }
        return .testing([host.flag: on])
    }

    private var allOn: FeatureFlags {
        .testing([.githubAccounts: true, .gitlabAccounts: true, .azureDevOpsAccounts: true])
    }

    // MARK: - Definition

    func testFlagsDefaultOffWithTheirRemoteKeys() {
        for host in hosts {
            XCTAssertEqual(host.flag.rawValue, "featureFlag.\(String(describing: host.flag))", "\(host.flag)")
            XCTAssertFalse(host.flag.defaultValue, "\(host.flag)")
            XCTAssertEqual(host.flag.remoteConfigKey, host.remoteKey)
            XCTAssertFalse(FeatureFlags.testing([:]).isEnabled(host.flag))
        }
    }

    func testRemoteConfigTurnsEachFlagOnAlone() {
        for host in hosts {
            let suite = "CodeHostAccountsFlagTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite) ?? .standard
            defer { defaults.removePersistentDomain(forName: suite) }
            let flags = FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: [host.remoteKey: true]))

            XCTAssertTrue(flags.canAddAccounts(of: host.provider), "\(host.provider)")
            for other in hosts where other.provider != host.provider {
                XCTAssertFalse(flags.canAddAccounts(of: other.provider), "\(other.provider) stays OFF")
            }
        }
    }

    // MARK: - Provider policy

    func testEachFlagGatesOnlyNewAccountsOfItsHost() {
        for host in hosts {
            XCTAssertFalse(flags(host.provider, on: false).canAddAccounts(of: host.provider))
            XCTAssertTrue(flags(host.provider, on: true).canAddAccounts(of: host.provider))
            XCTAssertTrue(flags(host.provider, on: false).canAddAccounts(of: .apple), "stores unaffected")
        }
        XCTAssertEqual(allOn.providersForNewAccounts.filter { $0.category == .code }, [.github, .gitlab, .azureDevOps])
    }

    func testAStoredAccountKeepsItsHostShownWithTheFlagOff() {
        let account = CodeHostFixtures.account(.gitlab)
        XCTAssertTrue(flags(.gitlab, on: false).showsProvider(.gitlab, accounts: [account]))
        XCTAssertFalse(flags(.gitlab, on: false).showsProvider(.gitlab, accounts: []))
    }

    // MARK: - Wizard

    func testWizardTypeStepListsAHostOnlyWhileItsFlagIsOn() {
        for host in hosts {
            let off = AccountWizardConfig.make(entry: .chooseKind, featureFlags: flags(host.provider, on: false), isGoogleSignInConfigured: false)
            let on = AccountWizardConfig.make(entry: .chooseKind, featureFlags: flags(host.provider, on: true), isGoogleSignInConfigured: false)

            XCTAssertNil(off.kindConfig(for: .provider(host.provider)), "\(host.provider) OFF")
            XCTAssertTrue(off.codeKinds.isEmpty)
            XCTAssertEqual(on.codeKinds.map(\.kind), [.provider(host.provider)], "\(host.provider) ON")
            XCTAssertFalse(on.serviceKinds.contains { $0.kind == .provider(host.provider) }, "in the Code section only")
        }
    }

    func testWizardEntryForAHostWithItsFlagOffHasNoKind() {
        let config = AccountWizardConfig.make(entry: .kind(.provider(.github)), featureFlags: flags(.github, on: false), isGoogleSignInConfigured: false)

        XCTAssertNil(config.initialKind)
    }

    func testWizardCodeSectionFollowsTheDisplayOrder() {
        let config = AccountWizardConfig.make(entry: .chooseKind, featureFlags: allOn, isGoogleSignInConfigured: false)

        XCTAssertEqual(config.codeKinds.map(\.kind), [.provider(.github), .provider(.gitlab), .provider(.azureDevOps)])
    }

    // MARK: - Sidebar

    func testSidebarShowsAHostSectionWithItsFlagOnOrAStoredAccount() {
        XCTAssertFalse(RootSidebarViewModel.sections(from: [], featureFlags: flags(.github, on: false)).contains { $0.provider == .github })
        XCTAssertTrue(RootSidebarViewModel.sections(from: [], featureFlags: flags(.github, on: true)).contains { $0.provider == .github })

        let stored = RootSidebarViewModel.sections(from: [CodeHostFixtures.account(.github)], featureFlags: flags(.github, on: false))
        let section = stored.first { $0.provider == .github }
        XCTAssertNotNil(section)
        XCTAssertEqual(section?.canAddAccounts, false)
    }

    // MARK: - Fake data

    func testFakeDataSeedsOneAccountPerHostWhoseFlagIsOn() {
        let clock = FakeClock(now: Date(timeIntervalSince1970: 1_790_000_000))

        let none = FakeDataSeeder.accounts(clock: clock)
        let some = FakeDataSeeder.accounts(clock: clock, codeHosts: [.github, .azureDevOps])

        XCTAssertFalse(none.contains { $0.providerType.category == .code })
        XCTAssertEqual(some.filter { $0.providerType.category == .code }.map(\.providerType), [.github, .azureDevOps])
        XCTAssertTrue(some.filter { $0.providerType.category == .code }.allSatisfy { $0.authMethod == .accessToken })
        XCTAssertNotEqual(FakeDataSeeder.seedMarker(includesGooglePlay: true),
                          FakeDataSeeder.seedMarker(includesGooglePlay: true, codeHosts: [.github]),
                          "flipping a host flag re-seeds")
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
