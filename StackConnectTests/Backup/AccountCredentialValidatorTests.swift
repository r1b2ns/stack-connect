import XCTest
@testable import StackConnect

/// The rules shared by `AccountImporter` and the full backup. The
/// App Store Connect / Google Play / Firebase paths are also covered through
/// `AccountImporterTests`; these focus on what the backup adds (code hosts)
/// and on the shape of the result.
@MainActor
final class AccountCredentialValidatorTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var sut: AccountCredentialValidator!

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        sut = AccountCredentialValidator(keychain: keychain)
    }

    override func tearDown() async throws {
        sut = nil
        keychain = nil
        try await super.tearDown()
    }

    func testValidAppleCredentialsAreReturnedNotStored() throws {
        let result = sut.validate(["issuerID": "i", "privateKeyID": "K", "privateKey": "PEM"],
                                  providerType: .apple, accountName: "Northwind", existingAccounts: [])

        guard case .success(.apple(let credentials)) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(credentials.privateKey, "PEM")
        XCTAssertTrue(keychain.storedKeys.isEmpty, "validation writes nothing")

        try result.get().store(accountId: "acc-1", keychain: keychain)
        XCTAssertEqual(keychain.storedKeys, ["credentials.acc-1"])
    }

    func testCodeHostsAreRejectedUnlessAllowed() {
        let credentials = ["host": "github", "token": "ghp_fake"]

        let rejected = sut.validate(credentials, providerType: .github, accountName: "GH", existingAccounts: [])
        guard case .failure(let error) = rejected else { return XCTFail("a .scexport never holds a code host") }
        XCTAssertEqual(error.reason, .invalidFile)

        let accepted = sut.validate(credentials, providerType: .github, accountName: "GH", existingAccounts: [], allowsCodeHosts: true)
        guard case .success(.codeHost(let stored)) = accepted else { return XCTFail("\(accepted)") }
        XCTAssertEqual(stored, CodeHostCredentials(host: .github, token: "ghp_fake"))
    }

    func testGitLabNeedsAnHTTPSInstanceAndAzureAnOrganization() {
        let gitlab = sut.validate(["host": "gitlab", "token": "t", "instanceURL": "https://gitlab.contoso.example"],
                                  providerType: .gitlab, accountName: "GL", existingAccounts: [], allowsCodeHosts: true)
        guard case .success(.codeHost(let stored)) = gitlab else { return XCTFail("\(gitlab)") }
        XCTAssertEqual(stored.instanceURL?.absoluteString, "https://gitlab.contoso.example")

        let insecure = sut.validate(["host": "gitlab", "token": "t", "instanceURL": "http://gitlab.contoso.example"],
                                    providerType: .gitlab, accountName: "GL", existingAccounts: [], allowsCodeHosts: true)
        XCTAssertThrowsError(try insecure.get())

        let azure = sut.validate(["host": "azureDevOps", "token": "t", "organization": "contoso"],
                                 providerType: .azureDevOps, accountName: "ADO", existingAccounts: [], allowsCodeHosts: true)
        guard case .success(.codeHost(let azureStored)) = azure else { return XCTFail("\(azure)") }
        XCTAssertEqual(azureStored.organization, "contoso")

        let noOrganization = sut.validate(["host": "azureDevOps", "token": "t"],
                                          providerType: .azureDevOps, accountName: "ADO", existingAccounts: [], allowsCodeHosts: true)
        XCTAssertThrowsError(try noOrganization.get())
    }

    func testACodeHostTokenOfAnotherHostOrEmptyIsInvalid() {
        for credentials in [["host": "gitlab", "token": "t"], ["host": "github", "token": "  "]] {
            let result = sut.validate(credentials, providerType: .github, accountName: "GH", existingAccounts: [], allowsCodeHosts: true)
            guard case .failure(let error) = result else { return XCTFail("\(credentials)") }
            XCTAssertEqual(error.reason, .invalidFile)
        }
    }

    func testTheSameCodeHostTokenIsADuplicate() {
        let existing = AccountModel(name: "Northwind GH", providerType: .github, authMethod: .accessToken)
        CodeHostCredentials(host: .github, token: "ghp_fake").save(accountId: existing.id, keychain: keychain)

        let result = sut.validate(["host": "github", "token": "ghp_fake"], providerType: .github, accountName: "Other",
                                  existingAccounts: [existing], allowsCodeHosts: true)

        guard case .failure(let error) = result else { return XCTFail("duplicate expected") }
        XCTAssertEqual(error.reason, .duplicate)
    }

    func testAFirebaseDuplicateIsDetected() {
        let existing = AccountModel(name: "Contoso Growth", providerType: .firebase)
        keychain.setObject(FirebaseCredentials(serviceAccountJSON: "{}"), forKey: "credentials.\(existing.id)")

        let result = sut.validate(["serviceAccountJSON": "{}"], providerType: .firebase, accountName: "Any", existingAccounts: [existing])

        guard case .failure(let error) = result else { return XCTFail("duplicate expected") }
        XCTAssertEqual(error.reason, .duplicate)
    }
}
