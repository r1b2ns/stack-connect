import XCTest
@testable import StackConnect

/// Projects in the encrypted account file (flag `projects`, plan
/// `projects.md` §9 phase 6): what an export carries, the account id remap
/// and merge of an import, scoped exports and files without projects.
@MainActor
final class AccountProjectsTransferTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var storage: MockPersistentStorable!
    private var directory: URL!
    private var exporter: AccountExporter!

    private let password = "aVeryStrongPass123"
    private let flags = FeatureFlags.testing([.projects: true])
    private let other = "other-account"

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        storage = MockPersistentStorable()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AccountProjectsTransferTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        exporter = AccountExporter(keychain: keychain, directory: directory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        exporter = nil
        directory = nil
        storage = nil
        keychain = nil
        try await super.tearDown()
    }

    // MARK: - Fixtures

    private func makeAppleAccount() -> AccountModel {
        let account = AccountModel(name: "Team", providerType: .apple, role: .admin)
        keychain.setObject(AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "pk"), forKey: "credentials.\(account.id)")
        return account
    }

    private func unknownLink(accountId: String) throws -> LinkedItemRef {
        let json = #"{"type":"testFlightGroup","accountId":"\#(accountId)","groupId":"g1"}"#
        return try JSONDecoder().decode(LinkedItemRef.self, from: Data(json.utf8))
    }

    private func export(_ account: AccountModel, projects: [ProjectModel], appsBundles: [String]? = nil,
                        scoped: Set<String>? = nil) throws -> URL {
        try exporter.export(AccountExportRequest(
            account: account, exportName: "Shared", rules: .allPermissions, password: password,
            expirationDate: nil, appsBundles: appsBundles, projects: projects, scopedAppIdentifiers: scoped
        ))
    }

    private func decrypt(_ url: URL) throws -> [String: Any] {
        let json = try AccountCrypto.decrypt(data: try Data(contentsOf: url), password: password)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func importFile(_ url: URL, flags: FeatureFlags? = nil, store: ProjectStoring) async throws -> AccountModel {
        let importer = AccountImporter(storage: storage, keychain: MockKeyStorable(), featureFlags: flags ?? self.flags, projectStore: store)
        return try await importer.importAccount(from: url, password: password, customName: nil).get()
    }

    // MARK: - Round trip

    func testRoundTripCarriesTheAccountsLinksRemappedToTheImportedAccount() async throws {
        let account = makeAppleAccount()
        let mine = ProjectLink(item: .appStoreApp(accountId: account.id, appId: "1"))
        let theirs = ProjectLink(item: .appStoreApp(accountId: other, appId: "9"))
        let unknownMine = ProjectLink(item: try unknownLink(accountId: account.id))
        let unknownTheirs = ProjectLink(item: try unknownLink(accountId: other))
        let pin = HomeWidgetFirebaseTarget(accountId: other, projectId: "fb", displayName: "FB", accountName: nil)
        let shared = ProjectModel(
            name: "Trailhead", colorKey: .teal, icon: .linkedApp(linkId: theirs.id),
            links: [mine, theirs, unknownMine, unknownTheirs],
            dashboard: [HomeWidgetConfiguration(kind: .inReview), HomeWidgetConfiguration(kind: .firebaseStability, firebaseProject: pin)],
            sortIndex: 0
        )
        let foreign = ProjectModel(name: "Other team", links: [theirs], sortIndex: 1)

        let url = try export(account, projects: [shared, foreign])

        let written = try XCTUnwrap(try decrypt(url)[AccountProjectsTransfer.payloadKey] as? [Any])
        XCTAssertEqual(written.count, 1, "A project without a link of this account stays home")

        let store = ProjectStore(storage: storage, notificationCenter: NotificationCenter())
        let imported = try await importFile(url, store: store)

        XCTAssertNotEqual(imported.id, account.id, "The importer gives the account a new id")
        let projects = try await store.projects()
        let project = try XCTUnwrap(projects.first)
        XCTAssertEqual(projects.count, 1)
        XCTAssertEqual(project.id, shared.id, "Merged by project id")
        XCTAssertEqual(project.name, "Trailhead")
        XCTAssertEqual(project.colorKey, .teal)
        XCTAssertEqual(project.icon, .initials, "The icon pointed at a link that didn't travel")
        XCTAssertEqual(project.links.count, 2, "Only this account's links: the known one and the unknown one")
        XCTAssertEqual(project.links.first?.item, .appStoreApp(accountId: imported.id, appId: "1"))
        XCTAssertEqual(project.links.last?.item.rawAccountId, imported.id, "An unknown link is kept, its account remapped")
        XCTAssertNil(project.links.last?.item.service, "Still unknown: kept, never shown")
        XCTAssertEqual(project.dashboard.map(\.kind), [.inReview, .firebaseStability])
        XCTAssertNil(project.dashboard.last?.firebaseProject, "A pin of another account doesn't travel")
    }

    func testImportMergesIntoAStoredProjectWithoutTouchingTheUsersEdits() async throws {
        let account = makeAppleAccount()
        let projectId = UUID()
        let file = ProjectModel(id: projectId, name: "Trailhead", colorKey: .red, links: [
            ProjectLink(item: .appStoreApp(accountId: account.id, appId: "1")),
            ProjectLink(item: .appStoreApp(accountId: account.id, appId: "2"))
        ])
        let url = try export(account, projects: [file])

        let local = ProjectModel(id: projectId, name: "My Trailhead", colorKey: .blue,
                                 links: [ProjectLink(item: .googlePlayApp(accountId: "play", packageName: "com.trail"))])
        let store = MockProjectStore(projects: [local])
        let imported = try await importFile(url, store: store)

        let merged = try await XCTUnwrapAsync(await store.stored[projectId])
        XCTAssertEqual(merged.name, "My Trailhead", "The user's name stays")
        XCTAssertEqual(merged.colorKey, .blue)
        XCTAssertEqual(merged.links.map(\.item), [
            .googlePlayApp(accountId: "play", packageName: "com.trail"),
            .appStoreApp(accountId: imported.id, appId: "1"),
            .appStoreApp(accountId: imported.id, appId: "2")
        ])
    }

    func testProjectStoreImportAddsOnlyMissingLinksAndAppendsNewProjects() async throws {
        let store = ProjectStore(storage: storage, notificationCenter: NotificationCenter())
        let existing = try await store.create(name: "Kept", color: .green, items: [.appStoreApp(accountId: "a", appId: "1")])
        let incomingExisting = ProjectModel(id: existing.id, name: "Renamed?", links: [
            ProjectLink(item: .appStoreApp(accountId: "a", appId: "1")),
            ProjectLink(item: .appStoreApp(accountId: "a", appId: "2"))
        ])
        let incomingNew = ProjectModel(name: "  New  ", links: [
            ProjectLink(item: .appStoreApp(accountId: "a", appId: "3")),
            ProjectLink(item: .appStoreApp(accountId: "a", appId: "3"))
        ], sortIndex: 0)
        let unnamed = ProjectModel(name: "   ")

        let result = try await store.importProjects([incomingExisting, incomingNew, unnamed])

        XCTAssertEqual(result, ProjectImportResult(created: 1, linksAdded: 1))
        let projects = try await store.projects()
        XCTAssertEqual(projects.map(\.name), ["Kept", "New"], "New projects go to the end; a nameless one is skipped")
        XCTAssertEqual(projects[0].links.map(\.item), [.appStoreApp(accountId: "a", appId: "1"), .appStoreApp(accountId: "a", appId: "2")])
        XCTAssertEqual(projects[1].links.count, 1, "Deduped")
        XCTAssertEqual(projects[1].sortIndex, existing.sortIndex + 1)

        let again = try await store.importProjects([incomingExisting, incomingNew])
        XCTAssertFalse(again.changedAnything, "Importing the same file twice changes nothing")
    }

    // MARK: - Partial export

    func testScopedExportLeavesOutLinksToAppsOutsideTheScope() throws {
        let account = makeAppleAccount()
        let project = ProjectModel(name: "Suite", links: [
            ProjectLink(item: .appStoreApp(accountId: account.id, appId: "1")),
            ProjectLink(item: .appStoreApp(accountId: account.id, appId: "2"))
        ])
        let apps = [
            ExportableApp(id: "1", name: "One", bundleId: "com.one", iconURL: nil),
            ExportableApp(id: "2", name: "Two", bundleId: "com.two", iconURL: nil)
        ]
        let scope = AccountExportScope.appIdentifiers(of: apps, appsBundles: ["com.one"])
        XCTAssertNil(AccountExportScope.appIdentifiers(of: apps, appsBundles: nil), "No scope: every app")
        XCTAssertNil(AccountExportScope.appIdentifiers(of: apps, appsBundles: []), "Empty scope: every app")

        let url = try export(account, projects: [project], appsBundles: ["com.one"], scoped: scope)

        let carried = AccountProjectsTransfer.projects(fromJSONObject: try decrypt(url)[AccountProjectsTransfer.payloadKey])
        XCTAssertEqual(carried.first?.links.map(\.item), [.appStoreApp(accountId: account.id, appId: "1")])

        let outOfScope = AccountProjectsTransfer.exportable([project], accountId: account.id, appIdentifiers: ["com.three"])
        XCTAssertEqual(outOfScope, [], "No link left: the project doesn't travel")
    }

    func testGooglePlayLinksFollowThePackageScope() {
        let project = ProjectModel(name: "Play", links: [
            ProjectLink(item: .googlePlayApp(accountId: "play", packageName: "com.one")),
            ProjectLink(item: .googlePlayApp(accountId: "play", packageName: "com.two"))
        ])

        let carried = AccountProjectsTransfer.exportable([project], accountId: "play", appIdentifiers: ["com.two"])

        XCTAssertEqual(carried.first?.links.map(\.item), [.googlePlayApp(accountId: "play", packageName: "com.two")])
    }

    func testNoProjectWritesNoKey() throws {
        let url = try export(makeAppleAccount(), projects: [])

        XCTAssertNil(try decrypt(url)[AccountProjectsTransfer.payloadKey])
    }

    func testExportReadsNoProjectWhileTheFlagIsOff() async throws {
        let project = ProjectModel(name: "Hidden")
        try await storage.save(project, id: project.storageId)

        let on = await AccountExportScope.projects(storage: storage, featureFlags: flags)
        let off = await AccountExportScope.projects(storage: storage, featureFlags: .testing([.projects: false]))

        XCTAssertEqual(on.map(\.id), [project.id])
        XCTAssertEqual(off, [])
    }

    // MARK: - Old files and the flag

    func testAFileWithoutProjectsImportsAsBefore() async throws {
        let account = makeAppleAccount()
        let legacyJSON = try XCTUnwrap(AccountExportPayloadBuilder.makeJSON(
            account: account, exportName: "Legacy", rules: .allPermissions, expirationDate: nil, appsBundles: nil,
            credentials: AccountTransferCredentials.exportPayload(for: account, keychain: keychain)
        ))
        let url = directory.appendingPathComponent("legacy.scexport")
        try AccountCrypto.encrypt(json: legacyJSON, password: password).write(to: url)
        let store = MockProjectStore()

        let imported = try await importFile(url, store: store)

        XCTAssertEqual(imported.name, "Legacy")
        let stored = await store.stored
        XCTAssertTrue(stored.isEmpty)
    }

    func testFlagOffImportsTheAccountButNoProject() async throws {
        let account = makeAppleAccount()
        let url = try export(account, projects: [ProjectModel(name: "Trailhead", links: [ProjectLink(item: .appStoreApp(accountId: account.id, appId: "1"))])])
        let store = MockProjectStore()

        let imported = try await importFile(url, flags: .testing([.projects: false]), store: store)

        XCTAssertEqual(imported.providerType, .apple)
        let stored = await store.stored
        XCTAssertTrue(stored.isEmpty)
    }

    func testAnUnreadableProjectDoesNotLoseTheOthers() throws {
        let good = ProjectModel(name: "Good", links: [ProjectLink(item: .appStoreApp(accountId: "a", appId: "1"))])
        let object = try XCTUnwrap(AccountProjectsTransfer.jsonObject(for: [good]) as? [Any])

        let mixed: [Any] = [["name": "No id"], "junk"] + object
        let read = AccountProjectsTransfer.projects(fromJSONObject: mixed)

        XCTAssertEqual(read.map(\.id), [good.id])
        XCTAssertEqual(AccountProjectsTransfer.projects(fromJSONObject: nil), [])
        XCTAssertEqual(AccountProjectsTransfer.projects(fromJSONObject: "not an array"), [])
    }

    func testRemapDropsOtherAccountsLinksAndProjectsLeftEmpty() throws {
        let project = ProjectModel(name: "Mixed", links: [
            ProjectLink(item: .appStoreApp(accountId: "old", appId: "1")),
            ProjectLink(item: .firebaseProject(accountId: "intruder", projectId: "p"))
        ])
        let onlyIntruder = ProjectModel(name: "Intruder", links: [ProjectLink(item: .appStoreApp(accountId: "intruder", appId: "1"))])

        let remapped = AccountProjectsTransfer.remapped([project, onlyIntruder], from: "old", to: "new")

        XCTAssertEqual(remapped.map(\.name), ["Mixed"])
        XCTAssertEqual(remapped.first?.links.map(\.item), [.appStoreApp(accountId: "new", appId: "1")])
    }
}

/// `XCTUnwrap` for a value read across an actor.
private func XCTUnwrapAsync<T>(_ value: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    let resolved = try await value()
    return try XCTUnwrap(resolved, file: file, line: line)
}
