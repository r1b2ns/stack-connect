import XCTest
@testable import StackConnect

/// The whole trip (plan `full-backup.md` §10): a fixture device is exported,
/// the file is opened on an empty device and everything is imported; a
/// backup of the new device then holds the same data.
@MainActor
final class BackupRoundTripTests: XCTestCase {

    private struct Device {
        let storage = MockPersistentStorable()
        let keychain = MockKeyStorable()
        let preferences = MockKeyStorable()
        let collapse: AccountGroupCollapseStore
        let iconStore: StackProjectIconFileStore
        let authenticator = MockAuthenticatorStore()
    }

    private var suites: [String] = []
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private let northwind = AccountModel(id: "acc-northwind", name: "Northwind", providerType: .apple,
                                         createdAt: Date(timeIntervalSince1970: 1_790_000_000))
    private let github = AccountModel(id: "acc-northwind-gh", name: "Northwind GH", providerType: .github,
                                      createdAt: Date(timeIntervalSince1970: 1_790_000_100), authMethod: .accessToken)

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        try await super.tearDown()
    }

    private func makeDevice() -> Device {
        let suite = "BackupRoundTripTests.\(UUID().uuidString)"
        suites.append(suite)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BackupRoundTripTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return Device(
            collapse: AccountGroupCollapseStore(defaults: UserDefaults(suiteName: suite) ?? .standard),
            iconStore: StackProjectIconFileStore(directory: root.appendingPathComponent("icons"), stagingDirectory: root.appendingPathComponent("staging"))
        )
    }

    private func builder(_ device: Device) -> BackupSnapshotBuilder {
        BackupSnapshotBuilder(
            storage: device.storage, credentialsReader: BackupCredentialsReader(keychain: device.keychain),
            preferences: device.preferences, collapseStore: device.collapse, iconStore: device.iconStore,
            authenticatorStore: device.authenticator, appVersion: "3.1.0", now: { [now] in now }
        )
    }

    private func seed(_ device: Device) async throws -> Data {
        for account in [northwind, github] {
            try await device.storage.save(account, id: account.id)
        }
        device.keychain.setObject(AppleCredentials(issuerID: "issuer-northwind", privateKeyID: "KEYNW", privateKey: "PEM-NW"),
                                  forKey: "credentials.\(northwind.id)")
        CodeHostCredentials(host: .github, token: "ghp_northwind_fake").save(accountId: github.id, keychain: device.keychain)

        let group = StackProjectGroup(name: "Clients", createdAt: now, sortIndex: 0)
        try await device.storage.save(group, id: group.storageId)
        let appItem = StackProjectItem.appStoreApp(accountId: northwind.id, appId: "100")
        let photo = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02])
        let fileName = try device.iconStore.commit(staged: device.iconStore.stage(photo))
        let projects = [
            StackProject(name: "Symbol", createdAt: now, sortIndex: 0, icon: .symbol("bolt.fill")),
            StackProject(name: "Photo", createdAt: now, sortIndex: 1, groupId: group.id, icon: .photo(fileName: fileName)),
            StackProject(name: "App", items: [appItem], createdAt: now, sortIndex: 2, favoriteItems: [appItem], color: .orange, icon: .app(appItem))
        ]
        for project in projects {
            try await device.storage.save(project, id: project.storageId)
        }

        try await device.storage.save(NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .live), NowWidgetConfiguration(kind: .reviews)]),
                                      id: NowWidgetLayoutStore.storageId)
        device.preferences.setObject([HomeWidgetConfiguration(kind: .inReview)], forKey: HomeViewModel.widgetsStorageKey)
        device.collapse.saveCollapsedGroupIds(["code"])

        let annotations = AnnotationStore(storage: device.storage)
        try await annotations.save(RecordAnnotation(storageKey: "stores.app", recordId: "100", accountId: northwind.id, isFavorite: true))
        try await annotations.save(RecordAnnotation(storageKey: CodeRepository.storageKey, recordId: "\(github.id).github:northwind/app",
                                                    accountId: github.id, isFavorite: true))

        try await device.storage.save(PushAlertPreferencesRecord(categories: ["star": false]), id: PushAlertPreferencesStore.storageId)
        try await device.storage.save(CIPushSubscriptionList(items: [CIPushSubscription(
            accountId: github.id, host: .github, repositoryId: "github:northwind/app", repositoryName: "northwind/app",
            scope: .mine, hookId: "hook-1", hookURL: "https://hooks.relay.invalid/1", enabledAt: now
        )]), id: CIPushSubscriptionStore.storageId)

        try device.authenticator.save([AuthenticatorAccount(issuer: "Contoso", accountName: "dev@contoso.example", secret: Data([9, 9, 9]), createdAt: now)])

        device.preferences.set(false, forKey: AppSetting.preReviewChecklistEnabled.rawValue)
        device.preferences.set(true, forKey: AppLockPreferences.Key.isEnabled)
        device.preferences.set(300, forKey: AppLockPreferences.Key.interval)
        device.preferences.set(true, forKey: AuthenticatorPreferences.Key.hideCodes)
        device.preferences.set("developer", forKey: OnboardingProfile.storageKey)
        try await device.storage.save(ReplyTemplateModel(id: "tpl-nw", accountId: northwind.id, title: "Thanks", body: "Thank you!",
                                                         createdAt: now, updatedAt: now), id: "tpl-nw")
        return photo
    }

    private func withoutDates(_ annotations: BackupAnnotationsDTO) -> BackupAnnotationsDTO {
        var copy = annotations
        copy.records = copy.records.map { record in
            var record = record
            record.updatedAt = .distantPast
            return record
        }
        return copy
    }

    func testAnExportedDeviceComesBackWhole() async throws {
        let source = makeDevice()
        let photo = try await seed(source)
        let exported = try await builder(source).build(.everything, passwordProtected: false).payload
        let json = try XCTUnwrap(String(data: exported.encoded(), encoding: .utf8))

        let target = makeDevice()
        let reader = BackupReader(storage: target.storage, keychain: target.keychain, decrypt: { _, _ in json })
        let preview = try await reader.open(BackupFile(data: Data("sealed".utf8), fileName: "StackConnect.scbackup"), password: "")
        XCTAssertTrue(preview.accounts.allSatisfy { !$0.isAlreadyHere })

        let push = RecordingPushReconnector()
        let restorer = BackupRestorer(
            storage: target.storage, keychain: target.keychain, preferences: target.preferences,
            collapseStore: target.collapse, iconStore: target.iconStore, authenticatorStore: target.authenticator,
            deviceAuthentication: MockDeviceOwnerAuthenticator(), analytics: MockAnalyticsTracker(),
            pendingAppFlags: BackupPendingAppFlagsStore(storage: target.storage, now: { [now] in now }),
            pushReconnector: push, restoredAccounts: RecordingRestoredAccounts(), postAccountsChange: {}
        )
        let selection = BackupImportSelection(accountIds: Set(preview.accounts.map { $0.entry.account.id }),
                                              conflictChoices: [:], dataItems: Set(preview.dataItems))
        let report = await restorer.restore(preview, selection: selection)

        XCTAssertEqual(report.failedCount, 0)
        XCTAssertEqual(report.importedCount, report.totalCount)

        let imported = try await builder(target).build(.everything, passwordProtected: false).payload.sections
        let original = exported.sections
        XCTAssertEqual(imported.accounts, original.accounts)
        XCTAssertEqual(imported.projects, original.projects)
        XCTAssertEqual(imported.projects?.icons.values.first?.data, photo, "the photo comes back byte for byte")
        XCTAssertEqual(imported.home, original.home)
        // Dates go through ISO 8601 with milliseconds.
        XCTAssertEqual(imported.annotations.map(withoutDates), original.annotations.map(withoutDates))
        XCTAssertEqual(imported.codeRepositories, original.codeRepositories)
        XCTAssertEqual(imported.authenticator, original.authenticator)
        XCTAssertEqual(imported.preferences, original.preferences)
        XCTAssertEqual(imported.push?.alertCategories, original.push?.alertCategories)
        // Hooks are device-bound: the followed repositories wait for the
        // reconnector, which creates them under this device's identity.
        XCTAssertEqual(push.saved.last?.watchedRepositories, original.push?.watchedRepositories)
    }
}
