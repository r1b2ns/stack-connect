import XCTest
@testable import StackConnect

/// Regression: an Azure DevOps account removed and added again with the
/// organization typed in another case ("CONTOSO", then "contoso") got new
/// repository ids, so the relay kept two hooks per repository and every
/// run started two Live Activities. A new account stores the organization
/// as Azure DevOps spells it (else lowercased); reconnecting keeps the
/// stored spelling; ids compare case-insensitively.
@MainActor
final class AzureOrganizationCanonicalTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var transport: StubCodeHostTransport!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        transport = StubCodeHostTransport()
    }

    /// Azure DevOps answers for the organization however it is typed in
    /// the URL; `connectionData` names it as `canonical` (or fails).
    private func stubAzure(canonical: String?) {
        for organization in ["CONTOSO", "contoso", "Contoso"] {
            transport.on("/\(organization)/_apis/projects", method: "GET", body: #"{"count":1,"value":[{"id":"p","name":"Fleet"}]}"#)
            if let canonical {
                transport.on("/\(organization)/_apis/connectionData", method: "GET",
                             body: #"{"authenticatedUser":{"id":"user-guid"},"locationServiceData":{"defaultAccessMappingMoniker":"PublicAccessMapping","accessMappings":[{"moniker":"PublicAccessMapping","accessPoint":"https://dev.azure.com/\#(canonical)/"}]}}"#)
            } else {
                transport.on("/\(organization)/_apis/connectionData", method: "GET", status: 500, body: "")
            }
            transport.on("/\(organization)/_apis/git/repositories", method: "GET",
                         body: #"{"count":1,"value":[{"id":"guid-ios","name":"ios","project":{"id":"p","name":"Fleet"}}]}"#)
        }
    }

    private func validate(typing organization: String, reconnect: AccountModel? = nil) async -> CodeHostConnectionViewModel {
        let sut = CodeHostConnectionViewModel(host: .azureDevOps, reconnectAccount: reconnect, storage: storage, keychain: keychain,
                                              analytics: MockAnalyticsTracker(), providers: LiveCodeHostProviderFactory(transport: transport))
        sut.uiState.token = "pat"
        sut.uiState.organization = organization
        let valid = await sut.validate()
        XCTAssertTrue(valid, sut.uiState.errorMessage ?? "")
        return sut
    }

    func testReAddingWithAnotherCaseYieldsTheSameRepositoryId() async {
        stubAzure(canonical: "CONTOSO")

        let first = await validate(typing: "CONTOSO")
        let second = await validate(typing: "contoso")

        XCTAssertEqual(first.uiState.validatedCredentials?.organization, "CONTOSO")
        XCTAssertEqual(second.uiState.validatedCredentials?.organization, "CONTOSO", "Azure DevOps' spelling, not the typed one")
        XCTAssertEqual(first.uiState.repositories.map(\.id), ["azureDevOps:CONTOSO/Fleet/ios"])
        XCTAssertEqual(second.uiState.repositories.map(\.id), first.uiState.repositories.map(\.id))
        XCTAssertEqual(second.uiState.locationLabel, "dev.azure.com/CONTOSO")
    }

    func testWithoutTheHostsSpellingTheOrganizationIsLowercased() async {
        stubAzure(canonical: nil)

        let first = await validate(typing: "CONTOSO")
        let second = await validate(typing: "Contoso")

        XCTAssertEqual(first.uiState.validatedCredentials?.organization, "contoso")
        XCTAssertEqual(second.uiState.repositories.map(\.id), ["azureDevOps:contoso/Fleet/ios"])
        XCTAssertEqual(second.uiState.repositories.map(\.id), first.uiState.repositories.map(\.id))
    }

    /// Reconnect keeps the stored spelling: the account's stored ids
    /// (push subscriptions, annotations, snapshots) keep matching.
    func testReconnectKeepsTheStoredOrganization() async {
        stubAzure(canonical: "contoso")
        let account = CodeHostFixtures.account(.azureDevOps, id: "az.1")
        CodeHostCredentials(host: .azureDevOps, token: "old", organization: "CONTOSO").save(accountId: account.id, keychain: keychain)

        let sut = await validate(typing: "contoso", reconnect: account)

        XCTAssertEqual(sut.uiState.validatedCredentials?.organization, "CONTOSO")
    }

    func testTheHostsSpellingOfAnotherOrganizationIsIgnored() {
        XCTAssertEqual(CodeHostInput.canonicalOrganization(typed: "contoso", reported: "CONTOSO"), "CONTOSO")
        XCTAssertEqual(CodeHostInput.canonicalOrganization(typed: "contoso", reported: "contoso"), "contoso")
        XCTAssertEqual(CodeHostInput.canonicalOrganization(typed: "CONTOSO", reported: nil), "contoso")
    }

    func testTheOrganizationIsReadFromTheAccessPoint() throws {
        let json = #"{"locationServiceData":{"defaultAccessMappingMoniker":"Public","accessMappings":[{"moniker":"Other","accessPoint":"https://contoso.visualstudio.com/"},{"moniker":"Public","accessPoint":"https://dev.azure.com/CONTOSO/"}]}}"#
        let data = try JSONDecoder().decode(AzureConnectionData.self, from: Data(json.utf8))
        XCTAssertEqual(data.organizationName, "CONTOSO", "The default access point first")
        let none = try JSONDecoder().decode(AzureConnectionData.self, from: Data(#"{"authenticatedUser":{"id":"x"}}"#.utf8))
        XCTAssertNil(none.organizationName)
    }

    func testAzureRepositoryIdsCompareIgnoringCase() {
        XCTAssertTrue(CodeRepository.isSameId("azureDevOps:CONTOSO/Fleet/ios", "azureDevOps:contoso/fleet/ios"))
        XCTAssertFalse(CodeRepository.isSameId("azureDevOps:contoso/Fleet/ios", "azureDevOps:contoso/Fleet/android"))
        XCTAssertFalse(CodeRepository.isSameId("github:Octo/Hello", "github:octo/hello"), "Other hosts' ids come from their APIs as they are")
    }

    /// The device list's rows of a repository spelled another way are one row.
    func testTheSubscriptionStoreMatchesAzureIdsIgnoringCase() async {
        let store = CIPushSubscriptionStore(storage: storage)
        let stored = CIPushSubscription(accountId: "az.1", host: .azureDevOps, repositoryId: "azureDevOps:CONTOSO/Fleet/ios",
                                        repositoryName: "CONTOSO/Fleet/ios", scope: .mine, hookId: "h-1",
                                        hookURL: "https://relay.test/ci/azureDevOps/h-1", enabledAt: Date(timeIntervalSince1970: 1_800_000_000))
        await store.save(stored)

        await store.remove(repositoryId: "azureDevOps:contoso/Fleet/ios", accountId: "az.1")

        let left = await store.subscriptions()
        XCTAssertTrue(left.isEmpty)
    }
}
