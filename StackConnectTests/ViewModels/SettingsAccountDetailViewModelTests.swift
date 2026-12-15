import XCTest
import StackProtocols
@testable import StackConnect

/// An account's settings (the gear of its content screen): status and "Sign
/// in again", the App Store Connect provisioning tools, Export (off with
/// why), Delete, and reloading edits made elsewhere.
@MainActor
final class SettingsAccountDetailViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var statuses: MockAccountStatusProvider!
    private var deletion: AccountDeletionSession!

    private let password = "aVeryStrongPass123"

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        statuses = MockAccountStatusProvider()
        deletion = AccountDeletionTestSupport.makeSession(analytics: analytics)
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        statuses = nil
        deletion = nil
        try await super.tearDown()
    }

    private func makeSUT(_ account: AccountModel) -> SettingsAccountDetailViewModel {
        SettingsAccountDetailViewModel(
            account: account,
            storage: storage,
            keychain: keychain,
            analytics: analytics,
            statusProvider: statuses,
            notificationCenter: NotificationCenter(),
            deletion: deletion
        )
    }

    private func makeAppleAccount() -> AccountModel {
        let account = AccountModel(name: "Team", providerType: .apple)
        keychain.setObject(AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "pk"), forKey: "credentials.\(account.id)")
        return account
    }

    private func makeGooglePlayAccount(json: String = GooglePlayTestFixtures.serviceAccountJSON()) -> AccountModel {
        let account = AccountModel(name: "Play", providerType: .googlePlay)
        keychain.setObject(GooglePlayCredentials(serviceAccountJSON: json), forKey: "credentials.\(account.id)")
        return account
    }

    private func decryptPayload(at url: URL) throws -> [String: Any] {
        let json = try AccountCrypto.decrypt(data: try Data(contentsOf: url), password: password)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(json.data(using: .utf8))) as? [String: Any])
    }

    // MARK: - Status and reconnect

    func testAConnectedAccountHasNoStatusNorReconnect() {
        let sut = makeSUT(makeAppleAccount())

        XCTAssertNil(sut.uiState.status)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    func testAnExpiredAppleIdSessionOffersSignInAgain() {
        let account = AccountModel(name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
        keychain.setObject(
            AppleCredentials(webSession: AppleWebSessionReference(appleId: "dev@example.com", teamId: 1, teamName: "Acme")),
            forKey: "credentials.\(account.id)"
        )
        statuses.statusesById = [account.id: .of(.signInExpired)]

        let sut = makeSUT(account)

        XCTAssertEqual(sut.uiState.status?.level, .disconnected)
        XCTAssertEqual(sut.uiState.reconnectMethod, .appleIdSignIn)
    }

    func testAnExpiredGoogleLoginOffersSignInAgain() {
        let account = AccountModel(name: "Client", providerType: .googlePlay, authMethod: .googleSignIn)
        keychain.setObject(GooglePlayCredentials(googleLoginId: "user-1"), forKey: "credentials.\(account.id)")
        statuses.statusesById = [account.id: .of(.signInExpired)]

        XCTAssertEqual(makeSUT(account).uiState.reconnectMethod, .googleSignIn)
    }

    func testAnAppleIdAccountWhoseReferenceIsGoneOffersSignInAgain() {
        // The wizard asks for the Apple ID and restores the reference.
        let account = AccountModel(name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
        statuses.statusesById = [account.id: .of(.missingCredentials)]

        XCTAssertEqual(makeSUT(account).uiState.reconnectMethod, .appleIdSignIn)
    }

    func testAGoogleSignInWhoseLoginIsGoneCantBeReconnectedHere() {
        let account = AccountModel(name: "Client", providerType: .googlePlay, authMethod: .googleSignIn)
        statuses.statusesById = [account.id: .of(.signInExpired, .missingCredentials)]

        XCTAssertNil(makeSUT(account).uiState.reconnectMethod)
    }

    func testAnExpiredSharedAccountOffersReimport() {
        let account = AccountModel(name: "Shared", providerType: .apple, origin: .imported, expirationDate: .distantPast)
        statuses.statusesById = [account.id: .of(.accessExpired)]

        XCTAssertEqual(makeSUT(account).uiState.reconnectMethod, .scexportFile)
    }

    func testAKeyFileWithPendingAgreementsHasNoReconnect() {
        let account = makeAppleAccount()
        statuses.statusesById = [account.id: .of(.pendingAgreements)]

        XCTAssertNil(makeSUT(account).uiState.reconnectMethod)
    }

    func testLoadPicksUpEditsAndStatusChanges() async throws {
        let account = makeAppleAccount()
        let sut = makeSUT(account)
        try await storage.save(account.updating(name: "Renamed"), id: account.id)
        statuses.statusesById = [account.id: .of(.pendingAgreements)]

        await sut.load()

        XCTAssertEqual(sut.uiState.account.name, "Renamed")
        XCTAssertEqual(sut.uiState.status?.level, .needsAttention)
    }

    // MARK: - Export

    func testExportReasons() {
        let session = AccountModel(name: "S", providerType: .apple, authMethod: .appleIdSignIn)
        let google = AccountModel(name: "G", providerType: .firebase, authMethod: .googleSignIn)
        let imported = AccountModel(name: "I", providerType: .apple, origin: .imported)
        let firebase = AccountModel(name: "F", providerType: .firebase)

        XCTAssertNil(SettingsAccountDetailUiState.exportUnavailableReason(for: makeAppleAccount()))
        XCTAssertEqual(SettingsAccountDetailUiState.exportUnavailableReason(for: session), session.exportUnavailableReason)
        XCTAssertNotNil(SettingsAccountDetailUiState.exportUnavailableReason(for: google))
        XCTAssertNotNil(SettingsAccountDetailUiState.exportUnavailableReason(for: imported))
        XCTAssertNotNil(SettingsAccountDetailUiState.exportUnavailableReason(for: firebase))
    }

    func testExportWritesAppsBundlesWhenNonEmpty() async throws {
        let sut = makeSUT(makeAppleAccount())

        let exported = await sut.exportAccountWithRules(exportName: "Team", rules: .allPermissions, password: password, expirationDate: nil, appsBundles: ["com.a", "com.b"])
        let url = try XCTUnwrap(exported)

        let bundles = try XCTUnwrap(try decryptPayload(at: url)["appsBundles"] as? [String])
        XCTAssertEqual(Set(bundles), ["com.a", "com.b"])
    }

    func testExportOmitsAppsBundlesWhenNilOrEmpty() async throws {
        let sut = makeSUT(makeAppleAccount())

        for scope in [nil, [String]()] {
            let exported = await sut.exportAccountWithRules(exportName: "Team", rules: .allPermissions, password: password, expirationDate: nil, appsBundles: scope)
            let url = try XCTUnwrap(exported)
            XCTAssertNil(try decryptPayload(at: url)["appsBundles"])
        }
    }

    func testExportGooglePlayAccountWritesTheServiceAccountJSON() async throws {
        let json = GooglePlayTestFixtures.serviceAccountJSON()
        let sut = makeSUT(makeGooglePlayAccount(json: json))

        let exported = await sut.exportAccountWithRules(exportName: "Play Team", rules: AccountRules(apps: [.view]), password: password, expirationDate: nil, appsBundles: ["com.example.one"])
        let url = try XCTUnwrap(exported)

        let dict = try decryptPayload(at: url)
        XCTAssertEqual(dict["credentials"] as? [String: String], ["serviceAccountJSON": json])
        XCTAssertEqual(dict["appsBundles"] as? [String], ["com.example.one"])
    }

    func testExportFirebaseAccountProducesNoFile() async {
        let account = AccountModel(name: "Firebase", providerType: .firebase)
        keychain.setObject(FirebaseCredentials(serviceAccountJSON: "{}"), forKey: "credentials.\(account.id)")

        let exported = await makeSUT(account).exportAccountWithRules(exportName: "Firebase", rules: .allPermissions, password: password, expirationDate: nil, appsBundles: nil)
        XCTAssertNil(exported)
    }

    func testExportTracksSuccessWithShapeOnly() async {
        let sut = makeSUT(makeAppleAccount())

        _ = await sut.exportAccountWithRules(exportName: "Team", rules: .allPermissions, password: password, expirationDate: .now, appsBundles: ["com.a"])

        XCTAssertEqual(analytics.actions(of: .exportAccount), [
            .action(.exportAccount, on: .exportAccount, result: .success, parameters: [
                AnalyticsParameterKey.hasExpiration: .bool(true),
                AnalyticsParameterKey.scoped: .bool(true)
            ])
        ])
    }

    /// The removed Projects feature: an export never carries a `projects`
    /// key, even with the flag ON.
    func testAScopedExportCarriesNoProjects() async throws {
        let account = makeGooglePlayAccount()
        try await storage.save(
            [GooglePlayAppItem(id: "com.example.one", packageName: "com.example.one", title: "One", isManuallyAdded: false)],
            id: GooglePlayAppItem.cacheKey(accountId: account.id)
        )
        let sut = SettingsAccountDetailViewModel(
            account: account, storage: storage, keychain: keychain, analytics: analytics,
            featureFlags: .testing([.projects: true]), statusProvider: statuses, notificationCenter: NotificationCenter()
        )

        let exported = await sut.exportAccountWithRules(exportName: "Play", rules: AccountRules(apps: [.view]), password: password,
                                                        expirationDate: nil, appsBundles: ["com.example.one"])

        let url = try XCTUnwrap(exported)
        let payload = try decryptPayload(at: url)
        XCTAssertNil(payload["projects"])
        XCTAssertEqual(payload["appsBundles"] as? [String], ["com.example.one"])
    }

    func testAppsForExportOfAGooglePlayAccountReadsItsCachedAppList() async throws {
        let account = makeGooglePlayAccount()
        try await storage.save(
            [GooglePlayAppItem(id: "com.example.one", packageName: "com.example.one", title: "One", isManuallyAdded: false)],
            id: GooglePlayAppItem.cacheKey(accountId: account.id)
        )

        let apps = await makeSUT(account).appsForExport()

        XCTAssertEqual(apps.map(\.bundleId), ["com.example.one"])
        XCTAssertEqual(apps.map(\.name), ["One"])
    }

    // MARK: - Delete

    func testDeleteAccountRemovesItsTemplatesAndCredentials() async throws {
        let deleted = makeAppleAccount()
        let kept = makeAppleAccount()
        try await storage.save(deleted, id: deleted.id)
        try await storage.save(kept, id: kept.id)
        try await storage.save(ReplyTemplateModel(id: "deleted", accountId: deleted.id, title: "T", body: "B"), id: "deleted")
        try await storage.save(ReplyTemplateModel(id: "kept", accountId: kept.id, title: "T", body: "B"), id: "kept")

        let isGone = await makeSUT(deleted).deleteAccount()

        XCTAssertTrue(isGone)
        let templates = try await storage.fetchAll(ReplyTemplateModel.self)
        XCTAssertEqual(templates.map(\.id), ["kept"])
        let credentials: AppleCredentials? = keychain.object(forKey: "credentials.\(deleted.id)")
        XCTAssertNil(credentials)
    }

    func testDeleteGooglePlayAccountRemovesItsCachedApps() async throws {
        let account = makeGooglePlayAccount()
        try await storage.save(account, id: account.id)
        let cacheKey = GooglePlayAppItem.cacheKey(accountId: account.id)
        try await storage.save([GooglePlayAppItem(id: "com.a", packageName: "com.a", title: nil, isManuallyAdded: true)], id: cacheKey)

        _ = await makeSUT(account).deleteAccount()

        let cached = try await storage.fetch([GooglePlayAppItem].self, id: cacheKey)
        XCTAssertNil(cached)
        XCTAssertNil(keychain.data(forKey: "credentials.\(account.id)"))
    }

    func testDeleteTracksConfirmTapAndResult() async throws {
        let account = makeAppleAccount()
        try await storage.save(account, id: account.id)

        _ = await makeSUT(account).deleteAccount()

        XCTAssertEqual(analytics.taps(of: .confirmDelete), [.buttonTap(.confirmDelete, on: .accountDetail)])
        XCTAssertEqual(analytics.results(of: .deleteAccount), [.success])
    }

    func testAFailedDeleteKeepsTheScreen() async throws {
        let account = makeAppleAccount()
        try await storage.save(account, id: account.id)
        await storage.failDelete(AccountModel.self, id: account.id)
        let closer = AccountDeletionTestSupport.closeOnFailure(deletion)
        defer { closer.cancel() }

        let isGone = await makeSUT(account).deleteAccount()

        XCTAssertFalse(isGone)
        XCTAssertEqual(analytics.results(of: .deleteAccount), [.failure])
    }

    func testDeleteTracksWarningCountAndDuration() async throws {
        let account = makeAppleAccount()
        try await storage.save(account, id: account.id)

        _ = await makeSUT(account).deleteAccount()

        XCTAssertEqual(analytics.actions(of: .deleteAccount), [
            .action(.deleteAccount, on: .accountDetail, result: .success, parameters: [
                AnalyticsParameterKey.kind: .string(ProviderType.apple.rawValue),
                AnalyticsParameterKey.warningCount: .int(0),
                AnalyticsParameterKey.durationBucket: .string(AnalyticsDurationBucket.under5s.rawValue)
            ])
        ])
    }

    /// Regression: a deletion ignored because another one runs is not a
    /// failure: no `delete_account` event, the screen stays.
    func testAnIgnoredDeletionIsNotTracked() async throws {
        let account = makeAppleAccount()
        try await storage.save(account, id: account.id)
        let busy = BusyAccountDeletionPresenter()
        let sut = SettingsAccountDetailViewModel(account: account, storage: storage, keychain: keychain, analytics: analytics,
                                                 statusProvider: statuses, notificationCenter: NotificationCenter(), deletion: busy)

        let isGone = await sut.deleteAccount()

        XCTAssertFalse(isGone)
        XCTAssertEqual(busy.deleteCalls, 1)
        XCTAssertTrue(analytics.actions(of: .deleteAccount).isEmpty)
    }

    // MARK: - Delete confirmation

    /// "Delete Account" opens the confirmation (the View sets the flag);
    /// Cancel closes it: nothing is deleted and no cover shows.
    func testCancelingTheConfirmationDeletesNothingAndShowsNoCover() async throws {
        let account = makeAppleAccount()
        try await storage.save(account, id: account.id)
        let sut = makeSUT(account)

        sut.uiState.showDeleteConfirmation = true
        sut.uiState.showDeleteConfirmation = false

        XCTAssertFalse(deletion.uiState.isPresented)
        XCTAssertEqual(deletion.uiState.phase, .idle)
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.map(\.id), [account.id])
        let credentials: AppleCredentials? = keychain.object(forKey: "credentials.\(account.id)")
        XCTAssertNotNil(credentials)
        XCTAssertTrue(analytics.taps(of: .confirmDelete).isEmpty)
        XCTAssertTrue(analytics.actions(of: .deleteAccount).isEmpty)
    }

    func testConfirmingShowsTheCoverAndDeletes() async throws {
        let account = makeAppleAccount()
        try await storage.save(account, id: account.id)
        let sut = makeSUT(account)
        sut.uiState.showDeleteConfirmation = true

        let isGone = await sut.deleteAccount()

        XCTAssertTrue(isGone)
        XCTAssertTrue(deletion.uiState.isPresented, "The cover stays until Done")
        XCTAssertEqual(deletion.uiState.phase, .finished(.success))
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertTrue(accounts.isEmpty)
    }

    // MARK: - Provisioning tools (Certificates, Identifiers, Devices, Profiles)

    func testAnAppStoreConnectAccountWithProvisioningShowsTheTools() {
        let account = AccountModel(name: "Team", providerType: .apple)

        XCTAssertTrue(makeSUT(account).uiState.showsProvisioningTools)
    }

    func testAnAppStoreConnectAccountWithoutProvisioningHidesTheTools() {
        let limited = AccountModel(name: "Limited", providerType: .apple, rules: AccountRules(apps: [.view], version: [.view]))

        XCTAssertFalse(makeSUT(limited).uiState.showsProvisioningTools)
    }

    func testOtherProvidersNeverShowTheTools() {
        for provider in [ProviderType.googlePlay, .firebase, .github, .gitlab, .azureDevOps] {
            let account = AccountModel(name: provider.rawValue, providerType: provider)
            XCTAssertFalse(makeSUT(account).uiState.showsProvisioningTools, provider.rawValue)
        }
    }

    /// Same rule as the split view sidebar's provisioning items.
    func testProvisioningToolsFollowTheSidebarRule() {
        let accounts = [
            AccountModel(name: "Team", providerType: .apple),
            AccountModel(name: "Limited", providerType: .apple, rules: AccountRules(apps: [.view], version: [.view])),
            AccountModel(name: "Play", providerType: .googlePlay)
        ]
        for account in accounts {
            XCTAssertEqual(SettingsAccountDetailUiState.showsProvisioningTools(for: account),
                           RootAccountSection.sections(for: account).contains(.certificates), account.name)
        }
    }

    // MARK: - Reload

    func testLoadPicksUpADeveloperIdEditedElsewhere() async throws {
        let play = AccountModel(name: "Play", providerType: .googlePlay)
        try await storage.save(play, id: play.id)
        let sut = makeSUT(play)
        XCTAssertNil(sut.uiState.account.googlePlayDeveloperId)

        let edited = play.updating(googlePlayDeveloperId: .some("1234567890"))
        try await storage.save(edited, id: edited.id)
        await sut.load()

        XCTAssertEqual(sut.uiState.account.googlePlayDeveloperId, "1234567890")
    }

    func testLoadKeepsTheCurrentAccountWhenItIsNotStored() async {
        let missing = AccountModel(name: "Missing", providerType: .googlePlay, googlePlayDeveloperId: "42")
        let sut = makeSUT(missing)

        await sut.load()

        XCTAssertEqual(sut.uiState.account.googlePlayDeveloperId, "42")
        XCTAssertEqual(sut.uiState.account.name, "Missing")
    }
}
