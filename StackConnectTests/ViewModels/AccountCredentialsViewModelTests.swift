import Combine
import XCTest
import StackProtocols
@testable import StackConnect

@MainActor
final class AccountCredentialsViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var authenticator: MockSecretRevealAuthenticator!
    private var pasteboard: MockSecretPasteboard!
    private var analytics: MockAnalyticsTracker!
    private var background: PassthroughSubject<Void, Never>!

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let pem = "-----BEGIN PRIVATE KEY-----\nMIGTAgEAMBMGByqGSM49AgEGCCqGSM49\n-----END PRIVATE KEY-----"

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        authenticator = MockSecretRevealAuthenticator()
        pasteboard = MockSecretPasteboard()
        analytics = MockAnalyticsTracker()
        background = PassthroughSubject()
    }

    override func tearDown() async throws {
        keychain = nil
        authenticator = nil
        pasteboard = nil
        analytics = nil
        background = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func makeSUT(_ account: AccountModel) -> AccountCredentialsViewModel {
        let sut = AccountCredentialsViewModel(
            account: account,
            keychain: keychain,
            authenticator: authenticator,
            pasteboard: pasteboard,
            analytics: analytics,
            didEnterBackground: background.eraseToAnyPublisher(),
            now: { [now] in now }
        )
        sut.load()
        return sut
    }

    private func teamKeyAccount(origin: AccountOrigin = .created) -> AccountModel {
        let account = AccountModel(name: "Team", providerType: .apple, origin: origin)
        keychain.setObject(AppleCredentials(issuerID: "ISSUER-1", privateKeyID: "KEY123", privateKey: pem),
                           forKey: "credentials.\(account.id)")
        return account
    }

    private func item(_ field: AccountCredentialField, in sut: AccountCredentialsViewModel) -> AccountCredentialItem? {
        sut.uiState.items.first { $0.field == field }
    }

    private func buttonTaps(_ button: AnalyticsButton) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.parameters[AnalyticsParameterKey.buttonName] == .string(button.rawValue) }
    }

    // MARK: - Fields

    func testTeamKeyShowsIssuerKeyIDAndPrivateKey() throws {
        let sut = makeSUT(teamKeyAccount())

        XCTAssertEqual(sut.uiState.items.map(\.field), [.keyType, .issuerID, .keyID, .privateKey])
        XCTAssertEqual(item(.keyType, in: sut)?.value, String(localized: "Team Key"))
        XCTAssertEqual(item(.issuerID, in: sut)?.value, "ISSUER-1")
        XCTAssertEqual(item(.keyID, in: sut)?.value, "KEY123")
        XCTAssertEqual(item(.privateKey, in: sut)?.value, pem)
        XCTAssertEqual(item(.issuerID, in: sut)?.isSecret, false)
        XCTAssertEqual(item(.keyID, in: sut)?.isSecret, false)
        XCTAssertEqual(item(.privateKey, in: sut)?.isSecret, true)
        XCTAssertEqual(item(.privateKey, in: sut)?.isMultiline, true)
        XCTAssertNil(sut.uiState.notice)
    }

    func testIndividualKeyHasNoIssuerID() {
        let account = AccountModel(name: "Individual", providerType: .apple)
        keychain.setObject(AppleCredentials(issuerID: "", privateKeyID: "INDIV1", privateKey: pem),
                           forKey: "credentials.\(account.id)")
        let sut = makeSUT(account)

        XCTAssertEqual(sut.uiState.items.map(\.field), [.keyType, .keyID, .privateKey])
        XCTAssertEqual(item(.keyType, in: sut)?.value, String(localized: "Individual Key"))
        XCTAssertEqual(item(.keyType, in: sut)?.isCopyable, false)
    }

    func testAppleIdSessionShowsNoSecrets() {
        let account = AccountModel(name: "Session", providerType: .apple, authMethod: .appleIdSignIn)
        keychain.setObject(AppleCredentials(webSession: AppleWebSessionReference(appleId: "me@example.com", teamId: 7, teamName: "Acme")),
                           forKey: "credentials.\(account.id)")
        let sut = makeSUT(account)

        XCTAssertEqual(sut.uiState.notice, .appleIdSession)
        XCTAssertFalse(sut.uiState.hasSecrets)
        XCTAssertEqual(sut.uiState.items.map(\.field), [.appleID, .team])
    }

    func testCodeHostShowsTheTokenMasked() {
        let account = AccountModel(name: "GitLab", providerType: .gitlab, authMethod: .accessToken)
        CodeHostCredentials(host: .gitlab, token: "glpat-secret", instanceURL: URL(string: "https://gitlab.example.com"))
            .save(accountId: account.id, keychain: keychain)
        let sut = makeSUT(account)

        XCTAssertEqual(sut.uiState.items.map(\.field), [.instance, .accessToken])
        XCTAssertEqual(item(.instance, in: sut)?.value, "gitlab.example.com")
        let token = try? XCTUnwrap(item(.accessToken, in: sut))
        XCTAssertEqual(token?.value, "glpat-secret")
        XCTAssertEqual(token?.isSecret, true)
        XCTAssertFalse(token.map(sut.uiState.isRevealed) ?? true)
    }

    func testGooglePlayServiceAccountShowsEmailAndMaskedJSON() {
        let account = AccountModel(name: "Play", providerType: .googlePlay)
        let json = #"{"type":"service_account","project_id":"proj-1","client_email":"bot@proj-1.iam.gserviceaccount.com","private_key":"x"}"#
        keychain.setObject(GooglePlayCredentials(serviceAccountJSON: json), forKey: "credentials.\(account.id)")
        let sut = makeSUT(account)

        XCTAssertEqual(sut.uiState.items.map(\.field), [.clientEmail, .projectID, .serviceAccountKey])
        XCTAssertEqual(item(.clientEmail, in: sut)?.value, "bot@proj-1.iam.gserviceaccount.com")
        XCTAssertEqual(item(.serviceAccountKey, in: sut)?.isSecret, true)
    }

    func testGoogleSignInShowsNoSecrets() {
        let account = AccountModel(name: "Firebase", providerType: .firebase, authMethod: .googleSignIn)
        keychain.setObject(FirebaseCredentials(googleLoginId: "login-1"), forKey: "credentials.\(account.id)")
        let sut = makeSUT(account)

        XCTAssertEqual(sut.uiState.notice, .googleSignIn)
        XCTAssertTrue(sut.uiState.items.isEmpty)
    }

    func testImportedAccountHidesItsSecrets() {
        let sut = makeSUT(teamKeyAccount(origin: .imported))

        XCTAssertEqual(sut.uiState.notice, .sharedAccount)
        XCTAssertFalse(sut.uiState.hasSecrets)
        XCTAssertEqual(sut.uiState.items.map(\.field), [.keyType, .issuerID, .keyID])
    }

    // MARK: - Errors

    func testMissingKeychainItemShowsAnError() {
        let sut = makeSUT(AccountModel(name: "Gone", providerType: .apple))
        XCTAssertEqual(sut.uiState.content, .failed(.missing))
        XCTAssertTrue(sut.uiState.items.isEmpty)
    }

    func testLockedKeychainShowsUnavailable() {
        let account = teamKeyAccount()
        keychain.isUnavailable = true
        let sut = makeSUT(account)
        XCTAssertEqual(sut.uiState.content, .failed(.unavailable))
    }

    func testUndecodableItemShowsUnreadable() {
        let account = AccountModel(name: "Broken", providerType: .github)
        keychain.set(Data("not json".utf8), forKey: "credentials.\(account.id)")
        let sut = makeSUT(account)
        XCTAssertEqual(sut.uiState.content, .failed(.unreadable))
    }

    // MARK: - Masking and reveal

    func testSecretsAreMaskedByDefault() throws {
        let sut = makeSUT(teamKeyAccount())
        let privateKey = try XCTUnwrap(item(.privateKey, in: sut))
        let keyID = try XCTUnwrap(item(.keyID, in: sut))

        XCTAssertFalse(sut.uiState.isUnlocked)
        XCTAssertFalse(sut.uiState.isRevealed(privateKey))
        XCTAssertTrue(sut.uiState.isRevealed(keyID), "IDs are not secret")
        XCTAssertEqual(authenticator.callCount, 0)
    }

    func testRevealRequiresAuthentication() async throws {
        let sut = makeSUT(teamKeyAccount())

        await sut.toggleReveal(.privateKey)

        XCTAssertEqual(authenticator.callCount, 1)
        XCTAssertFalse(authenticator.reasons.first?.isEmpty ?? true)
        XCTAssertTrue(sut.uiState.isUnlocked)
        XCTAssertTrue(sut.uiState.isRevealed(try XCTUnwrap(item(.privateKey, in: sut))))
        XCTAssertEqual(buttonTaps(.revealSecret).first?.parameters[AnalyticsParameterKey.kind], .string("private_key"))
    }

    func testOneAuthenticationUnlocksUntilLocked() async throws {
        let sut = makeSUT(teamKeyAccount())

        await sut.toggleReveal(.privateKey)
        await sut.toggleReveal(.privateKey) // hide
        XCTAssertFalse(sut.uiState.isRevealed(try XCTUnwrap(item(.privateKey, in: sut))))
        await sut.toggleReveal(.privateKey) // show again
        await sut.copy(.privateKey)

        XCTAssertEqual(authenticator.callCount, 1)
        XCTAssertTrue(sut.uiState.isRevealed(try XCTUnwrap(item(.privateKey, in: sut))))
    }

    func testCancelledAuthenticationKeepsMasked() async throws {
        authenticator.result = .denied
        let sut = makeSUT(teamKeyAccount())

        await sut.toggleReveal(.privateKey)

        XCTAssertFalse(sut.uiState.isUnlocked)
        XCTAssertFalse(sut.uiState.isRevealed(try XCTUnwrap(item(.privateKey, in: sut))))
        XCTAssertFalse(sut.uiState.showsPasscodeRequired)
        XCTAssertFalse(sut.uiState.isAuthenticating)
    }

    func testNoPasscodeExplainsAndKeepsMasked() async throws {
        authenticator.result = .passcodeNotSet
        let sut = makeSUT(teamKeyAccount())

        await sut.toggleReveal(.privateKey)
        await sut.copy(.privateKey)

        XCTAssertTrue(sut.uiState.showsPasscodeRequired)
        XCTAssertFalse(sut.uiState.isRevealed(try XCTUnwrap(item(.privateKey, in: sut))))
        XCTAssertTrue(pasteboard.copies.isEmpty)
    }

    func testBackgroundRemasks() async throws {
        let sut = makeSUT(teamKeyAccount())
        await sut.toggleReveal(.privateKey)
        XCTAssertTrue(sut.uiState.isUnlocked)

        background.send(())

        XCTAssertFalse(sut.uiState.isUnlocked)
        XCTAssertTrue(sut.uiState.revealedFields.isEmpty)
        XCTAssertFalse(sut.uiState.isRevealed(try XCTUnwrap(item(.privateKey, in: sut))))

        await sut.toggleReveal(.privateKey)
        XCTAssertEqual(authenticator.callCount, 2, "Coming back asks again")
    }

    func testLeavingTheScreenRemasks() async throws {
        let sut = makeSUT(teamKeyAccount())
        await sut.toggleReveal(.privateKey)

        sut.lock()

        XCTAssertFalse(sut.uiState.isUnlocked)
        XCTAssertFalse(sut.uiState.isRevealed(try XCTUnwrap(item(.privateKey, in: sut))))
    }

    func testBackgroundDuringThePromptKeepsMasked() async throws {
        let sut = makeSUT(teamKeyAccount())
        authenticator.onAuthenticate = { [background] in background?.send(()) }

        await sut.toggleReveal(.privateKey)

        XCTAssertFalse(sut.uiState.isUnlocked)
        XCTAssertFalse(sut.uiState.isRevealed(try XCTUnwrap(item(.privateKey, in: sut))))
    }

    // MARK: - Copy

    func testCopySecretRequiresAuthenticationAndIsLocalOnlyAndExpiring() async throws {
        let sut = makeSUT(teamKeyAccount())

        await sut.copy(.privateKey)

        XCTAssertEqual(authenticator.callCount, 1)
        let copy = try XCTUnwrap(pasteboard.copies.first)
        XCTAssertEqual(copy.text, pem, "The whole PEM is copied")
        XCTAssertTrue(copy.options.isLocalOnly)
        XCTAssertEqual(copy.options.expirationDate, now.addingTimeInterval(120))
        XCTAssertNotNil(sut.uiState.toastMessage)
        XCTAssertEqual(buttonTaps(.copySecret).first?.parameters[AnalyticsParameterKey.kind], .string("private_key"))
    }

    func testCopyWithCancelledAuthenticationCopiesNothing() async {
        authenticator.result = .denied
        let sut = makeSUT(teamKeyAccount())

        await sut.copy(.privateKey)

        XCTAssertTrue(pasteboard.copies.isEmpty)
        XCTAssertNil(sut.uiState.toastMessage)
    }

    func testCopyNonSecretNeedsNoAuthentication() async throws {
        let sut = makeSUT(teamKeyAccount())

        await sut.copy(.issuerID)

        XCTAssertEqual(authenticator.callCount, 0)
        XCTAssertFalse(sut.uiState.isUnlocked)
        let copy = try XCTUnwrap(pasteboard.copies.first)
        XCTAssertEqual(copy.text, "ISSUER-1")
        XCTAssertTrue(copy.options.isLocalOnly)
    }

    func testCopyCodeHostToken() async throws {
        let account = AccountModel(name: "GitHub", providerType: .github, authMethod: .accessToken)
        CodeHostCredentials(host: .github, token: "ghp_secret").save(accountId: account.id, keychain: keychain)
        let sut = makeSUT(account)

        await sut.copy(.accessToken)

        XCTAssertEqual(pasteboard.copies.first?.text, "ghp_secret")
        XCTAssertEqual(authenticator.callCount, 1)
    }

    func testKeyTypeIsNotCopyable() async {
        let sut = makeSUT(teamKeyAccount())
        await sut.copy(.keyType)
        XCTAssertTrue(pasteboard.copies.isEmpty)
    }

    func testAnalyticsNeverCarryValues() async {
        let sut = makeSUT(teamKeyAccount())
        await sut.toggleReveal(.privateKey)
        await sut.copy(.privateKey)
        await sut.copy(.keyID)

        let values = analytics.trackedEvents.flatMap { $0.parameters.values }
        for case .string(let value) in values {
            XCTAssertFalse(value.contains("PRIVATE KEY"))
            XCTAssertNotEqual(value, "KEY123")
            XCTAssertNotEqual(value, "ISSUER-1")
        }
    }
}
