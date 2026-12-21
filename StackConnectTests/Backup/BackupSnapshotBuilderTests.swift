import XCTest
@testable import StackConnect

@MainActor
final class BackupSnapshotBuilderTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var preferences: MockKeyStorable!
    private var collapseDefaults: UserDefaults!
    private var collapseSuite: String!
    private var iconStore: StackProjectIconFileStore!
    private var authenticator: MockAuthenticatorStore!
    private var sut: BackupSnapshotBuilder!

    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    // Fictional fixture accounts.
    private let northwind = AccountModel(id: "acc-northwind", name: "Northwind", providerType: .apple,
                                         createdAt: Date(timeIntervalSince1970: 1_790_000_000))
    private let contosoPlay = AccountModel(id: "acc-contoso-play", name: "Contoso Play", providerType: .googlePlay,
                                           createdAt: Date(timeIntervalSince1970: 1_790_000_100))
    private let contosoGoogle = AccountModel(id: "acc-contoso-google", name: "Contoso Google", providerType: .firebase,
                                             createdAt: Date(timeIntervalSince1970: 1_790_000_200), authMethod: .googleSignIn)
    private let northwindGitHub = AccountModel(id: "acc-northwind-gh", name: "Northwind GH", providerType: .github,
                                               createdAt: Date(timeIntervalSince1970: 1_790_000_300), authMethod: .accessToken)
    private let fabrikam = AccountModel(id: "acc-fabrikam", name: "Fabrikam", providerType: .apple,
                                        createdAt: Date(timeIntervalSince1970: 1_790_000_400))

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        preferences = MockKeyStorable()
        collapseSuite = "BackupSnapshotBuilderTests.\(UUID().uuidString)"
        collapseDefaults = UserDefaults(suiteName: collapseSuite)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BackupSnapshotBuilderTests-\(UUID().uuidString)")
        iconStore = StackProjectIconFileStore(directory: root.appendingPathComponent("icons"), stagingDirectory: root.appendingPathComponent("staging"))
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        authenticator = MockAuthenticatorStore()
        sut = makeSUT()
    }

    override func tearDown() async throws {
        collapseDefaults.removePersistentDomain(forName: collapseSuite)
        sut = nil
        authenticator = nil
        iconStore = nil
        collapseDefaults = nil
        preferences = nil
        keychain = nil
        storage = nil
        try await super.tearDown()
    }

    private var pushHooks = BackupPushHookSources.none

    private func makeSUT() -> BackupSnapshotBuilder {
        BackupSnapshotBuilder(
            storage: storage,
            credentialsReader: BackupCredentialsReader(keychain: keychain),
            preferences: preferences,
            collapseStore: AccountGroupCollapseStore(defaults: collapseDefaults),
            iconStore: iconStore,
            authenticatorStore: authenticator,
            pushHooks: pushHooks,
            appVersion: "3.1.0",
            now: { [now] in now }
        )
    }

    // MARK: - Fixture device

    /// A device with one account of each kind, a project of each icon kind,
    /// a Home, annotations, push data (with relay data that must stay
    /// behind), an Authenticator account and preferences.
    @discardableResult
    private func seedDevice() async throws -> (photo: Data, projectIds: [String: UUID]) {
        for account in [northwind, contosoPlay, contosoGoogle, northwindGitHub, fabrikam] {
            try await storage.save(account, id: account.id)
        }
        keychain.setObject(AppleCredentials(issuerID: "issuer-northwind", privateKeyID: "KEYNW", privateKey: "PEM-NW"), forKey: "credentials.\(northwind.id)")
        keychain.setObject(GooglePlayCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON()), forKey: "credentials.\(contosoPlay.id)")
        keychain.setObject(FirebaseCredentials(googleLoginId: "login-contoso"), forKey: "credentials.\(contosoGoogle.id)")
        CodeHostCredentials(host: .github, token: "ghp_northwind_fake").save(accountId: northwindGitHub.id, keychain: keychain)
        // Fabrikam: nothing stored in the keychain.

        // Device-bound keychain items that must never be read.
        keychain.set(Data("relay-identity".utf8), forKey: "pushRelay.identity")
        keychain.set(Data("device-token-abc".utf8), forKey: "pushRelay.lastAlertToken")

        // Projects.
        let group = StackProjectGroup(name: "Clients", createdAt: now, sortIndex: 0)
        try await storage.save(group, id: group.storageId)
        let appItem = StackProjectItem.appStoreApp(accountId: northwind.id, appId: "100")
        let photo = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03])
        let staged = try iconStore.stage(photo)
        let fileName = try iconStore.commit(staged: staged)
        let projects = [
            StackProject(name: "Default", createdAt: now, sortIndex: 0),
            StackProject(name: "Initials", createdAt: now, sortIndex: 1, icon: .initials),
            StackProject(name: "Symbol", createdAt: now, sortIndex: 2, icon: .symbol("bolt.fill")),
            StackProject(name: "Photo", createdAt: now, sortIndex: 3, groupId: group.id, icon: .photo(fileName: fileName)),
            StackProject(name: "App", items: [appItem], createdAt: now, sortIndex: 4, favoriteItems: [appItem], color: .orange, icon: .app(appItem))
        ]
        for project in projects {
            try await storage.save(project, id: project.storageId)
        }

        // Home.
        let layout = NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .live), NowWidgetConfiguration(kind: .reviews)])
        try await storage.save(layout, id: NowWidgetLayoutStore.storageId)
        preferences.setObject([HomeWidgetConfiguration(kind: .inReview)], forKey: HomeViewModel.widgetsStorageKey)
        AccountGroupCollapseStore(defaults: collapseDefaults).saveCollapsedGroupIds(["stores", "code"])

        // Annotations: a store record, a repository, and flags in cache rows.
        let annotations = AnnotationStore(storage: storage)
        try await annotations.save(RecordAnnotation(storageKey: "stores.app", recordId: "100", accountId: northwind.id, isFavorite: true))
        try await annotations.save(RecordAnnotation(storageKey: "stores.app", recordId: "900", accountId: fabrikam.id, isArchived: true))
        try await annotations.save(RecordAnnotation(storageKey: CodeRepository.storageKey, recordId: "\(northwindGitHub.id).github:northwind/app",
                                                    accountId: northwindGitHub.id, isFavorite: true))
        try await storage.save(AppModel(id: "100", name: "Northwind", bundleId: "com.northwind.app", accountId: northwind.id, isFavorite: true), id: "100")
        try await storage.save(AppModel(id: "101", name: "Northwind Old", bundleId: "com.northwind.old", accountId: northwind.id, isArchived: true), id: "101")
        try await storage.save(AppModel(id: "102", name: "Northwind Plain", bundleId: "com.northwind.plain", accountId: northwind.id), id: "102")
        try await storage.save(
            [GooglePlayAppItem(id: "p1", packageName: "com.contoso.app", isManuallyAdded: false, isFavorite: true),
             GooglePlayAppItem(id: "p2", packageName: "com.contoso.plain", isManuallyAdded: false)],
            id: GooglePlayAppItem.cacheKey(accountId: contosoPlay.id)
        )
        try await storage.save(FirebaseProjectMenuOrder(projectId: "contoso-prod", orderedItems: ["apps", "messaging"]), id: "firebase-menu-order.contoso-prod")
        preferences.setObject(["sales"], forKey: "analytics.favorites.100")

        // Push, with relay data in the stored rows.
        try await storage.save(PushAlertPreferencesRecord(categories: ["star": true]), id: PushAlertPreferencesStore.storageId)
        try await storage.save(GooglePlayReleaseAlertsSetting(accountId: contosoPlay.id, isOn: false),
                               id: GooglePlayReleaseAlertsSetting.storageId(accountId: contosoPlay.id))
        try await storage.save(CIPushSubscriptionList(items: [CIPushSubscription(
            accountId: northwindGitHub.id, host: .github, repositoryId: "github:northwind/app", repositoryName: "northwind/app",
            scope: .mine, hookId: "HOOK-ID-SECRET-1", hookURL: "https://hooks.relay.invalid/HOOK-URL-SECRET", enabledAt: now
        )]), id: CIPushSubscriptionStore.storageId)
        try await storage.save(AzureProjectHookRecordList(items: [AzureProjectHookRecord(
            projectId: "0f1e2d3c-0000-4000-8000-000000000001", hookId: "AZURE-HOOK-SECRET", url: "https://hooks.relay.invalid/AZURE-URL-SECRET",
            previousURLs: ["https://hooks.relay.invalid/OLD-URL-SECRET"]
        )]), id: AzureProjectHookStore.storageId)

        // Authenticator.
        try authenticator.save([AuthenticatorAccount(issuer: "Contoso", accountName: "dev@contoso.example", secret: Data([9, 9, 9]), createdAt: now)])

        // Preferences, plus values that must never be exported.
        preferences.set(false, forKey: AppSetting.preReviewChecklistEnabled.rawValue)
        preferences.set(true, forKey: AppLockPreferences.Key.isEnabled)
        preferences.set(300, forKey: AppLockPreferences.Key.interval)
        preferences.set(true, forKey: AuthenticatorPreferences.Key.hideCodes)
        preferences.set(30, forKey: "networkAudit.retentionDays")
        preferences.set("marketing", forKey: OnboardingProfile.storageKey)
        preferences.set(true, forKey: FeatureFlag.fullBackup.rawValue)
        preferences.set(true, forKey: FeatureFlag.codeFeed.rawValue)
        preferences.set("2026-12-01", forKey: "pushSettings.lapsePromptShownAt")
        try await storage.save(ReplyTemplateModel(id: "tpl-nw", accountId: northwind.id, title: "Thanks", body: "Thank you!", createdAt: now, updatedAt: now), id: "tpl-nw")
        try await storage.save(ReplyTemplateModel(id: "tpl-fab", accountId: fabrikam.id, title: "Hi", body: "Hello", createdAt: now, updatedAt: now), id: "tpl-fab")

        return (photo, Dictionary(uniqueKeysWithValues: projects.map { ($0.name, $0.id) }))
    }

    // MARK: - Accounts

    func testAccountsCarryCredentialsPersonalLoginsGoWithoutAndMissingOnesAreLeftOut() async throws {
        try await seedDevice()

        let snapshot = try await sut.build(.everything, passwordProtected: true)
        let accounts = try XCTUnwrap(snapshot.payload.sections.accounts)

        XCTAssertEqual(accounts.map(\.account.id), [northwind.id, contosoPlay.id, contosoGoogle.id, northwindGitHub.id])
        XCTAssertEqual(accounts[0].credentials?["privateKey"], "PEM-NW")
        XCTAssertNotNil(accounts[1].credentials?["serviceAccountJSON"])
        XCTAssertNil(accounts[2].credentials)
        XCTAssertTrue(accounts[2].needsSignIn)
        XCTAssertEqual(accounts[3].credentials, ["host": "github", "token": "ghp_northwind_fake"])
        XCTAssertEqual(snapshot.summary.exportedAccountIds, accounts.map(\.account.id))
        XCTAssertEqual(snapshot.summary.personalLoginAccountIds, [contosoGoogle.id])
        XCTAssertEqual(snapshot.summary.missingCredentialAccountIds, [fabrikam.id])
        XCTAssertTrue(snapshot.payload.passwordProtected)
        XCTAssertEqual(snapshot.payload.createdAt, now)
        XCTAssertEqual(snapshot.payload.appVersion, "3.1.0")
    }

    func testAccountScopedDataOfALeftOutAccountStaysBehind() async throws {
        try await seedDevice()

        let snapshot = try await sut.build(.everything, passwordProtected: false)

        XCTAssertFalse(snapshot.payload.sections.annotations?.records.contains { $0.accountId == fabrikam.id } ?? true)
        XCTAssertEqual(snapshot.payload.sections.preferences?.replyTemplates.map(\.id), ["tpl-nw"])
    }

    // MARK: - Selection

    func testOnlyTheSelectedSectionsAreWritten() async throws {
        try await seedDevice()

        let snapshot = try await sut.build(BackupSelection(sections: [.projects, .preferences]), passwordProtected: false)

        XCTAssertEqual(snapshot.payload.includedSections, [.projects, .preferences])
        XCTAssertEqual(snapshot.summary, BackupExportSummary(), "no account was looked at")
    }

    func testTheDefaultSelectionLeavesTheAuthenticatorOut() async throws {
        try await seedDevice()

        let snapshot = try await sut.build(BackupSelection(), passwordProtected: false)

        XCTAssertNil(snapshot.payload.sections.authenticator)
        XCTAssertEqual(snapshot.payload.includedSections, BackupSection.allCases.filter { $0 != .authenticator })
    }

    func testSelectedAccountsNarrowTheAccountScopedData() async throws {
        try await seedDevice()

        let snapshot = try await sut.build(BackupSelection(sections: Set(BackupSection.allCases), accountIds: [northwind.id]), passwordProtected: false)
        let sections = snapshot.payload.sections

        XCTAssertEqual(sections.accounts?.map(\.account.id), [northwind.id])
        XCTAssertEqual(Set(sections.annotations?.appFlags.map(\.accountId) ?? []), [northwind.id])
        XCTAssertEqual(sections.codeRepositories, [])
        XCTAssertEqual(sections.push?.watchedRepositories, [])
        XCTAssertEqual(sections.push?.googlePlayReleaseAlerts, [])
    }

    // MARK: - Projects and icons

    func testEveryProjectIconKindIsExportedAndAPhotoCarriesItsBytes() async throws {
        let (photo, ids) = try await seedDevice()

        let built = try await sut.build(.everything, passwordProtected: false)
        let projects = try XCTUnwrap(built.payload.sections.projects)
        let byName = Dictionary(uniqueKeysWithValues: projects.projects.map { ($0.name, $0) })

        XCTAssertNil(byName["Default"]?.icon)
        XCTAssertEqual(byName["Initials"]?.icon, .initials)
        XCTAssertEqual(byName["Symbol"]?.icon, .symbol("bolt.fill"))
        XCTAssertEqual(byName["Photo"]?.icon, .photo)
        XCTAssertEqual(byName["App"]?.icon, .app(.appStoreApp(accountId: northwind.id, appId: "100")))
        XCTAssertEqual(byName["App"]?.color, "orange")
        XCTAssertEqual(byName["App"]?.favoriteItems, [.appStoreApp(accountId: northwind.id, appId: "100")])

        let photoId = try XCTUnwrap(ids["Photo"])
        XCTAssertEqual(projects.icons, [photoId.uuidString: BackupProjectPhotoDTO(type: .png, data: photo)], "byte-identical")
        XCTAssertEqual(byName["Photo"]?.groupId, projects.groups.first?.id)
        XCTAssertEqual(projects.groups.map(\.name), ["Clients"])
        XCTAssertEqual(projects.projects.map(\.name), ["Default", "Initials", "Symbol", "Photo", "App"], "in list order")
    }

    func testAMissingPhotoFallsBackToInitialsAndIsCounted() async throws {
        let project = StackProject(name: "Lost Photo", createdAt: now, icon: .photo(fileName: "\(UUID().uuidString).jpg"))
        try await storage.save(project, id: project.storageId)

        let snapshot = try await sut.build(BackupSelection(sections: [.projects]), passwordProtected: false)
        let projects = try XCTUnwrap(snapshot.payload.sections.projects)

        XCTAssertEqual(projects.projects.first?.icon, .initials)
        XCTAssertTrue(projects.icons.isEmpty)
        XCTAssertEqual(snapshot.summary.missingProjectPhotoCount, 1)
    }

    // MARK: - Home

    func testTheHomeIsExported() async throws {
        try await seedDevice()

        let built = try await sut.build(.everything, passwordProtected: false)
        let home = try XCTUnwrap(built.payload.sections.home)

        XCTAssertEqual(home.nowLayout?.kinds, [.live, .reviews])
        XCTAssertEqual(home.widgetConfigurations?.map(\.kind), [.inReview])
        XCTAssertEqual(home.collapsedAccountGroupIds, ["code", "stores"])
    }

    func testAHomeNeverSavedIsExportedEmpty() async throws {
        let built = try await sut.build(BackupSelection(sections: [.home]), passwordProtected: false)
        let home = try XCTUnwrap(built.payload.sections.home)

        XCTAssertNil(home.nowLayout)
        XCTAssertNil(home.widgetConfigurations)
        XCTAssertEqual(home.collapsedAccountGroupIds, [])
    }

    // MARK: - Annotations

    func testCacheRowFavoritesAreExtractedIntoAnnotations() async throws {
        try await seedDevice()

        let built = try await sut.build(.everything, passwordProtected: false)
        let annotations = try XCTUnwrap(built.payload.sections.annotations)

        XCTAssertEqual(annotations.appFlags, [
            BackupAppFlagsDTO(store: .appStore, accountId: northwind.id, appId: "100", isFavorite: true, isArchived: false),
            BackupAppFlagsDTO(store: .appStore, accountId: northwind.id, appId: "101", isFavorite: false, isArchived: true),
            BackupAppFlagsDTO(store: .googlePlay, accountId: contosoPlay.id, appId: "com.contoso.app", isFavorite: true, isArchived: false)
        ])
        XCTAssertEqual(annotations.records.map(\.recordId), ["100"], "repositories go to their own section")
        XCTAssertTrue(annotations.records[0].isFavorite)
        XCTAssertEqual(annotations.firebaseMenuOrders, [BackupFirebaseMenuOrderDTO(projectId: "contoso-prod", orderedItems: ["apps", "messaging"])])
        XCTAssertEqual(annotations.analyticsReports, [BackupAnalyticsReportsDTO(appId: "100", favorites: ["sales"], hidden: [])])
    }

    func testRepositoryFlagsGoToCodeRepositories() async throws {
        try await seedDevice()

        let repositories = try await sut.build(.everything, passwordProtected: false).payload.sections.codeRepositories

        XCTAssertEqual(repositories, [BackupCodeRepositoryDTO(accountId: northwindGitHub.id, repositoryId: "github:northwind/app",
                                                              isFavorite: true, isArchived: false, sortIndex: nil)])
    }

    // MARK: - Push

    func testPushKeepsRepositoryAndScopeOnly() async throws {
        try await seedDevice()

        let built = try await sut.build(.everything, passwordProtected: false)
        let push = try XCTUnwrap(built.payload.sections.push)

        XCTAssertEqual(push.alertCategories, ["star": true])
        XCTAssertEqual(push.googlePlayReleaseAlerts, [BackupGooglePlayReleaseAlertsDTO(accountId: contosoPlay.id, isOn: false)])
        XCTAssertEqual(push.watchedRepositories.map(\.repositoryId), ["github:northwind/app"])
        XCTAssertEqual(push.watchedRepositories.first?.scope, .mine)
    }

    func testStoreHooksGoAsAccountAndAppOnly() async throws {
        try await seedDevice()
        let enabledAt = Date(timeIntervalSince1970: 1_797_000_000)
        pushHooks = BackupPushHookSources(
            appStore: { [northwind, fabrikam] in [
                AppStoreHookEntry(hookId: "ASC-HOOK-SECRET", accountId: northwind.id, appId: "100", appName: "Trailhead", bundleId: "com.northwind.app",
                                  iconUrl: nil, webhookId: "WEBHOOK-ID-SECRET", isEnabled: true, eventTypes: [], versions: [:], enabledAt: enabledAt),
                AppStoreHookEntry(hookId: "ASC-HOOK-2", accountId: fabrikam.id, appId: "300", appName: "Fab", bundleId: "com.fabrikam.app",
                                  iconUrl: nil, webhookId: "WEBHOOK-2", isEnabled: true, eventTypes: [], versions: [:], enabledAt: enabledAt)
            ] },
            appStoreRevenue: { [northwind] in [
                AppStoreRevenueHookEntry(hookId: "REVENUE-HOOK-SECRET", accountId: northwind.id, appId: "100", appName: "Trailhead",
                                         url: "https://hooks.relay.invalid/REVENUE-URL-SECRET", enabledAt: enabledAt)
            ] },
            googlePlayRevenue: { [contosoPlay] in [
                GooglePlayRevenueHookEntry(hookId: "PLAY-HOOK-SECRET", accountId: contosoPlay.id, projectId: "contoso-cloud",
                                           subscriptionId: "PLAY-SUBSCRIPTION-SECRET", apps: [GooglePlayRevenueHookApp(packageName: "com.contoso.app", name: "Contoso")],
                                           categories: ["renewal": true], enabledAt: enabledAt, testReceived: true, lastTestAt: nil)
            ] }
        )
        sut = makeSUT()

        let built = try await sut.build(BackupSelection(sections: [.accounts, .push], accountIds: [northwind.id, contosoPlay.id]),
                                        passwordProtected: false)
        let push = try XCTUnwrap(built.payload.sections.push)

        XCTAssertEqual(push.appStoreApps, [BackupPushAppDTO(accountId: northwind.id, appId: "100")], "Fabrikam is not selected")
        XCTAssertEqual(push.appStoreRevenueApps, [BackupPushAppDTO(accountId: northwind.id, appId: "100")])
        XCTAssertEqual(push.googlePlayRevenue, [BackupGooglePlayRevenueDTO(accountId: contosoPlay.id,
                                                                           apps: [.init(packageName: "com.contoso.app", name: "Contoso")],
                                                                           categories: ["renewal": true])])
        let json = try XCTUnwrap(String(data: built.payload.encoded(), encoding: .utf8))
        for secret in ["ASC-HOOK-SECRET", "WEBHOOK-ID-SECRET", "REVENUE-HOOK-SECRET", "REVENUE-URL-SECRET", "PLAY-HOOK-SECRET",
                       "PLAY-SUBSCRIPTION-SECRET", "contoso-cloud", "AZURE-HOOK-SECRET", "0f1e2d3c-0000-4000-8000-000000000001"] {
            XCTAssertFalse(json.contains(secret), "\(secret) stays on this device")
        }
    }

    // MARK: - Authenticator and preferences

    func testTheAuthenticatorIsExportedWhenSelected() async throws {
        try await seedDevice()

        let built = try await sut.build(.everything, passwordProtected: false)
        let accounts = try XCTUnwrap(built.payload.sections.authenticator)

        XCTAssertEqual(accounts.map(\.issuer), ["Contoso"])
        XCTAssertEqual(accounts.first?.secret, Data([9, 9, 9]))
    }

    func testPreferencesKeepUnsetValuesNil() async throws {
        try await seedDevice()

        let built = try await sut.build(.everything, passwordProtected: false)
        let preferences = try XCTUnwrap(built.payload.sections.preferences)

        XCTAssertEqual(preferences.preReviewChecklistEnabled, false)
        XCTAssertNil(preferences.analyticsEnabled, "never changed: the new device keeps its default")
        XCTAssertEqual(preferences.appLockEnabled, true)
        XCTAssertEqual(preferences.appLockInterval, 300)
        XCTAssertEqual(preferences.authenticatorHideCodes, true)
        XCTAssertNil(preferences.authenticatorGroupByLinkedAccount)
        XCTAssertEqual(preferences.networkAuditRetentionDays, 30)
        XCTAssertNil(preferences.onboardingProfile, "the profile moved to the top of the payload")
    }

    // MARK: - Progress

    func testTheBuildReportsEachSelectedStepWithItsCounts() async throws {
        try await seedDevice()
        var events: [BackupExportEvent] = []

        _ = try await sut.build(BackupSelection(sections: [.accounts, .projects, .push]), passwordProtected: false) { events.append($0) }

        let started: [BackupExportStep] = events.compactMap { event in
            if case .started(let step) = event { return step }
            return nil
        }
        XCTAssertEqual(started, [.accounts, .projects, .push])
        XCTAssertTrue(events.contains(.finished(.push, count: 1, secondCount: 1)))
        XCTAssertTrue(events.contains(.finished(.accounts, count: 4)), "the one without credentials is left out")
    }

    // MARK: - Profile

    func testTheProfileAlwaysGoesWhateverTheSelection() async throws {
        try await seedDevice()

        let built = try await sut.build(BackupSelection(sections: [.projects]), passwordProtected: false)

        XCTAssertNil(built.payload.sections.preferences, "Preferences unchecked")
        XCTAssertEqual(built.payload.profile, "marketing")
        XCTAssertEqual(built.payload.onboardingProfile, .marketing)
    }

    func testNoProfileOrAnUnknownOneIsNotWritten() async throws {
        let none = try await sut.build(.everything, passwordProtected: false)
        XCTAssertNil(none.payload.profile)

        preferences.set("astronaut", forKey: OnboardingProfile.storageKey)
        let unknown = try await sut.build(.everything, passwordProtected: false)
        XCTAssertNil(unknown.payload.profile)
    }

    // MARK: - Leaks

    func testTheJSONHoldsNoRelayDataDeviceTokensHookIdsOrFlags() async throws {
        try await seedDevice()

        let snapshot = try await sut.build(.everything, passwordProtected: false)
        let json = String(decoding: try snapshot.payload.encoded(), as: UTF8.self)

        for forbidden in [
            "HOOK-ID-SECRET-1", "HOOK-URL-SECRET", "AZURE-HOOK-SECRET", "AZURE-URL-SECRET", "OLD-URL-SECRET",
            "relay", "hookId", "hookURL", "hookUrl", "previousURLs",
            "pushRelay", "relay-identity", "device-token-abc", "alertToken",
            "featureFlag", "fullBackup", "codeFeed", "lapsePromptShownAt",
            "login-contoso", "googleLoginId", "webSession",
            "hasPendingAgreements", "pendingAgreementsDetectedAt"
        ] {
            XCTAssertFalse(json.contains(forbidden), "the backup JSON leaks \(forbidden)")
        }
    }

    // MARK: - Failures

    func testAStorageFailureFailsTheBuild() async throws {
        try await seedDevice()
        await storage.failFetchAll(StackProject.self)

        do {
            _ = try await sut.build(.everything, passwordProtected: false)
            XCTFail("expected a read failure")
        } catch {
            XCTAssertEqual(error as? BackupSnapshotError, .readFailed)
        }
    }
}
