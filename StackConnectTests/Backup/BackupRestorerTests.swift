import XCTest
import StackProtocols
@testable import StackConnect

/// `BackupRestorer` (plan `full-backup.md` §6.2–6.5, §3.2): conflicts, id
/// remapping, dependent items, keychain rollback, project icons, Home,
/// Authenticator and preferences.
@MainActor
final class BackupRestorerTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var preferences: MockKeyStorable!
    private var collapse: RecordingCollapseStore!
    private var iconStore: StackProjectIconFileStore!
    private var authenticator: MockAuthenticatorStore!
    private var device: MockDeviceOwnerAuthenticator!
    private var analytics: MockAnalyticsTracker!
    private var push: RecordingPushReconnector!
    private var restored: RecordingRestoredAccounts!
    private var accountsChanges = 0

    private let date = Date(timeIntervalSince1970: 1_797_000_000)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        preferences = MockKeyStorable()
        collapse = RecordingCollapseStore()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BackupRestorerTests-\(UUID().uuidString)")
        iconStore = StackProjectIconFileStore(directory: root.appendingPathComponent("icons"), stagingDirectory: root.appendingPathComponent("staging"))
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        authenticator = MockAuthenticatorStore()
        device = MockDeviceOwnerAuthenticator()
        analytics = MockAnalyticsTracker()
        push = RecordingPushReconnector()
        restored = RecordingRestoredAccounts()
        accountsChanges = 0
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        preferences = nil
        collapse = nil
        iconStore = nil
        authenticator = nil
        device = nil
        analytics = nil
        push = nil
        restored = nil
        try await super.tearDown()
    }

    private func makeSUT(storage: PersistentStorable? = nil) -> BackupRestorer {
        BackupRestorer(
            storage: storage ?? self.storage,
            keychain: keychain,
            preferences: preferences,
            collapseStore: collapse,
            iconStore: iconStore,
            authenticatorStore: authenticator,
            deviceAuthentication: device,
            analytics: analytics,
            pendingAppFlags: BackupPendingAppFlagsStore(storage: storage ?? self.storage, now: { [date] in date }),
            pushReconnector: push,
            restoredAccounts: restored,
            userProperties: analytics,
            postAccountsChange: { [weak self] in self?.accountsChanges += 1 }
        )
    }

    // MARK: - Fixtures

    private func apple(_ id: String, _ name: String, key: String) -> BackupAccountDTO {
        BackupAccountDTO(
            account: BackupAccountModelDTO(AccountModel(id: id, name: name, providerType: .apple, createdAt: date, role: .developer)),
            credentials: ["issuerID": "issuer", "privateKeyID": "KEY", "privateKey": key],
            needsSignIn: false
        )
    }

    private func firebase(_ id: String) -> BackupAccountDTO {
        BackupAccountDTO(
            account: BackupAccountModelDTO(AccountModel(id: id, name: "Contoso Firebase", providerType: .firebase, createdAt: date)),
            credentials: ["serviceAccountJSON": #"{"type":"service_account","client_email":"a@contoso.example"}"#],
            needsSignIn: false
        )
    }

    private func github(_ id: String) -> BackupAccountDTO {
        BackupAccountDTO(
            account: BackupAccountModelDTO(AccountModel(id: id, name: "Northwind GH", providerType: .github, createdAt: date, authMethod: .accessToken)),
            credentials: ["host": "github", "token": "ghp_northwind"],
            needsSignIn: false
        )
    }

    private func preview(
        _ accounts: [BackupPreviewAccount],
        sections: BackupSections = BackupSections()
    ) -> BackupPreview {
        var sections = sections
        sections.accounts = accounts.map(\.entry)
        return BackupPreview(
            payload: BackupPayload(createdAt: date, appVersion: "3.1.0", passwordProtected: false, sections: sections),
            accounts: accounts,
            hiddenAccountCount: 0
        )
    }

    private func new(_ entry: BackupAccountDTO) -> BackupPreviewAccount {
        BackupPreviewAccount(entry: entry, existingAccount: nil, isUnusable: false)
    }

    private func selection(_ ids: [String], choices: [String: BackupConflictChoice] = [:], data: Set<BackupExportDataItem> = []) -> BackupImportSelection {
        BackupImportSelection(accountIds: Set(ids), conflictChoices: choices, dataItems: data)
    }

    private func storedAccount(_ id: String) async throws -> AccountModel? {
        try await storage.fetch(AccountModel.self, id: id)
    }

    // MARK: - Accounts

    func testANewAccountKeepsItsFileIdAndCredentials() async throws {
        let report = await makeSUT().restore(preview([new(apple("file-1", "Northwind", key: "PEM-1"))]), selection: selection(["file-1"]))

        let saved = try await storedAccount("file-1")
        XCTAssertEqual(saved?.name, "Northwind")
        XCTAssertEqual(saved?.role, .developer)
        let credentials: AppleCredentials? = keychain.object(forKey: "credentials.file-1")
        XCTAssertEqual(credentials?.privateKey, "PEM-1")
        XCTAssertEqual(report.accounts.first?.outcome, .imported)
        XCTAssertEqual(report.importedCount, 1)
        XCTAssertEqual(accountsChanges, 1)
        XCTAssertEqual(restored.ids, ["file-1"])
    }

    func testAFileIdAlreadyUsedHereGetsANewOne() async throws {
        try await storage.save(AccountModel(id: "file-1", name: "Other", providerType: .firebase), id: "file-1")

        let report = await makeSUT().restore(preview([new(apple("file-1", "Northwind", key: "PEM-1"))]), selection: selection(["file-1"]))

        let localId = try XCTUnwrap(report.accounts.first?.account?.id)
        XCTAssertNotEqual(localId, "file-1")
        let value1 = try await storedAccount("file-1")?.name
        XCTAssertEqual(value1, "Other", "the local account is untouched")
        let value2 = try await storedAccount(localId)?.name
        XCTAssertEqual(value2, "Northwind")
    }

    func testReplaceWritesUnderTheLocalIdAndKeepsItsCreationDate() async throws {
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let local = AccountModel(id: "local-1", name: "Northwind (old)", providerType: .apple, createdAt: created, role: .admin)
        try await storage.save(local, id: local.id)
        keychain.setObject(AppleCredentials(issuerID: "issuer", privateKeyID: "KEY", privateKey: "PEM-OLD"), forKey: "credentials.local-1")

        let entry = BackupPreviewAccount(entry: apple("file-1", "Northwind", key: "PEM-NEW"), existingAccount: local, isUnusable: false)
        let report = await makeSUT().restore(preview([entry]), selection: selection(["file-1"], choices: ["file-1": .replace]))

        let saved = try await storedAccount("local-1")
        XCTAssertEqual(saved?.name, "Northwind")
        XCTAssertEqual(saved?.role, .developer, "fields come from the file")
        XCTAssertEqual(saved?.createdAt, created)
        let credentials: AppleCredentials? = keychain.object(forKey: "credentials.local-1")
        XCTAssertEqual(credentials?.privateKey, "PEM-NEW")
        let value3 = try await storedAccount("file-1")
        XCTAssertNil(value3)
        XCTAssertEqual(report.conflictChoiceValue, "replace")
    }

    func testKeepBothAddsACopyNamedTwo() async throws {
        let local = AccountModel(id: "local-1", name: "Northwind", providerType: .apple)
        try await storage.save(local, id: local.id)
        keychain.setObject(AppleCredentials(issuerID: "issuer", privateKeyID: "KEY", privateKey: "PEM-1"), forKey: "credentials.local-1")

        let entry = BackupPreviewAccount(entry: apple("file-1", "Northwind", key: "PEM-1"), existingAccount: local, isUnusable: false)
        let report = await makeSUT().restore(preview([entry]), selection: selection(["file-1"], choices: ["file-1": .keepBoth]))

        let copy = try XCTUnwrap(report.accounts.first?.account)
        XCTAssertNotEqual(copy.id, "local-1")
        XCTAssertEqual(copy.name, "Northwind (2)")
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.count, 2)
    }

    func testCopyNamesSkipTakenNumbers() {
        XCTAssertEqual(BackupRestorer.copyName("Northwind", taken: ["Northwind", "Northwind (2)"]), "Northwind (3)")
    }

    func testSkipWritesNothingAndLinksTheDataToTheLocalAccount() async throws {
        let local = AccountModel(id: "local-1", name: "Northwind", providerType: .apple)
        try await storage.save(local, id: local.id)
        let entry = BackupPreviewAccount(entry: apple("file-1", "Northwind", key: "PEM-1"), existingAccount: local, isUnusable: false)
        let item = StackProjectItem.appStoreApp(accountId: "file-1", appId: "100")
        let project = StackProject(name: "Contoso", items: [item], createdAt: date)
        let sections = BackupSections(projects: BackupProjectsDTO(groups: [], projects: [BackupProjectDTO(project, icon: nil)], icons: [:]))

        let report = await makeSUT().restore(preview([entry], sections: sections),
                                             selection: selection(["file-1"], choices: ["file-1": .skip], data: [.projects]))

        XCTAssertEqual(report.accounts.first?.outcome, .skipped)
        XCTAssertTrue(keychain.storedKeys.isEmpty)
        let saved = try await storage.fetch(StackProject.self, id: project.storageId)
        XCTAssertEqual(saved?.items, [.appStoreApp(accountId: "local-1", appId: "100")])
        XCTAssertEqual(report.unavailableProjectItems, 0)
    }

    func testAPersonalLoginIsSavedWithoutCredentials() async throws {
        let entry = BackupAccountDTO(
            account: BackupAccountModelDTO(AccountModel(id: "file-me", name: "Personal", providerType: .apple, createdAt: date, authMethod: .appleIdSignIn)),
            credentials: nil,
            needsSignIn: true
        )

        let report = await makeSUT().restore(preview([new(entry)]), selection: selection(["file-me"]))

        let value4 = try await storedAccount("file-me")?.authMethod
        XCTAssertEqual(value4, .appleIdSignIn)
        XCTAssertTrue(keychain.storedKeys.isEmpty)
        XCTAssertEqual(report.accounts.first?.needsSignIn, true)
    }

    func testUnusableCredentialsAreNotImported() async throws {
        let entry = BackupPreviewAccount(entry: apple("file-1", "Northwind", key: ""), existingAccount: nil, isUnusable: true)

        let report = await makeSUT().restore(preview([entry]), selection: selection(["file-1"]))

        XCTAssertEqual(report.accounts.first?.outcome, .failed(.invalidCredentials))
        let value5 = try await storedAccount("file-1")
        XCTAssertNil(value5)
        XCTAssertTrue(keychain.storedKeys.isEmpty)
    }

    func testAFailedSaveRemovesTheNewCredentials() async throws {
        await storage.failSave(AccountModel.self)

        let report = await makeSUT().restore(preview([new(apple("file-1", "Northwind", key: "PEM-1"))]), selection: selection(["file-1"]))

        XCTAssertEqual(report.accounts.first?.outcome, .failed(.storage))
        XCTAssertFalse(keychain.storedKeys.contains("credentials.file-1"), "never a half-written account")
        XCTAssertTrue(report.stoppedWithoutChanges, "nothing was written")
        XCTAssertEqual(accountsChanges, 0)
    }

    func testAFailedReplacePutsTheOldCredentialsBack() async throws {
        let local = AccountModel(id: "local-1", name: "Northwind", providerType: .apple)
        try await storage.save(local, id: local.id)
        keychain.setObject(AppleCredentials(issuerID: "issuer", privateKeyID: "KEY", privateKey: "PEM-OLD"), forKey: "credentials.local-1")
        await storage.failSave(AccountModel.self)

        let entry = BackupPreviewAccount(entry: apple("file-1", "Northwind", key: "PEM-NEW"), existingAccount: local, isUnusable: false)
        _ = await makeSUT().restore(preview([entry]), selection: selection(["file-1"], choices: ["file-1": .replace]))

        let credentials: AppleCredentials? = keychain.object(forKey: "credentials.local-1")
        XCTAssertEqual(credentials?.privateKey, "PEM-OLD")
    }

    func testAStoppedRunWritesNoOtherSection() async throws {
        await storage.failSave(AccountModel.self)
        let sections = BackupSections(preferences: BackupPreferencesDTO(preReviewChecklistEnabled: false))

        let report = await makeSUT().restore(preview([new(apple("file-1", "Northwind", key: "PEM-1"))], sections: sections),
                                             selection: selection(["file-1"], data: [.preferences]))

        XCTAssertTrue(report.stoppedWithoutChanges)
        XCTAssertEqual(report.sections, [BackupImportedSection(item: .preferences, outcome: .failed(.storage))])
        XCTAssertNil(preferences.bool(forKey: AppSetting.preReviewChecklistEnabled.rawValue))
    }

    func testOnePartFailingStillImportsTheRest() async throws {
        let failing = FailingFirstAccountStorage(base: storage)
        let report = await makeSUT(storage: failing).restore(
            preview([new(apple("file-1", "Northwind", key: "PEM-1")), new(apple("file-2", "Contoso", key: "PEM-2"))]),
            selection: selection(["file-1", "file-2"])
        )

        XCTAssertEqual(report.accounts.map(\.outcome), [.failed(.storage), .imported])
        XCTAssertFalse(report.stoppedWithoutChanges)
        XCTAssertFalse(keychain.storedKeys.contains("credentials.file-1"))
        XCTAssertTrue(keychain.storedKeys.contains("credentials.file-2"))
    }

    // MARK: - Progress

    func testTheRestoreReportsItsStepsAndAccountsInOrder() async throws {
        let failing = FailingFirstAccountStorage(base: storage)
        let sections = BackupSections(
            projects: BackupProjectsDTO(groups: [], projects: [], icons: [:]),
            home: BackupHomeDTO(nowLayout: nil, widgetConfigurations: [], collapsedAccountGroupIds: [])
        )
        var events: [BackupRestoreEvent] = []

        _ = await makeSUT(storage: failing).restore(
            preview([new(apple("file-1", "Northwind", key: "PEM-1")), new(apple("file-2", "Contoso", key: "PEM-2"))], sections: sections),
            selection: selection(["file-1", "file-2"], data: [.projects]),
            progress: { events.append($0) }
        )

        let names = events.map { event -> String in
            switch event {
            case .started(let step): return "start \(step.rawValue)"
            case .finished(let step, let succeeded): return "end \(step.rawValue) \(succeeded)"
            case .accountStarted(let id): return "account \(id)"
            case .accountFinished(let account): return "done \(account.fileId)"
            }
        }
        XCTAssertEqual(names, ["start preparing", "end preparing true", "start accounts",
                               "account file-1", "done file-1", "account file-2", "done file-2", "end accounts false",
                               "start projects", "end projects true"], "the Home is not selected; a failing account is a warning")
    }

    // MARK: - Remapping and dependent items

    func testIdsAreRemappedEverywhere() async throws {
        try await storage.save(AccountModel(id: "file-fb", name: "Taken", providerType: .apple), id: "file-fb")
        try await storage.save(AccountModel(id: "file-gh", name: "Taken", providerType: .apple), id: "file-gh")
        let projectItem = StackProjectItem.firebaseProject(accountId: "file-fb", projectId: "contoso-prod")
        let project = StackProject(name: "Contoso", items: [projectItem], createdAt: date)
        let sections = BackupSections(
            projects: BackupProjectsDTO(groups: [], projects: [BackupProjectDTO(project, icon: nil)], icons: [:]),
            home: BackupHomeDTO(
                nowLayout: NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .realtime, target: .firebaseProject(accountId: "file-fb", projectId: "contoso-prod"))]),
                widgetConfigurations: [HomeWidgetConfiguration(kind: .firebaseRealtime, firebaseProject: HomeWidgetFirebaseTarget(accountId: "file-fb", projectId: "contoso-prod", displayName: "Contoso"))],
                collapsedAccountGroupIds: ["code"]
            ),
            annotations: BackupAnnotationsDTO(records: [BackupRecordAnnotationDTO(RecordAnnotation(storageKey: "growth.project", recordId: "file-fb.contoso-prod", accountId: "file-fb", isFavorite: true))]),
            push: BackupPushDTO(watchedRepositories: [BackupWatchedRepositoryDTO(CIPushSubscription(
                accountId: "file-gh", host: .github, repositoryId: "github:northwind/app", repositoryName: "northwind/app",
                scope: .mine, hookId: "", hookURL: "", enabledAt: date))]),
            codeRepositories: [BackupCodeRepositoryDTO(accountId: "file-gh", repositoryId: "github:northwind/app", isFavorite: true, isArchived: false, sortIndex: 1)],
            preferences: BackupPreferencesDTO(replyTemplates: [BackupReplyTemplateDTO(ReplyTemplateModel(id: "tpl-1", accountId: "file-fb", title: "Thanks", body: "Thank you!"))])
        )

        let report = await makeSUT().restore(
            preview([new(firebase("file-fb")), new(github("file-gh"))], sections: sections),
            selection: selection(["file-fb", "file-gh"], data: [.projects, .home, .favorites, .push, .preferences])
        )
        let fb = try XCTUnwrap(report.accounts.first { $0.fileId == "file-fb" }?.account?.id)
        let gh = try XCTUnwrap(report.accounts.first { $0.fileId == "file-gh" }?.account?.id)
        XCTAssertNotEqual(fb, "file-fb")

        let savedProject = try await storage.fetch(StackProject.self, id: project.storageId)
        XCTAssertEqual(savedProject?.items, [.firebaseProject(accountId: fb, projectId: "contoso-prod")])
        let layout = try await storage.fetch(NowWidgetLayout.self, id: NowWidgetLayoutStore.storageId)
        XCTAssertEqual(layout?.widgets.first?.target, .firebaseProject(accountId: fb, projectId: "contoso-prod"))
        let widgets: [HomeWidgetConfiguration]? = preferences.object(forKey: HomeViewModel.widgetsStorageKey)
        XCTAssertEqual(widgets?.first?.firebaseProject?.accountId, fb)
        XCTAssertEqual(collapse.saved, ["code"])
        let records = try await AnnotationStore(storage: storage).annotations(storageKey: "growth.project", accountId: fb)
        XCTAssertEqual(records["\(fb).contoso-prod"]?.isFavorite, true)
        let repositories = try await AnnotationStore(storage: storage).annotations(storageKey: CodeRepository.storageKey, accountId: gh)
        XCTAssertEqual(repositories["\(gh).github:northwind/app"]?.sortIndex, 1)
        XCTAssertEqual(push.saved.last?.watchedRepositories.first?.accountId, gh)
        let template = try await storage.fetch(ReplyTemplateModel.self, id: "tpl-1")
        XCTAssertEqual(template?.accountId, fb)
        XCTAssertEqual(report.sections.map { $0.item }, [BackupExportDataItem]([.projects, .home, .favorites, .push, .preferences]))
        XCTAssertTrue(report.sections.allSatisfy { $0.outcome == BackupImportOutcome.imported })
    }

    func testDependentItemsOfAMissingAccount() async throws {
        let item = StackProjectItem.appStoreApp(accountId: "file-gone", appId: "100")
        let project = StackProject(name: "Contoso", items: [item], createdAt: date)
        let sections = BackupSections(
            projects: BackupProjectsDTO(groups: [], projects: [BackupProjectDTO(project, icon: nil)], icons: [:]),
            home: BackupHomeDTO(
                nowLayout: NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .live),
                                                     NowWidgetConfiguration(kind: .realtime, target: .firebaseProject(accountId: "file-gone", projectId: "p"))]),
                widgetConfigurations: [HomeWidgetConfiguration(kind: .firebaseRealtime, firebaseProject: HomeWidgetFirebaseTarget(accountId: "file-gone", projectId: "p", displayName: "P"))],
                collapsedAccountGroupIds: []
            ),
            push: BackupPushDTO(watchedRepositories: [BackupWatchedRepositoryDTO(CIPushSubscription(
                accountId: "file-gone", host: .github, repositoryId: "github:northwind/app", repositoryName: "northwind/app",
                scope: .mine, hookId: "", hookURL: "", enabledAt: date))])
        )

        let report = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.projects, .home, .push]))

        let saved = try await storage.fetch(StackProject.self, id: project.storageId)
        XCTAssertEqual(saved?.items, [item], "kept, shown as unavailable")
        XCTAssertEqual(report.unavailableProjectItems, 1)
        let layout = try await storage.fetch(NowWidgetLayout.self, id: NowWidgetLayoutStore.storageId)
        XCTAssertEqual(layout?.kinds, [.live])
        let widgets: [HomeWidgetConfiguration]? = preferences.object(forKey: HomeViewModel.widgetsStorageKey)
        XCTAssertEqual(widgets, [])
        XCTAssertEqual(report.droppedWidgets, 2)
        XCTAssertEqual(report.droppedWatchedRepositories, 1)
        XCTAssertTrue(push.saved.allSatisfy { $0.watchedRepositories.isEmpty })
    }

    func testStoreHooksAreRemappedAndQueuedWithTheRepositories() async throws {
        let sections = BackupSections(push: BackupPushDTO(
            appStoreApps: [BackupPushAppDTO(accountId: "file-nw", appId: "100"), BackupPushAppDTO(accountId: "file-gone", appId: "200")],
            appStoreRevenueApps: [BackupPushAppDTO(accountId: "file-nw", appId: "100")],
            googlePlayRevenue: [BackupGooglePlayRevenueDTO(accountId: "file-nw", apps: [.init(packageName: "com.northwind.app", name: "")],
                                                           categories: ["refund": false]),
                                BackupGooglePlayRevenueDTO(accountId: "file-gone", apps: [], categories: [:])]
        ))
        // Keep both: the file's account gets a new id here.
        let existing = AccountModel(id: "local-nw", name: "Northwind", providerType: .apple, createdAt: date)
        try await storage.save(existing, id: existing.id)
        let entry = BackupPreviewAccount(entry: apple("file-nw", "Northwind", key: "PEM-NW"), existingAccount: existing, isUnusable: false)

        let report = await makeSUT().restore(preview([entry], sections: sections),
                                             selection: selection(["file-nw"], choices: ["file-nw": .keepBoth], data: [.push]))

        let newId = try XCTUnwrap(report.accounts.first?.account?.id)
        XCTAssertNotEqual(newId, "file-nw")
        let pending = try XCTUnwrap(push.saved.last)
        XCTAssertEqual(pending.appStoreApps, [BackupPushAppDTO(accountId: newId, appId: "100")], "the gone account's app is dropped")
        XCTAssertEqual(pending.appStoreRevenueApps, [BackupPushAppDTO(accountId: newId, appId: "100")])
        XCTAssertEqual(pending.googlePlayRevenue.map(\.accountId), [newId])
        XCTAssertEqual(pending.googlePlayRevenue.first?.categories, ["refund": false])
        XCTAssertTrue(report.hasPendingPush)
        XCTAssertEqual(push.reconnectCalls, 0, "the result screen sends them")
    }

    func testNoPushSettingsMeansNothingPending() async {
        let report = await makeSUT().restore(preview([], sections: BackupSections(push: BackupPushDTO())), selection: selection([], data: [.push]))
        XCTAssertFalse(report.hasPendingPush)
        XCTAssertTrue(push.saved.isEmpty)
    }

    func testRecordIdsFollowTheirAccount() {
        XCTAssertEqual(BackupRestorer.remapRecordId("file-1.app-1", from: "file-1", to: "local-1"), "local-1.app-1")
        XCTAssertEqual(BackupRestorer.remapRecordId("app-1", from: "file-1", to: "local-1"), "app-1")
    }

    // MARK: - Project icons

    func testAPhotoIsWrittenUnderANewNameWithTheSameBytes() async throws {
        let photo = Data([0xFF, 0xD8, 0xFF, 0x01, 0x02])
        let project = StackProject(name: "Photo", createdAt: date, icon: .photo(fileName: "old-device.jpg"))
        let sections = BackupSections(projects: BackupProjectsDTO(
            groups: [], projects: [BackupProjectDTO(project, icon: .photo)],
            icons: [project.id.uuidString: BackupProjectPhotoDTO(type: .jpeg, data: photo)]
        ))

        _ = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.projects]))

        let saved = try await storage.fetch(StackProject.self, id: project.storageId)
        guard case .photo(let fileName)? = saved?.icon else { return XCTFail("\(String(describing: saved?.icon))") }
        XCTAssertNotEqual(fileName, "old-device.jpg")
        XCTAssertEqual(try Data(contentsOf: iconStore.url(for: fileName)), photo)
    }

    func testReplacingAProjectDeletesItsOldPhotoAfterTheSave() async throws {
        let oldFile = try iconStore.commit(staged: iconStore.stage(Data([0x01])))
        let project = StackProject(name: "Photo", createdAt: date, icon: .photo(fileName: oldFile))
        try await storage.save(project, id: project.storageId)
        let sections = BackupSections(projects: BackupProjectsDTO(
            groups: [], projects: [BackupProjectDTO(project, icon: .photo)],
            icons: [project.id.uuidString: BackupProjectPhotoDTO(type: .png, data: Data([0x89, 0x50, 0x4E, 0x47]))]
        ))

        _ = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.projects]))

        XCTAssertFalse(FileManager.default.fileExists(atPath: iconStore.url(for: oldFile).path()))
        let saved = try await storage.fetch(StackProject.self, id: project.storageId)
        guard case .photo(let newFile)? = saved?.icon else { return XCTFail() }
        XCTAssertTrue(FileManager.default.fileExists(atPath: iconStore.url(for: newFile).path()))
    }

    func testAFailedProjectSaveKeepsTheOldPhotoAndDropsTheNewOne() async throws {
        let oldFile = try iconStore.commit(staged: iconStore.stage(Data([0x01])))
        let project = StackProject(name: "Photo", createdAt: date, icon: .photo(fileName: oldFile))
        try await storage.save(project, id: project.storageId)
        await storage.failSave(StackProject.self)
        let sections = BackupSections(projects: BackupProjectsDTO(
            groups: [], projects: [BackupProjectDTO(project, icon: .photo)],
            icons: [project.id.uuidString: BackupProjectPhotoDTO(type: .png, data: Data([0x89, 0x50, 0x4E, 0x47]))]
        ))

        let report = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.projects]))

        XCTAssertTrue(FileManager.default.fileExists(atPath: iconStore.url(for: oldFile).path()))
        let files = try FileManager.default.contentsOfDirectory(atPath: iconStore.directory.path())
        XCTAssertEqual(files, [oldFile])
        XCTAssertEqual(report.sections.first?.outcome, .failed(.storage))
    }

    func testAMissingPhotoAndAnAppOfAMissingAccountFallBackToInitials() async throws {
        let appItem = StackProjectItem.appStoreApp(accountId: "file-gone", appId: "100")
        let photoProject = StackProject(name: "Photo", createdAt: date, icon: .photo(fileName: "x.jpg"))
        let appProject = StackProject(name: "App", items: [appItem], createdAt: date, icon: .app(appItem))
        let symbolProject = StackProject(name: "Symbol", createdAt: date, icon: .symbol("bolt.fill"))
        let sections = BackupSections(projects: BackupProjectsDTO(groups: [], projects: [
            BackupProjectDTO(photoProject, icon: .photo),
            BackupProjectDTO(appProject, icon: .app(appItem)),
            BackupProjectDTO(symbolProject, icon: .symbol("bolt.fill"))
        ], icons: [:]))

        _ = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.projects]))

        let value6 = try await storage.fetch(StackProject.self, id: photoProject.storageId)?.icon
        XCTAssertEqual(value6, .initials)
        let value7 = try await storage.fetch(StackProject.self, id: appProject.storageId)?.icon
        XCTAssertEqual(value7, .initials)
        let value8 = try await storage.fetch(StackProject.self, id: symbolProject.storageId)?.icon
        XCTAssertEqual(value8, .symbol("bolt.fill"))
    }

    // MARK: - Home, Authenticator, preferences

    func testTheHomeIsReplaced() async throws {
        try await storage.save(NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .attention)]), id: NowWidgetLayoutStore.storageId)
        preferences.setObject([HomeWidgetConfiguration(kind: .inReview)], forKey: HomeViewModel.widgetsStorageKey)
        let sections = BackupSections(home: BackupHomeDTO(nowLayout: NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .reviews)]),
                                                          widgetConfigurations: nil, collapsedAccountGroupIds: []))

        _ = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.home]))

        let value9 = try await storage.fetch(NowWidgetLayout.self, id: NowWidgetLayoutStore.storageId)?.kinds
        XCTAssertEqual(value9, [.reviews])
        XCTAssertNil(preferences.data(forKey: HomeViewModel.widgetsStorageKey), "the file had the default Home widgets")
    }

    func testTheAuthenticatorOnlyWhenSelected() async throws {
        let code = BackupAuthenticatorAccountDTO(AuthenticatorAccount(issuer: "Northwind", accountName: "dev@northwind.example", secret: Data([1, 2, 3])))
        let sections = BackupSections(authenticator: [code])

        _ = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.home]))
        XCTAssertTrue(authenticator.accounts.isEmpty)

        _ = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.authenticator]))
        XCTAssertEqual(authenticator.accounts.map(\.issuer), ["Northwind"])
        XCTAssertEqual(authenticator.accounts.first?.secret, Data([1, 2, 3]))
    }

    func testPreferencesAreApplied() async throws {
        let sections = BackupSections(preferences: BackupPreferencesDTO(
            preReviewChecklistEnabled: false, analyticsEnabled: false, appLockEnabled: true, appLockInterval: 300,
            authenticatorHideCodes: true, onboardingProfile: "developer"
        ))

        let report = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.preferences]))

        XCTAssertEqual(preferences.bool(forKey: AppSetting.preReviewChecklistEnabled.rawValue), false)
        XCTAssertEqual(preferences.bool(forKey: AppLockPreferences.Key.isEnabled), true)
        XCTAssertEqual(preferences.int(forKey: AppLockPreferences.Key.interval), 300)
        XCTAssertEqual(preferences.bool(forKey: AuthenticatorPreferences.Key.hideCodes), true)
        XCTAssertEqual(preferences.string(forKey: OnboardingProfile.storageKey), "developer")
        XCTAssertEqual(analytics.setEnabledCalls, [false], "through the analytics service")
        XCTAssertFalse(report.appLockNotApplied)
    }

    // MARK: - Profile

    func testTheProfileIsRestoredWithPreferencesUnchecked() async throws {
        var payload = preview([]).payload
        payload.profile = "support"
        let file = BackupPreview(payload: payload, accounts: [], hiddenAccountCount: 0)

        let report = await makeSUT().restore(file, selection: selection([], data: [.home]))

        XCTAssertEqual(preferences.string(forKey: OnboardingProfile.storageKey), "support")
        XCTAssertEqual(report.restoredProfile, "support", "the onboarding preselects it")
        XCTAssertEqual(analytics.userPropertyUpdates, [[.userProfile: "support"]])
        XCTAssertEqual(report.totalCount, 0, "not an item of the report")
    }

    func testAProfileInTheOldPreferencesPlaceIsRestoredToo() async throws {
        let sections = BackupSections(preferences: BackupPreferencesDTO(onboardingProfile: "admin"))

        let report = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: []))

        XCTAssertEqual(preferences.string(forKey: OnboardingProfile.storageKey), "admin")
        XCTAssertEqual(report.restoredProfile, "admin")
    }

    func testAnUnknownProfileIsIgnored() async throws {
        var payload = preview([]).payload
        payload.profile = "astronaut"
        let file = BackupPreview(payload: payload, accounts: [], hiddenAccountCount: 0)

        let report = await makeSUT().restore(file, selection: selection([], data: [.preferences]))

        XCTAssertNil(preferences.string(forKey: OnboardingProfile.storageKey))
        XCTAssertNil(report.restoredProfile)
        XCTAssertTrue(analytics.userPropertyUpdates.isEmpty)
    }

    func testTheAppLockStaysOffWithoutAPasscode() async throws {
        device.canAuthenticate = false
        let sections = BackupSections(preferences: BackupPreferencesDTO(appLockEnabled: true))

        let report = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.preferences]))

        XCTAssertNil(preferences.bool(forKey: AppLockPreferences.Key.isEnabled))
        XCTAssertTrue(report.appLockNotApplied)
    }

    // MARK: - After the first sync

    func testAppMarksWaitForTheFirstSyncThenApply() async throws {
        let sections = BackupSections(annotations: BackupAnnotationsDTO(appFlags: [
            BackupAppFlagsDTO(store: .appStore, accountId: "file-1", appId: "100", isFavorite: true, isArchived: false),
            BackupAppFlagsDTO(store: .googlePlay, accountId: "file-1", appId: "com.contoso.app", isFavorite: false, isArchived: true)
        ]))

        let report = await makeSUT().restore(preview([new(apple("file-1", "Northwind", key: "PEM-1"))], sections: sections),
                                             selection: selection(["file-1"], data: [.favorites]))
        XCTAssertEqual(report.pendingAppFlags, 2)

        // The first sync writes the rows.
        try await storage.save(AppModel(id: "100", name: "Northwind", bundleId: "com.northwind.app", accountId: "file-1"), id: "file-1.100")
        try await storage.save([GooglePlayAppItem(id: "p1", packageName: "com.contoso.app", isManuallyAdded: false)],
                               id: GooglePlayAppItem.cacheKey(accountId: "file-1"))
        let applied = await BackupPendingAppFlagsStore(storage: storage, now: { [date] in date }).applyPending()

        XCTAssertEqual(applied, 2)
        let value10 = try await storage.fetch(AppModel.self, id: "file-1.100")?.isFavorite
        XCTAssertEqual(value10, true)
        let value11 = try await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: "file-1"))?.first?.isArchived
        XCTAssertEqual(value11, true)
        let value12 = try await storage.fetch(BackupPendingAppFlags.self, id: BackupPendingAppFlags.storageId)
        XCTAssertNil(value12, "nothing left waiting")
    }

    func testPendingMarksExpireAfterThirtyDays() async throws {
        let store = BackupPendingAppFlagsStore(storage: storage, now: { [date] in date })
        try await store.add([BackupAppFlagsDTO(store: .appStore, accountId: "a", appId: "1", isFavorite: true, isArchived: false)])

        let later = BackupPendingAppFlagsStore(storage: storage, now: { [date] in date.addingTimeInterval(31 * 24 * 3600) })
        let value13 = await later.applyPending()
        XCTAssertEqual(value13, 0)
        let value14 = try await storage.fetch(BackupPendingAppFlags.self, id: BackupPendingAppFlags.storageId)
        XCTAssertNil(value14)
    }

    func testPushSettingsWaitForTheReconnector() async throws {
        let sections = BackupSections(push: BackupPushDTO(alertCategories: ["star": false]))

        _ = await makeSUT().restore(preview([], sections: sections), selection: selection([], data: [.push]))

        let value15 = try await storage.fetch(PushAlertPreferencesRecord.self, id: PushAlertPreferencesStore.storageId)?.categories
        XCTAssertEqual(value15, ["star": false])
        XCTAssertEqual(push.saved.last?.alertCategories, ["star": false])
    }
}

// MARK: - Doubles

final class RecordingCollapseStore: AccountGroupCollapseStoring {
    private(set) var saved: Set<String>?
    func collapsedGroupIds() -> Set<String> { saved ?? [] }
    func saveCollapsedGroupIds(_ ids: Set<String>) { saved = ids }
}

@MainActor
final class RecordingPushReconnector: BackupPushReconnecting {
    private(set) var saved: [BackupPendingPush] = []
    private(set) var reconnectCalls = 0
    var outcome: BackupPushReconnectOutcome = .nothingPending

    func save(_ pending: BackupPendingPush) async { saved.append(pending) }

    @discardableResult
    func reconnect() async -> BackupPushReconnectOutcome {
        reconnectCalls += 1
        return outcome
    }
}

@MainActor
final class RecordingRestoredAccounts: BackupRestoredAccountsStoring {
    private(set) var ids: [String] = []
    func record(accountId: String) { ids.append(accountId) }
    func restoredAt(accountId: String) -> Date? { nil }
}

/// Fails the first `AccountModel` save, then works.
final class FailingFirstAccountStorage: PersistentStorable, @unchecked Sendable {
    private let base: PersistentStorable
    private var failed = false

    init(base: PersistentStorable) { self.base = base }

    func save<T: Codable>(_ item: T, id: String) async throws {
        if T.self == AccountModel.self, !failed {
            failed = true
            throw CocoaError(.fileWriteUnknown)
        }
        try await base.save(item, id: id)
    }
    func fetch<T: Codable>(_ type: T.Type, id: String) async throws -> T? { try await base.fetch(type, id: id) }
    func fetchAll<T: Codable>(_ type: T.Type) async throws -> [T] { try await base.fetchAll(type) }
    func delete<T: Codable>(_ type: T.Type, id: String) async throws { try await base.delete(type, id: id) }
    func deleteAll<T: Codable>(_ type: T.Type) async throws { try await base.deleteAll(type) }
    func saveRecords(_ records: [PersistedRecord], typeName: String) async throws { try await base.saveRecords(records, typeName: typeName) }
    func fetchRecords(typeName: String, accountId: String) async throws -> [PersistedRecord] { try await base.fetchRecords(typeName: typeName, accountId: accountId) }
    func fetchRecord(typeName: String, id: String) async throws -> PersistedRecord? { try await base.fetchRecord(typeName: typeName, id: id) }
    func deleteRecords(typeName: String, accountId: String, exceptIds: Set<String>) async throws {
        try await base.deleteRecords(typeName: typeName, accountId: accountId, exceptIds: exceptIds)
    }
    func deleteRecords(typeName: String, ids: Set<String>) async throws { try await base.deleteRecords(typeName: typeName, ids: ids) }
    func replaceRecords(_ records: [PersistedRecord], typeName: String, accountId: String, isInSlice: @Sendable (PersistedRecord) -> Bool) async throws {
        try await base.replaceRecords(records, typeName: typeName, accountId: accountId, isInSlice: isInSlice)
    }
    func deleteAllRecords(accountId: String) async throws { try await base.deleteAllRecords(accountId: accountId) }
}
