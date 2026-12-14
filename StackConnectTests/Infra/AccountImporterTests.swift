import XCTest
@testable import StackConnect

@MainActor
final class AccountImporterTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var sut: AccountImporter!

    private let password = "aVeryStrongPass123"

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        sut = AccountImporter(storage: storage, keychain: keychain, featureFlags: .googlePlayOn)
    }

    override func tearDown() async throws {
        sut = nil
        keychain = nil
        storage = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func makeImportFile(_ payload: [String: Any]) throws -> URL {
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        let encrypted = try AccountCrypto.encrypt(json: String(decoding: jsonData, as: UTF8.self), password: password)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("import-\(UUID().uuidString).scexport")
        try encrypted.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func googlePlayPayload(
        serviceAccountJSON: String = GooglePlayTestFixtures.serviceAccountJSON(),
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "name": "Shared Play",
            "providerType": "googlePlay",
            "createdAt": ISO8601DateFormatter().string(from: .now),
            "rules": ["apps": ["view"]],
            "credentials": ["serviceAccountJSON": serviceAccountJSON]
        ]
        payload.merge(extra) { _, new in new }
        return payload
    }

    /// Stores an existing Google Play account whose key is `json`.
    @discardableResult
    private func seedGooglePlayAccount(name: String = "Existing", json: String) async throws -> AccountModel {
        let account = AccountModel(name: name, providerType: .googlePlay)
        try await storage.save(account, id: account.id)
        keychain.setObject(GooglePlayCredentials(serviceAccountJSON: json), forKey: "credentials.\(account.id)")
        return account
    }

    private func importFile(
        _ payload: [String: Any],
        customName: String? = nil,
        options: AccountImporter.Options = AccountImporter.Options()
    ) async throws -> Result<AccountModel, AccountImportError> {
        let url = try makeImportFile(payload)
        return await sut.importAccount(from: url, password: password, customName: customName, options: options)
    }

    private func storedAccounts() async throws -> [AccountModel] {
        try await storage.fetchAll(AccountModel.self)
    }

    /// Interpolated like production so the lookup hits the localized "%@" key
    /// (a literal name would be a different, untranslated key).
    private let duplicateError: String = {
        let existingName = "Existing"
        return String(localized: "An account with these credentials already exists: \"\(existingName)\".")
    }()

    // MARK: - New Google Play accounts closed (googlePlayAccounts OFF)

    func testNewGooglePlayFileIsIgnoredWhileTheFlagIsOff() async throws {
        sut = AccountImporter(storage: storage, keychain: keychain, featureFlags: .googlePlayOff)

        let result = try await importFile(googlePlayPayload())

        guard case let .failure(error) = result else { return XCTFail("A Google Play file must be ignored") }
        XCTAssertEqual(error.reason, .invalidFile)
        XCTAssertFalse(error.message.contains("Google"), "The message must not name the store")
        let accounts = try await storedAccounts()
        XCTAssertTrue(accounts.isEmpty, "Nothing is saved")
        XCTAssertTrue(keychain.storedKeys.isEmpty, "Nothing reaches the keychain")
    }

    func testNewGooglePlayFileIsIgnoredEvenInAnotherListWhileTheFlagIsOff() async throws {
        sut = AccountImporter(storage: storage, keychain: keychain, featureFlags: .googlePlayOff)

        let result = try await importFile(googlePlayPayload(), options: .init(expectedProvider: .apple))

        guard case let .failure(error) = result else { return XCTFail("A Google Play file must be ignored") }
        XCTAssertFalse(error.message.contains("Google"), "No wrong-provider message naming Google Play")
    }

    func testAppleFileStillImportsWhileTheFlagIsOff() async throws {
        sut = AccountImporter(storage: storage, keychain: keychain, featureFlags: .googlePlayOff)
        let payload: [String: Any] = [
            "name": "Team", "providerType": "apple",
            "credentials": ["issuerID": "issuer", "privateKeyID": "KEY", "privateKey": "-----BEGIN PRIVATE KEY-----"]
        ]

        let imported = try await importFile(payload).get()

        XCTAssertEqual(imported.providerType, .apple)
    }

    /// Regression: re-importing a stored Google Play account is a reconnect,
    /// not a new account, so the flag OFF doesn't block it.
    func testReimportOfAStoredGooglePlayAccountWorksWhileTheFlagIsOff() async throws {
        let existing = try await seedGooglePlayAccount(json: GooglePlayTestFixtures.serviceAccountJSON())
        sut = AccountImporter(storage: storage, keychain: keychain, featureFlags: .googlePlayOff)

        let imported = try await importFile(
            googlePlayPayload(),
            options: AccountImporter.Options(expectedProvider: .googlePlay, replacingAccountId: existing.id)
        ).get()

        XCTAssertEqual(imported.id, existing.id, "Replaced in place")
        let accounts = try await storedAccounts()
        XCTAssertEqual(accounts.map(\.id), [existing.id])
    }

    func testNewGooglePlayFileIsIgnoredWhileTheFlagIsOffEvenWithAStoredOne() async throws {
        _ = try await seedGooglePlayAccount(json: GooglePlayTestFixtures.serviceAccountJSON())
        sut = AccountImporter(storage: storage, keychain: keychain, featureFlags: .googlePlayOff)

        let result = try await importFile(googlePlayPayload(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON(clientEmail: "other@p.iam.gserviceaccount.com")))

        guard case let .failure(error) = result else { return XCTFail("A new Google Play account must be refused") }
        XCTAssertEqual(error.reason, .invalidFile)
        let accounts = try await storedAccounts()
        XCTAssertEqual(accounts.count, 1, "Only the stored account")
    }

    // MARK: - Google Play success

    func testImportsAGooglePlayAccount() async throws {
        let json = GooglePlayTestFixtures.serviceAccountJSON()

        let imported = try await importFile(googlePlayPayload(serviceAccountJSON: json)).get()

        XCTAssertEqual(imported.providerType, .googlePlay)
        XCTAssertEqual(imported.name, "Shared Play")
        XCTAssertEqual(imported.origin, .imported)
        XCTAssertEqual(imported.rules.apps, [.view])
        let stored: GooglePlayCredentials? = keychain.object(forKey: "credentials.\(imported.id)")
        XCTAssertEqual(stored?.serviceAccountJSON, json, "Storage format unchanged: the whole key file")
        let accounts = try await storedAccounts()
        XCTAssertEqual(accounts.map(\.id), [imported.id])
    }

    func testGooglePlayRoleInTheFileIsIgnored() async throws {
        let imported = try await importFile(googlePlayPayload(extra: ["role": "admin"])).get()

        XCTAssertEqual(imported.role, .unspecified, "Google Play accounts keep the default role")
    }

    func testCustomNameWins() async throws {
        let imported = try await importFile(googlePlayPayload(), customName: "  Mine  ").get()

        XCTAssertEqual(imported.name, "Mine")
    }

    // MARK: - Google Play duplicates (client_email)

    func testSameServiceAccountWithDifferentFormattingIsADuplicate() async throws {
        // Stored compact, with an upper-cased e-mail and an older key id.
        let storedJSON = #"{"type":"service_account","client_email":"STACK-CONNECT@my-project.iam.gserviceaccount.com","private_key_id":"old-key","private_key":"-----BEGIN PRIVATE KEY-----\nA\n-----END PRIVATE KEY-----\n"}"#
        try await seedGooglePlayAccount(json: storedJSON)
        let keysBefore = keychain.storedKeys

        // Imported pretty-printed, lower-cased e-mail, new key id.
        let result = try await importFile(googlePlayPayload(
            serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON(privateKeyId: "new-key")
        ), customName: "Another name")

        XCTAssertEqual(result, .failure(AccountImportError(message: duplicateError, reason: .duplicate)))
        let accounts = try await storedAccounts()
        XCTAssertEqual(accounts.count, 1, "Nothing saved")
        XCTAssertEqual(keychain.storedKeys, keysBefore, "No credentials written")
    }

    func testDifferentServiceAccountIsNotADuplicate() async throws {
        try await seedGooglePlayAccount(
            json: GooglePlayTestFixtures.serviceAccountJSON(clientEmail: "other@proj.iam.gserviceaccount.com")
        )

        let result = try await importFile(googlePlayPayload())

        XCTAssertNoThrow(try result.get())
        let accounts = try await storedAccounts()
        XCTAssertEqual(accounts.count, 2)
    }

    func testReimportReplacingTheSameServiceAccountIsAllowed() async throws {
        let existing = try await seedGooglePlayAccount(json: GooglePlayTestFixtures.serviceAccountJSON())

        let imported = try await importFile(
            googlePlayPayload(),
            options: AccountImporter.Options(expectedProvider: .googlePlay, replacingAccountId: existing.id)
        ).get()

        XCTAssertEqual(imported.id, existing.id, "Replaced in place")
        let accounts = try await storedAccounts()
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts.first?.origin, .imported)
    }

    // MARK: - Google Play malformed key

    func testMalformedServiceAccountJSONIsRejectedAndNothingIsSaved() async throws {
        let result = try await importFile(googlePlayPayload(serviceAccountJSON: #"{"type": "service_account", "client_email": "#))

        XCTAssertEqual(result, .failure(AccountImportError(
            message: String(localized: "The Google Play service account key in this file is invalid. Ask the sender to export the account again."),
            reason: .invalidFile
        )))
        let accounts = try await storedAccounts()
        XCTAssertTrue(accounts.isEmpty)
        XCTAssertTrue(keychain.storedKeys.isEmpty)
    }

    func testServiceAccountJSONMissingAFieldIsRejected() async throws {
        let result = try await importFile(googlePlayPayload(
            serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON(privateKey: nil)
        ))

        XCTAssertThrowsError(try result.get())
        let accounts = try await storedAccounts()
        XCTAssertTrue(accounts.isEmpty)
        XCTAssertTrue(keychain.storedKeys.isEmpty)
    }

    func testMissingServiceAccountJSONKeepsTheLegacyMessage() async throws {
        var payload = googlePlayPayload()
        payload["credentials"] = ["somethingElse": "x"]

        let result = try await importFile(payload)

        XCTAssertEqual(result, .failure(AccountImportError(
            message: String(localized: "Invalid Google Play credentials. Required: serviceAccountJSON."),
            reason: .invalidFile
        )))
    }

    // MARK: - Provider filter

    func testExpectedProviderRejectsOtherProviders() async throws {
        let result = try await importFile(
            googlePlayPayload(),
            options: AccountImporter.Options(expectedProvider: .apple)
        )

        XCTAssertEqual(result, .failure(AccountImportError(
            message: String(localized: "This file contains a \(ProviderType.googlePlay.displayName) account, but this is the \(ProviderType.apple.displayName) section."),
            reason: .wrongProvider
        )))
        XCTAssertTrue(keychain.storedKeys.isEmpty)
    }

    // MARK: - Apple (regression)

    func testAppleImportStillWorks() async throws {
        let payload: [String: Any] = [
            "name": "Team",
            "providerType": "apple",
            "createdAt": ISO8601DateFormatter().string(from: .now),
            "role": "developer",
            "credentials": ["issuerID": "issuer", "privateKeyID": "kid", "privateKey": "pk"]
        ]

        let imported = try await importFile(payload).get()

        XCTAssertEqual(imported.role, .developer)
        XCTAssertEqual(imported.rules, AccountRules(), "Absent rules ⇒ no permissions")
        XCTAssertNil(imported.appsBundles)
        let stored: AppleCredentials? = keychain.object(forKey: "credentials.\(imported.id)")
        XCTAssertEqual(stored?.issuerID, "issuer")
        XCTAssertEqual(stored?.privateKey, "pk")
    }

    /// Files exported before the Projects removal carry a "projects" key:
    /// it is ignored and the account still imports, with no project rows.
    func testAnOldFileWithProjectsStillImports() async throws {
        let payload: [String: Any] = [
            "name": "Team",
            "providerType": "apple",
            "role": "developer",
            "credentials": ["issuerID": "issuer", "privateKeyID": "kid", "privateKey": "pk"],
            "projects": [["id": "p1", "name": "Old project", "links": []]]
        ]

        let imported = try await importFile(payload).get()

        XCTAssertEqual(imported.name, "Team")
        let accounts = try await storedAccounts()
        XCTAssertEqual(accounts.map(\.id), [imported.id])
    }

    func testAppleIndividualKeyWithoutIssuerIDImports() async throws {
        for credentials: [String: String] in [
            ["issuerID": "", "privateKeyID": "ABC1234567", "privateKey": "pk"],
            ["privateKeyID": "ABC1234567", "privateKey": "pk"]
        ] {
            let payload: [String: Any] = [
                "name": "Me \(credentials.count)",
                "providerType": "apple",
                "createdAt": ISO8601DateFormatter().string(from: .now),
                "credentials": credentials
            ]

            let imported = try await importFile(payload).get()

            let stored: AppleCredentials? = keychain.object(forKey: "credentials.\(imported.id)")
            XCTAssertEqual(stored?.issuerID, "")
            XCTAssertEqual(stored?.privateKeyID, "ABC1234567")
            XCTAssertEqual(stored?.isIndividualKey, true)
        }
    }

    // MARK: - Google Play developer ID (plan U3)

    func testOlderGooglePlayFileHasNoDeveloperId() async throws {
        let imported = try await importFile(googlePlayPayload()).get()

        XCTAssertNil(imported.googlePlayDeveloperId)
    }

    func testInvalidDeveloperIdInTheFileIsDropped() async throws {
        let imported = try await importFile(googlePlayPayload(extra: ["googlePlayDeveloperId": "not a number"])).get()

        XCTAssertNil(imported.googlePlayDeveloperId)
    }

    func testOldGooglePlayExportHasNoUsersPermission() async throws {
        let imported = try await importFile(googlePlayPayload()).get()

        XCTAssertFalse(imported.canView(.users), "Files without a `users` permission hide the Users tab (fail closed)")
    }

    // MARK: - Failure reasons (analytics `error_category`)

    func testWrongPasswordIsClassified() async throws {
        let url = try makeImportFile(googlePlayPayload())

        let result = await sut.importAccount(from: url, password: "not-the-password", customName: nil)

        guard case .failure(let error) = result else { return XCTFail("Expected a failure") }
        XCTAssertEqual(error.reason, .wrongPassword)
    }

    func testUnreadableFileIsAnInvalidFile() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).scexport")

        let result = await sut.importAccount(from: missing, password: password, customName: nil)

        guard case .failure(let error) = result else { return XCTFail("Expected a failure") }
        XCTAssertEqual(error.reason, .invalidFile)
    }

    func testStorageFailureIsClassified() async throws {
        await storage.failSave(AccountModel.self)

        let result = try await importFile(googlePlayPayload())

        guard case .failure(let error) = result else { return XCTFail("Expected a failure") }
        XCTAssertEqual(error.reason, .storage)
    }

    func testSuccessfulImportPostsAccountsChange() async throws {
        let posted = expectation(forNotification: .accountsDidChange, object: nil)

        _ = try await importFile(googlePlayPayload()).get()

        await fulfillment(of: [posted], timeout: 1)
    }
}
