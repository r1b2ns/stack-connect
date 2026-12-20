import XCTest
@testable import StackConnect

@MainActor
final class BackupCredentialsReaderTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var sut: BackupCredentialsReader!

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        sut = BackupCredentialsReader(keychain: keychain)
    }

    override func tearDown() async throws {
        sut = nil
        keychain = nil
        try await super.tearDown()
    }

    private func store<T: Encodable>(_ value: T, for account: AccountModel) {
        keychain.setObject(value, forKey: "credentials.\(account.id)")
    }

    // MARK: - App Store Connect

    func testAnAppleAPIKeyIsRead() {
        let account = AccountModel(name: "Northwind", providerType: .apple)
        store(AppleCredentials(issuerID: "issuer-1", privateKeyID: "KEY1", privateKey: "PEM"), for: account)

        XCTAssertEqual(sut.credentials(for: account), .credentials(["issuerID": "issuer-1", "privateKeyID": "KEY1", "privateKey": "PEM"]))
    }

    func testAnIndividualAppleKeyKeepsItsEmptyIssuer() {
        let account = AccountModel(name: "Northwind", providerType: .apple)
        store(AppleCredentials(issuerID: "", privateKeyID: "KEY1", privateKey: "PEM"), for: account)

        XCTAssertEqual(sut.credentials(for: account), .credentials(["issuerID": "", "privateKeyID": "KEY1", "privateKey": "PEM"]))
    }

    func testAnAppleIdSessionIsAPersonalLogin() {
        let account = AccountModel(name: "Northwind", providerType: .apple, authMethod: .appleIdSignIn)
        store(AppleCredentials(webSession: AppleWebSessionReference(appleId: "dev@northwind.example", teamId: 42, teamName: "Northwind")), for: account)

        XCTAssertEqual(sut.credentials(for: account), .personalLogin)
    }

    func testAWebSessionItemIsAPersonalLoginWhateverTheMethodSays() {
        let account = AccountModel(name: "Northwind", providerType: .apple)
        store(AppleCredentials(webSession: AppleWebSessionReference(appleId: "dev@northwind.example", teamId: 42, teamName: "Northwind")), for: account)

        XCTAssertEqual(sut.credentials(for: account), .personalLogin)
    }

    // MARK: - Google

    func testAGooglePlayServiceAccountIsRead() {
        let account = AccountModel(name: "Contoso Play", providerType: .googlePlay)
        let json = GooglePlayTestFixtures.serviceAccountJSON()
        store(GooglePlayCredentials(serviceAccountJSON: json), for: account)

        XCTAssertEqual(sut.credentials(for: account), .credentials(["serviceAccountJSON": json]))
    }

    func testAFirebaseServiceAccountIsRead() {
        let account = AccountModel(name: "Contoso Growth", providerType: .firebase)
        store(FirebaseCredentials(serviceAccountJSON: #"{"project_id":"contoso"}"#), for: account)

        XCTAssertEqual(sut.credentials(for: account), .credentials(["serviceAccountJSON": #"{"project_id":"contoso"}"#]))
    }

    func testAGoogleSignInIsAPersonalLogin() {
        let play = AccountModel(name: "Contoso Play", providerType: .googlePlay, authMethod: .googleSignIn)
        store(GooglePlayCredentials(googleLoginId: "login-1"), for: play)
        let firebase = AccountModel(name: "Contoso Growth", providerType: .firebase)
        store(FirebaseCredentials(googleLoginId: "login-1"), for: firebase)

        XCTAssertEqual(sut.credentials(for: play), .personalLogin)
        XCTAssertEqual(sut.credentials(for: firebase), .personalLogin, "the stored item decides even with keyFile as method")
    }

    // MARK: - Code hosts

    func testAGitHubTokenIsRead() {
        let account = AccountModel(name: "Northwind GH", providerType: .github, authMethod: .accessToken)
        CodeHostCredentials(host: .github, token: "ghp_fake").save(accountId: account.id, keychain: keychain)

        XCTAssertEqual(sut.credentials(for: account), .credentials(["host": "github", "token": "ghp_fake"]))
    }

    func testAGitLabTokenCarriesItsInstance() {
        let account = AccountModel(name: "Contoso GL", providerType: .gitlab, authMethod: .accessToken)
        CodeHostCredentials(host: .gitlab, token: "glpat-fake", instanceURL: URL(string: "https://gitlab.contoso.example"))
            .save(accountId: account.id, keychain: keychain)

        XCTAssertEqual(sut.credentials(for: account), .credentials([
            "host": "gitlab", "token": "glpat-fake", "instanceURL": "https://gitlab.contoso.example"
        ]))
    }

    func testAnAzureDevOpsTokenCarriesItsOrganization() {
        let account = AccountModel(name: "Contoso ADO", providerType: .azureDevOps, authMethod: .accessToken)
        CodeHostCredentials(host: .azureDevOps, token: "ado-fake", organization: "contoso").save(accountId: account.id, keychain: keychain)

        XCTAssertEqual(sut.credentials(for: account), .credentials(["host": "azureDevOps", "token": "ado-fake", "organization": "contoso"]))
    }

    // MARK: - Missing

    func testNothingStoredIsMissing() {
        for provider in ProviderType.allCases {
            let account = AccountModel(name: "Empty", providerType: provider)
            XCTAssertEqual(sut.credentials(for: account), .missing, "\(provider)")
        }
    }

    func testAnUnreadableKeychainIsMissing() {
        let account = AccountModel(name: "Northwind", providerType: .apple)
        store(AppleCredentials(issuerID: "issuer-1", privateKeyID: "KEY1", privateKey: "PEM"), for: account)
        keychain.isUnavailable = true

        XCTAssertEqual(sut.credentials(for: account), .missing)
    }

    func testAnotherProvidersItemIsMissing() {
        let account = AccountModel(name: "Northwind GH", providerType: .github, authMethod: .accessToken)
        CodeHostCredentials(host: .gitlab, token: "glpat-fake").save(accountId: account.id, keychain: keychain)

        XCTAssertEqual(sut.credentials(for: account), .missing)
    }
}
