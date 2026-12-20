import XCTest
@testable import StackConnect

/// `BackupReader`: decrypt, decode, validate and compare with this device,
/// writing nothing (plan `full-backup.md` §4.1, §6.1, §6.6).
@MainActor
final class BackupReaderTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var directory: URL!

    private let date = Date(timeIntervalSince1970: 1_797_000_000)
    private let password = "Northwind-Backup-2026"

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupReaderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        storage = nil
        keychain = nil
        directory = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// A reader whose "encryption" is the JSON itself, with `password` as
    /// the only one that opens it (fast: no PBKDF2).
    private func makeSUT(flags: FeatureFlags = .testing([.googlePlayAccounts: true]), password expected: String = "") -> BackupReader {
        BackupReader(storage: storage, keychain: keychain, featureFlags: flags, temporaryDirectory: directory) { data, password in
            guard password == expected else { throw AccountCryptoError.invalidPassword }
            guard let json = String(data: data, encoding: .utf8), json.hasPrefix("{") else { throw AccountCryptoError.invalidFileFormat }
            return json
        }
    }

    private func file(_ payload: BackupPayload) throws -> BackupFile {
        BackupFile(data: try payload.encoded(), fileName: "StackConnect-2026-12-20.scbackup")
    }

    private func payload(accounts: [BackupAccountDTO]? = nil, sections: BackupSections? = nil, schema: Int = BackupPayload.currentSchemaVersion) -> BackupPayload {
        var sections = sections ?? BackupSections()
        if let accounts { sections.accounts = accounts }
        return BackupPayload(createdAt: date, appVersion: "3.1.0", passwordProtected: false, sections: sections, schemaVersion: schema)
    }

    private func appleEntry(id: String = "file-asc", name: String = "Northwind", key: String = "PEM-NORTHWIND") -> BackupAccountDTO {
        BackupAccountDTO(
            account: BackupAccountModelDTO(AccountModel(id: id, name: name, providerType: .apple, createdAt: date)),
            credentials: ["issuerID": "issuer-1", "privateKeyID": "KEY1", "privateKey": key],
            needsSignIn: false
        )
    }

    private func githubEntry(id: String = "file-gh", token: String = "ghp_contoso") -> BackupAccountDTO {
        BackupAccountDTO(
            account: BackupAccountModelDTO(AccountModel(id: id, name: "Contoso GitHub", providerType: .github, createdAt: date, authMethod: .accessToken)),
            credentials: ["host": "github", "token": token],
            needsSignIn: false
        )
    }

    private func store(_ account: AccountModel) async throws {
        try await storage.save(account, id: account.id)
    }

    // MARK: - Opening

    func testAFileWithoutPasswordOpensWithTheRealCrypto() async throws {
        let payload = payload(accounts: [appleEntry()])
        let encrypted = try AccountCrypto.encrypt(json: String(decoding: try payload.encoded(), as: UTF8.self), password: "")
        let sut = BackupReader(storage: storage, keychain: keychain, featureFlags: .testing([:]), temporaryDirectory: directory)

        let preview = try await sut.open(BackupFile(data: encrypted, fileName: "a.scbackup"), password: "")

        XCTAssertEqual(preview.payload, payload)
        XCTAssertEqual(preview.accounts.map(\.id), ["file-asc"])
    }

    func testAProtectedFileAsksForItsPasswordAndRejectsAWrongOne() async throws {
        let payload = payload(accounts: [appleEntry()])
        let encrypted = try AccountCrypto.encrypt(json: String(decoding: try payload.encoded(), as: UTF8.self), password: password)
        let sut = BackupReader(storage: storage, keychain: keychain, featureFlags: .testing([:]), temporaryDirectory: directory)
        let file = BackupFile(data: encrypted, fileName: "a.scbackup")

        await assertThrows(.passwordRequired) { _ = try await sut.open(file, password: "") }
        await assertThrows(.wrongPassword) { _ = try await sut.open(file, password: "nope") }
        let preview = try await sut.open(file, password: password)
        XCTAssertEqual(preview.payload, payload)
    }

    func testRandomBytesAreUnreadable() async {
        let sut = makeSUT()
        await assertThrows(.unreadable) {
            _ = try await sut.open(BackupFile(data: Data([0x00, 0x01, 0x02]), fileName: "x.scbackup"), password: "")
        }
    }

    func testJSONThatIsNotABackupIsUnreadable() async {
        let sut = makeSUT()
        await assertThrows(.unreadable) {
            _ = try await sut.open(BackupFile(data: Data(#"{"hello":"world"}"#.utf8), fileName: "x.scbackup"), password: "")
        }
    }

    func testANewerSchemaIsRejected() async throws {
        let sut = makeSUT()
        let newer = try file(payload(schema: BackupPayload.currentSchemaVersion + 1))
        await assertThrows(.newerSchema(BackupPayload.currentSchemaVersion + 1)) { _ = try await sut.open(newer, password: "") }
    }

    func testAnUnknownSectionIsIgnored() async throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: try payload(accounts: [appleEntry()]).encoded()) as? [String: Any])
        var sections = try XCTUnwrap(json["sections"] as? [String: Any])
        sections["futureSection"] = ["anything": 1]
        json["sections"] = sections
        let data = try JSONSerialization.data(withJSONObject: json)

        let preview = try await makeSUT().open(BackupFile(data: data, fileName: "x.scbackup"), password: "")

        XCTAssertEqual(preview.accounts.count, 1)
    }

    // MARK: - Per-account exports

    func testAScexportIsRoutedByItsExtensionWithACopy() throws {
        let original = directory.appendingPathComponent("export-1.scexport")
        try Data("SCEX-account".utf8).write(to: original)

        XCTAssertThrowsError(try makeSUT().load(from: original)) { error in
            guard case .accountExport(let copy) = error as? BackupReadError else { return XCTFail("\(error)") }
            XCTAssertNotEqual(copy, original)
            XCTAssertEqual(copy.pathExtension, "scexport")
            XCTAssertEqual(try? Data(contentsOf: copy), Data("SCEX-account".utf8))
        }
    }

    func testAnAccountExportPayloadIsRoutedToo() async throws {
        let json = #"{"name":"Northwind","providerType":"apple","credentials":{}}"#
        let sut = makeSUT()
        do {
            _ = try await sut.open(BackupFile(data: Data(json.utf8), fileName: "renamed.scbackup"), password: "")
            XCTFail("expected an account export")
        } catch BackupReadError.accountExport(let copy) {
            XCTAssertEqual(copy.pathExtension, "scexport")
        }
    }

    func testAnEmptyFileIsUnreadable() throws {
        let url = directory.appendingPathComponent("empty.scbackup")
        try Data().write(to: url)
        XCTAssertThrowsError(try makeSUT().load(from: url)) { error in
            XCTAssertEqual(error as? BackupReadError, .unreadable)
        }
    }

    func testABackupIsLoadedWithItsName() throws {
        let url = directory.appendingPathComponent("StackConnect-2026-12-20.scbackup")
        try Data("{}".utf8).write(to: url)
        let file = try makeSUT().load(from: url)
        XCTAssertEqual(file.fileName, "StackConnect-2026-12-20.scbackup")
    }

    // MARK: - Comparison

    func testTheSameAppleKeyAndNameIsAlreadyHere() async throws {
        let local = AccountModel(id: "local-asc", name: "Northwind", providerType: .apple)
        try await store(local)
        keychain.setObject(AppleCredentials(issuerID: "issuer-1", privateKeyID: "KEY1", privateKey: "PEM-NORTHWIND"), forKey: "credentials.local-asc")

        let preview = try await makeSUT().open(try file(payload(accounts: [appleEntry(), appleEntry(id: "file-asc-2", name: "Contoso", key: "PEM-CONTOSO")])), password: "")

        XCTAssertEqual(preview.accounts[0].existingAccount?.id, "local-asc")
        XCTAssertNil(preview.accounts[1].existingAccount)
    }

    func testTheSameCodeHostTokenIsAlreadyHere() async throws {
        let local = AccountModel(id: "local-gh", name: "GitHub", providerType: .github, authMethod: .accessToken)
        try await store(local)
        CodeHostCredentials(host: .github, token: "ghp_contoso").save(accountId: "local-gh", keychain: keychain)

        let preview = try await makeSUT().open(try file(payload(accounts: [githubEntry()])), password: "")

        XCTAssertEqual(preview.accounts.first?.existingAccount?.id, "local-gh")
    }

    func testAPersonalLoginNeedsSignInAndMatchesByName() async throws {
        let local = AccountModel(id: "local-me", name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
        try await store(local)
        let entry = BackupAccountDTO(
            account: BackupAccountModelDTO(AccountModel(id: "file-me", name: "Personal", providerType: .apple, createdAt: date, authMethod: .appleIdSignIn)),
            credentials: nil,
            needsSignIn: true
        )

        let account = try await makeSUT().open(try file(payload(accounts: [entry])), password: "").accounts[0]

        XCTAssertTrue(account.needsSignIn)
        XCTAssertFalse(account.isUnusable)
        XCTAssertEqual(account.existingAccount?.id, "local-me")
    }

    func testInvalidCredentialsAreUnusable() async throws {
        var entry = appleEntry()
        entry.credentials = ["issuerID": "issuer-1"]

        let account = try await makeSUT().open(try file(payload(accounts: [entry])), password: "").accounts[0]

        XCTAssertTrue(account.isUnusable)
    }

    func testAStoreThisBuildCantAddIsHiddenWithoutBeingNamed() async throws {
        let play = BackupAccountDTO(
            account: BackupAccountModelDTO(AccountModel(id: "file-play", name: "Fabrikam Play", providerType: .googlePlay, createdAt: date)),
            credentials: ["serviceAccountJSON": GooglePlayTestFixtures.serviceAccountJSON()],
            needsSignIn: false
        )
        let backup = try file(payload(accounts: [appleEntry(), play]))

        let off = try await makeSUT(flags: .testing([.googlePlayAccounts: false])).open(backup, password: "")
        XCTAssertEqual(off.accounts.map(\.id), ["file-asc"])
        XCTAssertEqual(off.hiddenAccountCount, 1)

        let on = try await makeSUT(flags: .testing([.googlePlayAccounts: true])).open(backup, password: "")
        XCTAssertEqual(on.accounts.map(\.id), ["file-asc", "file-play"])
        XCTAssertEqual(on.hiddenAccountCount, 0)
    }

    func testReadingWritesNothing() async throws {
        let local = AccountModel(id: "local-asc", name: "Northwind", providerType: .apple)
        try await store(local)
        let keysBefore = keychain.storedKeys
        let savesBefore = await storage.saveCallCount

        _ = try await makeSUT().open(try file(payload(accounts: [appleEntry(), githubEntry()])), password: "")

        XCTAssertEqual(keychain.storedKeys, keysBefore)
        let savesAfter = await storage.saveCallCount
        XCTAssertEqual(savesAfter, savesBefore)
    }

    // MARK: - Preview

    func testTheDataItemsAndCountsComeFromTheFile() async throws {
        let project = StackProject(name: "Contoso", items: [.appStoreApp(accountId: "file-asc", appId: "1")], icon: .photo(fileName: "x.jpg"))
        let sections = BackupSections(
            projects: BackupProjectsDTO(groups: [], projects: [BackupProjectDTO(project, icon: .photo)],
                                        icons: [project.id.uuidString: BackupProjectPhotoDTO(type: .jpeg, data: Data([1]))]),
            authenticator: [],
            preferences: BackupPreferencesDTO(replyTemplates: [])
        )

        let preview = try await makeSUT().open(try file(payload(sections: sections)), password: "")

        XCTAssertEqual(preview.dataItems, [.projects, .authenticator, .preferences])
        XCTAssertEqual(preview.counts.projects, 1)
        XCTAssertEqual(preview.counts.projectPhotos, 1)
    }

    // MARK: - Assertions

    private func assertThrows(
        _ expected: BackupReadError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? BackupReadError, expected, file: file, line: line)
        }
    }
}
