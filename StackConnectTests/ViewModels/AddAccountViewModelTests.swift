import XCTest
import CryptoKit
import StackCoreRust
import StackProtocols
@testable import StackConnect

@MainActor
final class AddAccountViewModelTests: XCTestCase {

    private var sut: AddAccountViewModel!
    private var mockStorage: MockPersistentStorable!
    private var mockKeychain: MockKeyStorable!

    override func setUp() async throws {
        try await super.setUp()
        mockStorage = MockPersistentStorable()
        mockKeychain = MockKeyStorable()
    }

    override func tearDown() async throws {
        sut = nil
        mockStorage = nil
        mockKeychain = nil
        try await super.tearDown()
    }

    // MARK: - Validation

    func testSaveWithEmptyNameShowsError() async {
        sut = AddAccountViewModel(
            providerType: .apple,
            storage: mockStorage,
            keychain: mockKeychain,
            // The JSON form: Google sign-in is the default when its flag is ON.
            featureFlags: .googleSignInOff
        )
        sut.uiState.accountName = "   "

        await sut.save()

        XCTAssertNotNil(sut.uiState.validationError)
        XCTAssertFalse(sut.uiState.isSaved)
    }

    // Firebase save is NOT a no-op: it requires a non-empty Service Account JSON and
    // then performs a live `APIProviderFirebase.request(...)` network validation, which
    // (like the Apple `validateCredentials()` call) has no injection seam to stub
    // offline. We therefore assert the JSON-required guard that runs before any network
    // call: a valid name but no JSON must surface the "Service Account JSON is required."
    // error and persist nothing.
    func testSaveFirebaseAccountWithoutJSONShowsError() async {
        sut = AddAccountViewModel(
            providerType: .firebase,
            storage: mockStorage,
            keychain: mockKeychain,
            // The JSON form: Google sign-in is the default when its flag is ON.
            featureFlags: .googleSignInOff
        )
        sut.uiState.accountName = "My Firebase"   // valid name, but no Service Account JSON

        await sut.save()

        XCTAssertEqual(
            sut.uiState.validationError,
            String(localized: "Service Account JSON is required.")
        )
        XCTAssertFalse(sut.uiState.isSaved)

        let accounts: [AccountModel] = try! await mockStorage.fetchAll(AccountModel.self)
        XCTAssertTrue(accounts.isEmpty)
    }

    // MARK: - Firebase key format (regression: app config file pasted)
    //
    // A user retried 20 times with `google-services.json` and only saw
    // Foundation's "The data couldn't be read because it is missing.": the
    // offline check now names the problem, and `create_account` says which.

    private func assertFirebaseKeyRejected(
        json: String,
        issue: FirebaseServiceAccountKeyIssue,
        field: String?,
        code: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let analytics = MockAnalyticsTracker()
        sut = AddAccountViewModel(
            providerType: .firebase,
            storage: mockStorage,
            keychain: mockKeychain,
            analytics: analytics,
            featureFlags: .googleSignInOff
        )
        sut.uiState.accountName = "My Firebase"
        sut.uiState.firebaseJSON = json

        await sut.save()

        XCTAssertEqual(sut.uiState.validationError, issue.message, file: file, line: line)
        XCTAssertFalse(sut.uiState.isSaved, file: file, line: line)
        XCTAssertFalse(sut.uiState.isValidating, file: file, line: line)
        XCTAssertTrue(mockKeychain.storedKeys.isEmpty, file: file, line: line)
        let accounts: [AccountModel] = try await mockStorage.fetchAll(AccountModel.self)
        XCTAssertTrue(accounts.isEmpty, file: file, line: line)

        let parameters = try XCTUnwrap(createAccountParameters(analytics), file: file, line: line)
        XCTAssertEqual(parameters[AnalyticsParameterKey.result], .string("failure"), file: file, line: line)
        XCTAssertEqual(parameters[AnalyticsParameterKey.errorCategory], .string("validation"), file: file, line: line)
        XCTAssertEqual(parameters[AnalyticsParameterKey.errorCode], .string(code), file: file, line: line)
        XCTAssertEqual(parameters[AnalyticsParameterKey.errorField], field.map { .string($0) }, file: file, line: line)
        XCTAssertNil(parameters[AnalyticsParameterKey.errorType], file: file, line: line)
    }

    func testSaveFirebaseWithGoogleServicesJSONExplainsItIsTheAppConfigFile() async throws {
        try await assertFirebaseKeyRejected(json: FirebaseServiceAccountKeyFormatTests.googleServicesJSON,
                                            issue: .appConfigFile, field: nil, code: "app_config_file")
    }

    func testSaveFirebaseWithGoogleServiceInfoPlistExplainsItIsTheAppConfigFile() async throws {
        try await assertFirebaseKeyRejected(json: FirebaseServiceAccountKeyFormatTests.googleServiceInfoPlist,
                                            issue: .appConfigFile, field: nil, code: "app_config_file")
    }

    func testSaveFirebaseWithoutPrivateKeyNamesTheField() async throws {
        try await assertFirebaseKeyRejected(json: GooglePlayTestFixtures.serviceAccountJSON(privateKey: nil),
                                            issue: .missingField(.privateKey), field: "private_key", code: "missing_field")
    }

    func testSaveFirebaseWithNonJSONSaysSo() async throws {
        try await assertFirebaseKeyRejected(json: "hello", issue: .notJSON, field: nil, code: "not_json")
    }

    func testSaveFirebaseWithUnreadablePrivateKeyNeverShowsFrameworkText() async throws {
        // A well-formed file whose key isn't a usable RSA key: rejected before
        // any network call, with our copy instead of FirebaseAuthError's.
        try await assertFirebaseKeyRejected(json: GooglePlayTestFixtures.serviceAccountJSON(),
                                            issue: .unreadablePrivateKey, field: "private_key", code: "unreadable_private_key")
    }

    // MARK: - Apple Duplicate Relaxation (issue #66)
    //
    // The live check goes through `appleCredentialsValidator`, stubbed here:
    //   - Same key + same name  → blocked with the specific duplicate message
    //     (returns before any network call).
    //   - Same key + diff name  → NOT blocked; `save()` proceeds to the
    //     (stubbed, failing) validation, so the failure is NOT the duplicate.

    private let issuerUUID = "69a6de7f-1234-47e3-e053-5b8c7c11a4d1"
    private let validKeyID = "ABC1234567"

    /// A throwaway P-256 key, as the `.p8` App Store Connect downloads.
    private func makeP8() -> String {
        P256.Signing.PrivateKey().pemRepresentation
    }

    private final class AppleValidatorSpy {
        var calls: [AppleCredentials] = []
        var error: Error?
    }

    private func makeAppleSUT(
        validator: AppleValidatorSpy = AppleValidatorSpy(),
        analytics: AnalyticsTracking = MockAnalyticsTracker()
    ) -> AddAccountViewModel {
        AddAccountViewModel(
            providerType: .apple,
            storage: mockStorage,
            keychain: mockKeychain,
            appleCredentialsValidator: { credentials in
                validator.calls.append(credentials)
                if let error = validator.error { throw error }
            },
            analytics: analytics,
            featureFlags: .googleSignInOff
        )
    }

    /// Interpolated like production so the lookup hits the localized "%@" key
    /// (a literal name would be a different, untranslated key).
    private let duplicateError: String = {
        let existingName = "Existing"
        return String(localized: "An account with these credentials already exists: \"\(existingName)\".")
    }()

    /// Stores an existing Apple account named "Existing" with the given private key.
    private func seedExistingAppleAccount(privateKey: String) async throws {
        let existing = AccountModel(name: "Existing", providerType: .apple)
        try await mockStorage.save(existing, id: existing.id)
        mockKeychain.setObject(
            AppleCredentials(issuerID: issuerUUID, privateKeyID: validKeyID,
                             privateKey: AppStoreConnectKeyFormat.normalizedPrivateKeyBody(privateKey)),
            forKey: "credentials.\(existing.id)"
        )
    }

    func testSaveAppleSameKeySameNameIsBlocked() async throws {
        let key = makeP8()
        try await seedExistingAppleAccount(privateKey: key)

        let validator = AppleValidatorSpy()
        sut = makeAppleSUT(validator: validator)
        sut.uiState.accountName = "Existing"        // same name
        sut.uiState.issuerID = issuerUUID
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = key                // same key

        await sut.save()

        // Blocked at the duplicate check, before any network validation.
        XCTAssertEqual(sut.uiState.validationError, duplicateError)
        XCTAssertFalse(sut.uiState.isSaved)
        XCTAssertTrue(validator.calls.isEmpty)

        let accounts: [AccountModel] = try await mockStorage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.count, 1) // nothing new persisted
    }

    func testSaveAppleSameKeyDifferentNameIsNotBlockedByDuplicateCheck() async throws {
        let key = makeP8()
        try await seedExistingAppleAccount(privateKey: key)

        let validator = AppleValidatorSpy()
        validator.error = OfflineError.noConnection
        sut = makeAppleSUT(validator: validator)
        sut.uiState.accountName = "Different Role" // different name
        sut.uiState.issuerID = issuerUUID
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = key               // same key

        await sut.save()

        // The duplicate check must NOT block this: save() goes on to the
        // (failing) validation.
        XCTAssertNotEqual(sut.uiState.validationError, duplicateError)
        XCTAssertEqual(validator.calls.count, 1)
        XCTAssertFalse(sut.uiState.isSaved)
    }

    // MARK: - App Store Connect API key

    private func createAccountParameters(_ analytics: MockAnalyticsTracker) -> [String: AnalyticsValue]? {
        analytics.actions(of: .createAccount).last?.parameters
    }

    func testSaveIndividualKeyWithoutIssuerIDStoresAnEmptyIssuer() async throws {
        let analytics = MockAnalyticsTracker()
        let validator = AppleValidatorSpy()
        sut = makeAppleSUT(validator: validator, analytics: analytics)
        sut.uiState.appleKeyType = .individual
        let pem = makeP8()
        sut.uiState.accountName = "Me"
        sut.uiState.issuerID = "  \n"
        sut.uiState.privateKeyID = "\u{200B}\(validKeyID) \n"
        sut.uiState.privateKey = pem.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertTrue(sut.uiState.hasKeyFileCredentials, "An individual key has no Issuer ID")

        await sut.save()

        XCTAssertNil(sut.uiState.validationError)
        XCTAssertTrue(sut.uiState.isSaved)
        let sent = try XCTUnwrap(validator.calls.first)
        XCTAssertEqual(sent.issuerID, "")
        XCTAssertEqual(sent.privateKeyID, validKeyID)
        XCTAssertEqual(sent.privateKey, AppStoreConnectKeyFormat.normalizedPrivateKeyBody(pem))
        XCTAssertFalse(sent.privateKey.contains("-----"))

        let accounts = try await storedAccounts()
        let account = try XCTUnwrap(accounts.first)
        let stored: AppleCredentials? = mockKeychain.object(forKey: "credentials.\(account.id)")
        XCTAssertEqual(stored?.issuerID, "")
        XCTAssertEqual(stored?.privateKeyID, validKeyID)
        XCTAssertEqual(stored?.privateKey, sent.privateKey)

        XCTAssertEqual(analytics.actions(of: .createAccount), [
            .action(.createAccount, on: .addAccount, result: .success, parameters: [
                AnalyticsParameterKey.kind: .string(ProviderType.apple.rawValue),
                AnalyticsParameterKey.keyType: .string("individual")
            ])
        ])
    }

    func testSaveIndividualKeyWithTwelveCharacterKeyID_bugIndividualKeyIDRejected() async throws {
        let validator = AppleValidatorSpy()
        sut = makeAppleSUT(validator: validator)
        sut.uiState.appleKeyType = .individual
        sut.uiState.accountName = "Me"
        sut.uiState.privateKeyID = "QWER12TYUI34"
        sut.uiState.privateKey = makeP8()

        await sut.save()

        XCTAssertNil(sut.uiState.validationError)
        XCTAssertNil(sut.uiState.keyIssue)
        XCTAssertTrue(sut.uiState.isSaved)
        XCTAssertEqual(validator.calls.first?.privateKeyID, "QWER12TYUI34")
        XCTAssertEqual(validator.calls.first?.issuerID, "")
    }

    func testTeamKeyNeedsTheIssuerIDToContinue() {
        sut = makeAppleSUT()
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = makeP8()
        XCTAssertFalse(sut.uiState.hasKeyFileCredentials, "A team key needs its Issuer ID")

        sut.uiState.appleKeyType = .individual
        XCTAssertTrue(sut.uiState.hasKeyFileCredentials)
    }

    func testIndividualKeyNeverSendsATypedIssuerID() async throws {
        let analytics = MockAnalyticsTracker()
        let validator = AppleValidatorSpy()
        sut = makeAppleSUT(validator: validator, analytics: analytics)
        sut.uiState.appleKeyType = .individual
        sut.uiState.accountName = "Me"
        sut.uiState.issuerID = issuerUUID // left over from the team form
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = makeP8()

        await sut.save()

        XCTAssertTrue(sut.uiState.isSaved)
        XCTAssertEqual(validator.calls.first?.issuerID, "")
        XCTAssertEqual(createAccountParameters(analytics)?[AnalyticsParameterKey.keyType], .string("individual"))
    }

    func testTeamKeyWithoutIssuerIDIsRejectedLocally() async {
        await assertFormatFailure(issuerID: "", keyID: validKeyID, privateKey: makeP8(),
                                  field: .issuerID, message: AppStoreConnectKeyFormat.Copy.missingIssuerID)
    }

    func testSaveTeamKeyTracksTheTeamKeyType() async throws {
        let analytics = MockAnalyticsTracker()
        sut = makeAppleSUT(analytics: analytics)
        sut.uiState.accountName = "Team"
        sut.uiState.issuerID = issuerUUID.uppercased()
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = makeP8()

        await sut.save()

        XCTAssertTrue(sut.uiState.isSaved)
        XCTAssertEqual(createAccountParameters(analytics)?[AnalyticsParameterKey.keyType], .string("team"))
        XCTAssertNil(createAccountParameters(analytics)?[AnalyticsParameterKey.errorField])
    }

    /// Each local format failure: its message, the field it names, no network
    /// call and `validation` + `error_field` in analytics.
    private func assertFormatFailure(
        issuerID: String,
        keyID: String,
        privateKey: String,
        field: AppStoreConnectKeyField,
        message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let analytics = MockAnalyticsTracker()
        let validator = AppleValidatorSpy()
        sut = makeAppleSUT(validator: validator, analytics: analytics)
        sut.uiState.accountName = "Acme"
        sut.uiState.issuerID = issuerID
        sut.uiState.privateKeyID = keyID
        sut.uiState.privateKey = privateKey

        await sut.save()

        XCTAssertEqual(sut.uiState.validationError, message, file: file, line: line)
        XCTAssertEqual(sut.uiState.keyIssue?.field, field, file: file, line: line)
        XCTAssertFalse(sut.uiState.isSaved, file: file, line: line)
        XCTAssertFalse(sut.uiState.isValidating, file: file, line: line)
        XCTAssertTrue(validator.calls.isEmpty, "No network call", file: file, line: line)
        XCTAssertTrue(mockKeychain.storedKeys.isEmpty, file: file, line: line)
        let parameters = createAccountParameters(analytics)
        XCTAssertEqual(parameters?[AnalyticsParameterKey.result], .string("failure"), file: file, line: line)
        XCTAssertEqual(parameters?[AnalyticsParameterKey.errorCategory], .string("validation"), file: file, line: line)
        XCTAssertEqual(parameters?[AnalyticsParameterKey.errorField], .string(field.rawValue), file: file, line: line)
        // Never any key material or ID.
        for value in parameters?.values.map(\.stringValue) ?? [] {
            XCTAssertFalse([issuerID, keyID, privateKey].contains { !$0.isEmpty && value.contains($0) }, file: file, line: line)
        }
    }

    func testInvalidIssuerIDIsRejectedLocally() async {
        await assertFormatFailure(issuerID: "my-team-id", keyID: validKeyID, privateKey: makeP8(),
                                  field: .issuerID, message: AppStoreConnectKeyFormat.Copy.invalidIssuerID)
    }

    func testInvalidKeyIDIsRejectedLocally() async {
        await assertFormatFailure(issuerID: issuerUUID, keyID: "abc1234567", privateKey: makeP8(),
                                  field: .keyID, message: AppStoreConnectKeyFormat.Copy.invalidKeyID)
    }

    func testSwappedIDsAreRejectedLocally() async {
        await assertFormatFailure(issuerID: validKeyID, keyID: issuerUUID, privateKey: makeP8(),
                                  field: .swappedIDs, message: AppStoreConnectKeyFormat.Copy.swappedIDs)
    }

    func testUnreadablePrivateKeyIsRejectedLocally() async {
        await assertFormatFailure(issuerID: issuerUUID, keyID: validKeyID, privateKey: "not a key",
                                  field: .privateKey, message: AppStoreConnectKeyFormat.Copy.invalidPrivateKey)
    }

    func testEditingAFieldClearsTheKeyIssue() async {
        await assertFormatFailure(issuerID: issuerUUID, keyID: "abc1234567", privateKey: makeP8(),
                                  field: .keyID, message: AppStoreConnectKeyFormat.Copy.invalidKeyID)

        sut.uiState.privateKeyID = validKeyID

        XCTAssertNil(sut.uiState.keyIssue)
    }

    func testAppleRefusalShowsWhatToCheckAndStaysInvalidCredentials() async throws {
        let analytics = MockAnalyticsTracker()
        let validator = AppleValidatorSpy()
        validator.error = StackError.Auth(message: "401 NOT_AUTHORIZED secret detail")
        sut = makeAppleSUT(validator: validator, analytics: analytics)
        sut.uiState.appleKeyType = .individual
        sut.uiState.accountName = "Acme"
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = makeP8()

        await sut.save()

        XCTAssertEqual(sut.uiState.validationError, AddAccountViewModel.appleKeyRefusedMessage(for: .individual))
        XCTAssertEqual(validator.calls.count, 1)
        XCTAssertFalse(sut.uiState.isSaved)
        XCTAssertTrue(mockKeychain.storedKeys.isEmpty)
        let parameters = try XCTUnwrap(createAccountParameters(analytics))
        XCTAssertEqual(parameters[AnalyticsParameterKey.errorCategory], .string("invalid_credentials"))
        XCTAssertEqual(parameters[AnalyticsParameterKey.keyType], .string("individual"))
        XCTAssertNil(parameters[AnalyticsParameterKey.errorField])
        XCTAssertFalse(parameters.values.contains { $0.stringValue.contains("secret detail") })
    }

    func testAppleRefusalSendsTheStatusAndServerCodeOnly() async throws {
        let analytics = MockAnalyticsTracker()
        let validator = AppleValidatorSpy()
        let body = #"{"errors":[{"status":"401","code":"NOT_AUTHORIZED","title":"Authentication credentials are missing or invalid.","detail":"secret detail"}]}"#
        validator.error = StackError.Auth(message: "validation failed (401): \(body)")
        sut = makeAppleSUT(validator: validator, analytics: analytics)
        sut.uiState.accountName = "Acme"
        sut.uiState.issuerID = issuerUUID
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = makeP8()

        await sut.save()

        let parameters = try XCTUnwrap(createAccountParameters(analytics))
        XCTAssertEqual(parameters[AnalyticsParameterKey.errorCategory], .string("invalid_credentials"))
        XCTAssertEqual(parameters[AnalyticsParameterKey.httpStatus], .int(401))
        XCTAssertEqual(parameters[AnalyticsParameterKey.errorCode], .string("NOT_AUTHORIZED"))
        XCTAssertNil(parameters[AnalyticsParameterKey.errorType])
        XCTAssertFalse(parameters.values.contains { $0.stringValue.contains("secret") || $0.stringValue.contains("Authentication") })
    }

    func testUnclassifiedFailureSendsItsErrorType() async throws {
        let analytics = MockAnalyticsTracker()
        let validator = AppleValidatorSpy()
        validator.error = URLError(.notConnectedToInternet)
        sut = makeAppleSUT(validator: validator, analytics: analytics)
        sut.uiState.appleKeyType = .individual
        sut.uiState.accountName = "Acme"
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = makeP8()

        await sut.save()

        let parameters = try XCTUnwrap(createAccountParameters(analytics))
        XCTAssertEqual(parameters[AnalyticsParameterKey.errorCategory], .string("network"))
        XCTAssertEqual(parameters[AnalyticsParameterKey.errorType], .string("URLError.-1009"))
        XCTAssertNil(parameters[AnalyticsParameterKey.httpStatus])
    }

    func testEveryAttemptIsReportedToTheWizard() async {
        let validator = AppleValidatorSpy()
        validator.error = StackError.Http(status: 403, message: "x")
        sut = makeAppleSUT(validator: validator)
        sut.uiState.appleKeyType = .individual
        var attempts: [AnalyticsFailure?] = []
        sut.onAttempt = { attempts.append($0) }
        sut.uiState.accountName = "Acme"
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = makeP8()

        await sut.save()
        validator.error = nil
        await sut.save()

        XCTAssertEqual(attempts, [AnalyticsFailure(category: .forbidden, httpStatus: 403), nil])
    }

    func testAppleHTTP401AlsoShowsWhatToCheck() async {
        let validator = AppleValidatorSpy()
        validator.error = StackError.Http(status: 401, message: "x")
        sut = makeAppleSUT(validator: validator)
        sut.uiState.accountName = "Acme"
        sut.uiState.issuerID = issuerUUID
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = makeP8()

        await sut.save()

        XCTAssertEqual(sut.uiState.validationError, AddAccountViewModel.appleKeyRefusedMessage(for: .team))
    }

    func testOtherAppleErrorsKeepTheirCopy() async {
        let validator = AppleValidatorSpy()
        validator.error = StackError.Http(status: 403, message: "x")
        sut = makeAppleSUT(validator: validator)
        sut.uiState.accountName = "Acme"
        sut.uiState.issuerID = issuerUUID
        sut.uiState.privateKeyID = validKeyID
        sut.uiState.privateKey = makeP8()

        await sut.save()

        XCTAssertEqual(sut.uiState.validationError, StackError.Http(status: 403, message: "x").userFacingMessage)
        XCTAssertNotEqual(sut.uiState.validationError, AddAccountViewModel.appleKeyRefusedMessage(for: .team))
    }

    func testCheckKeyFileFormatNamesTheFieldAndTracksIt() {
        let analytics = MockAnalyticsTracker()
        sut = makeAppleSUT(analytics: analytics)
        sut.uiState.issuerID = validKeyID
        sut.uiState.privateKeyID = issuerUUID
        sut.uiState.privateKey = makeP8()

        XCTAssertFalse(sut.checkKeyFileFormat())

        XCTAssertEqual(sut.uiState.keyIssue?.field, .swappedIDs)
        XCTAssertEqual(analytics.actions(of: .createAccount), [
            .action(.createAccount, on: .addAccount, result: .failure, parameters: [
                AnalyticsParameterKey.kind: .string(ProviderType.apple.rawValue),
                AnalyticsParameterKey.keyType: .string("team"),
                AnalyticsParameterKey.errorCategory: .string("validation"),
                AnalyticsParameterKey.errorField: .string("swapped_ids")
            ])
        ])

        sut.uiState.issuerID = issuerUUID
        sut.uiState.privateKeyID = validKeyID
        XCTAssertTrue(sut.checkKeyFileFormat())
        XCTAssertNil(sut.uiState.keyIssue)
        XCTAssertEqual(analytics.actions(of: .createAccount).count, 1, "A passing check sends nothing")
    }

    func testCheckKeyFileFormatPassesForOtherProviders() {
        sut = makeGooglePlaySUT(connection: MockGooglePlayAccountConnection())
        XCTAssertTrue(sut.checkKeyFileFormat())
    }

    func testImportedFileNameFillsAnEmptyKeyID() {
        sut = makeAppleSUT()

        sut.privateKeyFileImported(fileName: "AuthKey_ABC1234567.p8")

        XCTAssertEqual(sut.uiState.privateKeyID, "ABC1234567")
        XCTAssertNil(sut.uiState.keyIDFileNameHint)
    }

    func testImportedFileNameHintsAtAnotherKeyID() {
        sut = makeAppleSUT()
        sut.uiState.privateKeyID = "ZZZ9999999"

        sut.privateKeyFileImported(fileName: "AuthKey_ABC1234567.p8")

        XCTAssertEqual(sut.uiState.privateKeyID, "ZZZ9999999", "A typed Key ID is never replaced")
        let suggested = "ABC1234567"
        XCTAssertEqual(sut.uiState.keyIDFileNameHint,
                       String(localized: "The file name suggests the Key ID \(suggested). Check that it matches the Key ID above.",
                              comment: "Add App Store Connect account: the imported AuthKey_<Key ID>.p8 file names another Key ID than the one typed. The argument is the Key ID from the file name."))

        sut.uiState.privateKeyID = "ABC1234567 "
        XCTAssertNil(sut.uiState.keyIDFileNameHint, "Gone once they match")
    }

    func testAnUnrelatedFileNameLeavesTheKeyIDAlone() {
        sut = makeAppleSUT()

        sut.privateKeyFileImported(fileName: "my-key.p8")

        XCTAssertEqual(sut.uiState.privateKeyID, "")
        XCTAssertNil(sut.uiState.keyIDFromFileName)
    }

    // MARK: - Google Play
    //
    // The live check (token exchange + Play Developer Reporting API through the
    // Rust core) sits behind `googlePlayConnectionFactory`, so these tests inject
    // `MockGooglePlayAccountConnection` and never touch the network.

    private func makeGooglePlaySUT(
        connection: MockGooglePlayAccountConnection,
        analytics: AnalyticsTracking = MockAnalyticsTracker()
    ) -> AddAccountViewModel {
        AddAccountViewModel(
            providerType: .googlePlay,
            storage: mockStorage,
            keychain: mockKeychain,
            googlePlayConnectionFactory: connection.factory,
            analytics: analytics,
            // The JSON form: Google sign-in is the default when its flag is ON.
            featureFlags: .googleSignInOff
        )
    }

    private func storedAccounts() async throws -> [AccountModel] {
        try await mockStorage.fetchAll(AccountModel.self)
    }

    func testSaveGooglePlayWithEmptyJSONShowsRequiredErrorAndSkipsValidation() async throws {
        let connection = MockGooglePlayAccountConnection()
        sut = makeGooglePlaySUT(connection: connection)
        sut.uiState.accountName = "My Play"
        sut.uiState.googlePlayJSON = "  \n "

        await sut.save()

        XCTAssertEqual(sut.uiState.validationError, String(localized: "Service Account JSON is required."))
        XCTAssertFalse(sut.uiState.isSaved)
        XCTAssertFalse(sut.uiState.isValidating)
        XCTAssertEqual(connection.validateCallCount, 0)
        let accounts = try await storedAccounts()
        XCTAssertTrue(accounts.isEmpty)
    }

    func testSaveGooglePlayWithMalformedJSONShowsParseErrorAndSkipsValidation() async throws {
        let connection = MockGooglePlayAccountConnection()
        sut = makeGooglePlaySUT(connection: connection)
        sut.uiState.accountName = "My Play"
        sut.uiState.googlePlayJSON = #"{"type": "service_account", "client_email": "#

        await sut.save()

        XCTAssertEqual(
            sut.uiState.validationError,
            GooglePlayServiceAccount.ParseError.malformedJSON.localizedDescription
        )
        XCTAssertFalse(sut.uiState.isSaved)
        XCTAssertEqual(connection.validateCallCount, 0)
        let accounts = try await storedAccounts()
        XCTAssertTrue(accounts.isEmpty)
    }

    func testSaveGooglePlayWithSameClientEmailIsBlockedAsDuplicate() async throws {
        // Existing account stored with a compact JSON of the same service account.
        let existing = AccountModel(name: "Existing", providerType: .googlePlay)
        try await mockStorage.save(existing, id: existing.id)
        let storedJSON = #"{"type":"service_account","client_email":"STACK-CONNECT@my-project.iam.gserviceaccount.com","private_key_id":"old-key","private_key":"-----BEGIN PRIVATE KEY-----\nA\n-----END PRIVATE KEY-----\n"}"#
        mockKeychain.setObject(GooglePlayCredentials(serviceAccountJSON: storedJSON), forKey: "credentials.\(existing.id)")

        let connection = MockGooglePlayAccountConnection()
        sut = makeGooglePlaySUT(connection: connection)
        sut.uiState.accountName = "Another name"
        // Re-downloaded key (new key id, pretty-printed) of the same service account.
        sut.uiState.googlePlayJSON = GooglePlayTestFixtures.serviceAccountJSON(privateKeyId: "new-key")

        await sut.save()

        XCTAssertEqual(sut.uiState.validationError, duplicateError)
        XCTAssertFalse(sut.uiState.isSaved)
        XCTAssertEqual(connection.validateCallCount, 0, "Duplicates are rejected before the network check")
        let accounts = try await storedAccounts()
        XCTAssertEqual(accounts.count, 1)
    }

    func testSaveGooglePlayValidationFailureShowsTranslatedMessageAndSavesNothing() async throws {
        let detail = "The service account is not invited in Play Console. Invite it under Users and permissions."
        let connection = MockGooglePlayAccountConnection()
        connection.validateHandler = { throw StackError.Auth(message: detail) }
        sut = makeGooglePlaySUT(connection: connection)
        sut.uiState.accountName = "My Play"
        sut.uiState.googlePlayJSON = GooglePlayTestFixtures.serviceAccountJSON()

        await sut.save()

        XCTAssertEqual(
            sut.uiState.validationError,
            GooglePlayErrorTranslator.friendlyMessage(for: StackError.Auth(message: detail))
        )
        XCTAssertTrue(sut.uiState.validationError?.contains(detail) == true)
        XCTAssertFalse(sut.uiState.isSaved)
        XCTAssertFalse(sut.uiState.isValidating)
        XCTAssertEqual(connection.validateCallCount, 1)
        let accounts = try await storedAccounts()
        XCTAssertTrue(accounts.isEmpty)
        XCTAssertTrue(mockKeychain.storedKeys.isEmpty, "No credentials may be stored when validation fails")
    }

    func testSaveGooglePlaySuccessSavesAccountAndKeychainEntry() async throws {
        // Another service account already exists: not a duplicate.
        let other = AccountModel(name: "Other", providerType: .googlePlay)
        try await mockStorage.save(other, id: other.id)
        mockKeychain.setObject(
            GooglePlayCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON(clientEmail: "other@proj.iam.gserviceaccount.com")),
            forKey: "credentials.\(other.id)"
        )

        let connection = MockGooglePlayAccountConnection()
        sut = makeGooglePlaySUT(connection: connection)
        let json = GooglePlayTestFixtures.serviceAccountJSON()
        sut.uiState.accountName = "  My Play  "
        sut.uiState.role = .developer // Picker hidden for Google Play: ignored.
        sut.uiState.googlePlayJSON = "\n" + json + "\n"

        await sut.save()

        XCTAssertNil(sut.uiState.validationError)
        XCTAssertTrue(sut.uiState.isSaved)
        XCTAssertEqual(connection.validateCallCount, 1)
        XCTAssertEqual(connection.credentials.map(\.serviceAccountJSON), [json])

        let accounts = try await storedAccounts()
        let created = try XCTUnwrap(accounts.first { $0.id != other.id })
        XCTAssertEqual(accounts.count, 2)
        XCTAssertEqual(created.name, "My Play")
        XCTAssertEqual(created.providerType, .googlePlay)
        XCTAssertEqual(created.role, .unspecified, "Google Play accounts keep the default role")

        // Storage format unchanged (plan D2): the whole trimmed JSON file.
        let saved: GooglePlayCredentials? = mockKeychain.object(forKey: "credentials.\(created.id)")
        XCTAssertEqual(saved?.serviceAccountJSON, json)
    }

    // MARK: - Analytics events

    func testSaveTracksTapAndFailureWhenValidationFails() async {
        let analytics = MockAnalyticsTracker()
        sut = AddAccountViewModel(
            providerType: .firebase,
            storage: mockStorage,
            keychain: mockKeychain,
            analytics: analytics,
            // The JSON form: Google sign-in is the default when its flag is ON.
            featureFlags: .googleSignInOff
        )
        sut.uiState.accountName = "Firebase"

        await sut.save()

        XCTAssertEqual(analytics.taps(of: .save), [.buttonTap(.save, on: .addAccount)])
        XCTAssertEqual(analytics.actions(of: .createAccount), [
            .action(.createAccount, on: .addAccount, result: .failure, parameters: [
                AnalyticsParameterKey.kind: .string(ProviderType.firebase.rawValue),
                AnalyticsParameterKey.errorCategory: .string("validation"),
                AnalyticsParameterKey.errorCode: .string("empty")
            ])
        ])
    }

    // The success outcome needs live credential validation (no offline seam, see
    // above), so only the guard paths are asserted here.
    func testSaveWithEmptyNameTracksFailure() async {
        let analytics = MockAnalyticsTracker()
        sut = AddAccountViewModel(
            providerType: .apple,
            storage: mockStorage,
            keychain: mockKeychain,
            analytics: analytics,
            // The JSON form: Google sign-in is the default when its flag is ON.
            featureFlags: .googleSignInOff
        )
        sut.uiState.accountName = "   "

        await sut.save()

        XCTAssertEqual(analytics.results(of: .createAccount), [.failure])
        XCTAssertEqual(errorCategories(analytics), [.validation])
    }

    // MARK: - Analytics error category

    private func errorCategories(_ analytics: MockAnalyticsTracker) -> [AnalyticsErrorCategory?] {
        analytics.actions(of: .createAccount).map { event in
            guard case .string(let raw)? = event.parameters[AnalyticsParameterKey.errorCategory] else { return nil }
            return AnalyticsErrorCategory(rawValue: raw)
        }
    }

    private func saveGooglePlay(
        json: String = GooglePlayTestFixtures.serviceAccountJSON(),
        developerId: String = "",
        validate: @escaping @Sendable () async throws -> Void = {}
    ) async -> MockAnalyticsTracker {
        let analytics = MockAnalyticsTracker()
        let connection = MockGooglePlayAccountConnection()
        connection.validateHandler = validate
        sut = makeGooglePlaySUT(connection: connection, analytics: analytics)
        sut.uiState.accountName = "My Play"
        sut.uiState.googlePlayJSON = json
        sut.uiState.googlePlayDeveloperId = developerId
        await sut.save()
        return analytics
    }

    func testInvalidDeveloperIdIsAValidationFailure() async {
        let analytics = await saveGooglePlay(developerId: "not an id")

        XCTAssertEqual(errorCategories(analytics), [.validation])
    }

    func testMalformedPlayKeyIsAValidationFailure() async {
        let analytics = await saveGooglePlay(json: #"{"type": "service_account", "client_email": "#)

        XCTAssertEqual(errorCategories(analytics), [.validation])
    }

    func testDuplicatePlayKeyIsADuplicateFailure() async throws {
        let existing = AccountModel(name: "Existing", providerType: .googlePlay)
        try await mockStorage.save(existing, id: existing.id)
        mockKeychain.setObject(
            GooglePlayCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON()),
            forKey: "credentials.\(existing.id)"
        )

        let analytics = await saveGooglePlay()

        XCTAssertEqual(errorCategories(analytics), [.duplicate])
    }

    func testRefusedKeyIsAnInvalidCredentialsFailureWithoutItsMessage() async throws {
        let analytics = await saveGooglePlay { throw StackError.Auth(message: "secret detail") }

        XCTAssertEqual(errorCategories(analytics), [.invalidCredentials])
        let parameters = try XCTUnwrap(analytics.actions(of: .createAccount).first?.parameters)
        XCTAssertFalse(parameters.values.contains { $0.stringValue.contains("secret detail") })
    }

    func testOfflineIsANetworkFailure() async {
        let analytics = await saveGooglePlay { throw OfflineError.noConnection }

        XCTAssertEqual(errorCategories(analytics), [.network])
    }

    func testForbiddenAndServerStatusesAreCategorised() async {
        let forbidden = await saveGooglePlay { throw StackError.Http(status: 403, message: "x") }
        let server = await saveGooglePlay { throw StackError.Http(status: 503, message: "x") }

        XCTAssertEqual(errorCategories(forbidden), [.forbidden])
        XCTAssertEqual(errorCategories(server), [.server])
    }

    func testStorageFailureIsAStorageFailure() async {
        await mockStorage.failSave(AccountModel.self)

        let analytics = await saveGooglePlay()

        XCTAssertFalse(sut.uiState.isSaved)
        XCTAssertFalse(sut.uiState.isValidating)
        XCTAssertEqual(errorCategories(analytics), [.storage])
    }

    func testSuccessSendsNoErrorCategoryAndPostsAccountsChange() async {
        let posted = expectation(forNotification: .accountsDidChange, object: nil)

        let analytics = await saveGooglePlay()

        await fulfillment(of: [posted], timeout: 1)
        XCTAssertEqual(analytics.results(of: .createAccount), [.success])
        XCTAssertEqual(errorCategories(analytics), [nil])
    }
}
