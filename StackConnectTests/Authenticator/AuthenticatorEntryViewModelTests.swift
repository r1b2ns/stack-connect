import XCTest
@testable import StackConnect

@MainActor
final class AuthenticatorEntryViewModelTests: XCTestCase {

    private let validKey = "JBSW Y3DP EHPK 3PXP"   // 10 bytes
    private var store: MockAuthenticatorStore!
    private let accounts = [
        AccountModel(id: "asc.northwind", name: "Northwind Labs", providerType: .apple),
        AccountModel(id: "firebase.northwind", name: "Northwind Labs", providerType: .firebase)
    ]

    override func setUp() async throws {
        try await super.setUp()
        store = MockAuthenticatorStore(accounts: [AuthenticatorFixtures.account("AWS", order: 4)])
    }

    private func makeSUT(_ mode: AuthenticatorEntryMode) async -> AuthenticatorEntryViewModel {
        let sut = AuthenticatorEntryViewModel(
            mode: mode,
            store: store,
            linkableAccounts: MockAuthenticatorLinkableAccounts(accounts: accounts),
            now: { Date(timeIntervalSince1970: 1_800_000_000) }
        )
        await sut.load()
        return sut
    }

    // MARK: - Validation

    func testKeyValidation() throws {
        XCTAssertEqual(AuthenticatorKeyValidation.validate(""), .failure(.empty))
        XCTAssertEqual(AuthenticatorKeyValidation.validate("JBSW Y3DP"), .failure(.tooShort))
        XCTAssertEqual(AuthenticatorKeyValidation.validate("JBSW Y3DP EHPK 3PX1"), .failure(.invalidCharacters))
        XCTAssertEqual(AuthenticatorKeyValidation.validate("jbsw y3dp ehpk 3pxp"), .success(try Base32.decode("JBSWY3DPEHPK3PXP")))
    }

    func testManualFormNeedsServiceAndAValidKey() async {
        let sut = await makeSUT(.manual(link: nil))
        XCTAssertFalse(sut.uiState.canSave)
        XCTAssertNil(sut.uiState.keyMessage, "No error while the key is empty")

        sut.uiState.issuer = "GitHub"
        sut.uiState.secretKey = "JBSW 1234"
        XCTAssertFalse(sut.uiState.canSave)
        XCTAssertNotNil(sut.uiState.keyMessage)

        sut.uiState.secretKey = validKey
        XCTAssertTrue(sut.uiState.canSave)
        XCTAssertNil(sut.uiState.keyMessage)

        sut.uiState.issuer = "   "
        XCTAssertFalse(sut.uiState.canSave, "Service is required")
    }

    // MARK: - Save

    func testManualSaveAddsTheCodeAtTheEnd() async throws {
        let sut = await makeSUT(.manual(link: nil))
        sut.uiState.issuer = " GitHub "
        sut.uiState.accountName = "northwind-dana"
        sut.uiState.secretKey = validKey
        sut.uiState.algorithm = .sha256
        sut.uiState.digits = 8
        sut.uiState.period = 60
        sut.uiState.linkedAccountId = "asc.northwind"

        let saved = await sut.save()

        XCTAssertTrue(saved)
        let added = try XCTUnwrap(store.accounts.first { $0.issuer == "GitHub" })
        XCTAssertEqual(added.accountName, "northwind-dana")
        XCTAssertEqual(added.secret, try Base32.decode(validKey))
        XCTAssertEqual(added.algorithm, .sha256)
        XCTAssertEqual(added.digits, 8)
        XCTAssertEqual(added.period, 60)
        XCTAssertEqual(added.sortOrder, 5)
        XCTAssertEqual(added.linkedAccountId, "asc.northwind")
        XCTAssertEqual(added.createdAt, Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testSuggestionPrefillsServiceAccountAndLink() async {
        let link = AuthenticatorLinkSuggestion(accountId: "asc.northwind", accountName: "Northwind Labs", issuer: "Apple ID", provider: .apple)
        let sut = await makeSUT(.manual(link: link))

        XCTAssertEqual(sut.uiState.issuer, "Apple ID")
        XCTAssertEqual(sut.uiState.linkedAccountId, "asc.northwind")
    }

    func testLinkToAnAccountThatIsGoneIsDropped() async {
        let link = AuthenticatorLinkSuggestion(accountId: "gone", accountName: "Gone", issuer: "Apple ID", provider: .apple)
        let sut = await makeSUT(.manual(link: link))

        XCTAssertNil(sut.uiState.linkedAccountId)
    }

    func testScannedCodeSavesItsParameters() async throws {
        let draft = try OTPAuthURIParser.parse("otpauth://totp/Expo:dana?secret=JBSWY3DPEHPK3PXP&digits=8&algorithm=SHA512")
        let sut = await makeSUT(.scanned(draft))
        XCTAssertTrue(sut.uiState.canSave)
        XCTAssertFalse(sut.uiState.isManual)

        let saved = await sut.save()

        XCTAssertTrue(saved)
        let added = try XCTUnwrap(store.accounts.first { $0.issuer == "Expo" })
        XCTAssertEqual(added.algorithm, .sha512)
        XCTAssertEqual(added.digits, 8)
        XCTAssertEqual(added.secret, draft.secret)
    }

    func testEditRenamesAndRelinksWithoutTouchingTheSecret() async throws {
        let original = try XCTUnwrap(store.accounts.first)
        let sut = await makeSUT(.edit(original))
        sut.uiState.issuer = "AWS Production"
        sut.uiState.linkedAccountId = "firebase.northwind"

        let saved = await sut.save()

        XCTAssertTrue(saved)
        let edited = try XCTUnwrap(store.accounts.first)
        XCTAssertEqual(edited.id, original.id)
        XCTAssertEqual(edited.issuer, "AWS Production")
        XCTAssertEqual(edited.linkedAccountId, "firebase.northwind")
        XCTAssertEqual(edited.secret, original.secret)
        XCTAssertEqual(edited.sortOrder, original.sortOrder)
        XCTAssertEqual(store.accounts.count, 1)
    }

    func testFailedSaveKeepsTheFormOpenWithAnError() async {
        store.failsSave = true
        let sut = await makeSUT(.manual(link: nil))
        sut.uiState.issuer = "GitHub"
        sut.uiState.secretKey = validKey

        let saved = await sut.save()

        XCTAssertFalse(saved)
        XCTAssertNotNil(sut.uiState.errorMessage)
    }
}
