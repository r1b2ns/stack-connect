import XCTest
import CryptoKit
import StackProtocols
import StackCoreRust
@testable import StackConnect

/// The account wizard's step engine driving the existing connection logic:
/// moving between steps, the Credentials components per auth style, the
/// connection guide (and its kill switch), the import, reconnecting and the
/// done screen.
@MainActor
final class AccountWizardViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var auth: MockGoogleAuthService!
    private var resources: MockGoogleResourceListing!
    private var appleFlow: MockAppleIdSignIn!
    private var appleStatus: MockAppleSessionStatus!
    private var guideDefaults: UserDefaults!
    private var suites: [String] = []
    private var appleModes: [AppleIdSignInMode] = []
    private var syncRequests = 0

    private let password = "aVeryStrongPass123"

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        auth = MockGoogleAuthService()
        resources = MockGoogleResourceListing()
        appleFlow = MockAppleIdSignIn()
        appleStatus = MockAppleSessionStatus()
        appleModes = []
        syncRequests = 0
        let suite = "AccountWizardViewModelTests.guide.\(UUID().uuidString)"
        suites.append(suite)
        guideDefaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        storage = nil
        keychain = nil
        analytics = nil
        auth = nil
        resources = nil
        appleFlow = nil
        appleStatus = nil
        guideDefaults = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func flags(signIn: Bool, guide: Bool = true) -> FeatureFlags {
        let suite = "AccountWizardViewModelTests.flags.\(UUID().uuidString)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.set(signIn, forKey: FeatureFlag.appleIdSignIn.rawValue)
        defaults.set(signIn, forKey: FeatureFlag.googleSignIn.rawValue)
        defaults.set(true, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        defaults.set(guide, forKey: FeatureFlag.accountConnectionGuide.rawValue)
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }

    private func makeSUT(
        _ entry: AccountWizardEntry = .chooseKind,
        signIn: Bool = true,
        guide: Bool = true,
        guideAlreadyShown: Bool = true
    ) -> AccountWizardViewModel {
        let featureFlags = flags(signIn: signIn, guide: guide)
        let guideStore = ConnectionGuideStore(defaults: guideDefaults)
        if guideAlreadyShown { guideStore.markGuideShown() }
        return AccountWizardViewModel(
            entry: entry,
            storage: storage,
            keychain: keychain,
            analytics: analytics,
            featureFlags: featureFlags,
            googleAuth: auth,
            connectionGuide: guideStore,
            makeConnection: { [unowned self] provider, mode in
                AddAccountViewModel(
                    providerType: provider,
                    storage: self.storage,
                    keychain: self.keychain,
                    googlePlayConnectionFactory: { _ in MockGooglePlayAccountConnection() },
                    analytics: self.analytics,
                    featureFlags: featureFlags,
                    googleAuth: self.auth,
                    googleResources: self.resources,
                    credentialMode: mode
                )
            },
            makeAppleSignIn: { [unowned self] mode in
                self.appleModes.append(mode)
                return AppleIdSignInViewModel(
                    mode: mode,
                    storage: self.storage,
                    keychain: self.keychain,
                    sessionStatus: self.appleStatus,
                    roleResolver: MockAppleSessionRoleResolver(),
                    analytics: self.analytics,
                    featureFlags: featureFlags,
                    makeSignIn: { [unowned self] _ in self.appleFlow }
                )
            },
            requestSync: { [unowned self] in self.syncRequests += 1 }
        )
    }

    private func makeImportFile(name: String = "Shared Team", provider: String = "apple") throws -> URL {
        let payload: [String: Any] = [
            "name": name,
            "providerType": provider,
            "createdAt": ISO8601DateFormatter().string(from: .now),
            "credentials": ["issuerID": "issuer", "privateKeyID": "kid", "privateKey": "pk"]
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wizard-\(UUID().uuidString).scexport")
        try AccountCrypto.encrypt(json: json, password: password).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: - Type and Method

    func testChooseKindStartsOnTheTypeStep() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.step, .type)
        XCTAssertNil(sut.primaryTitle, "A row tap goes on")
        XCTAssertFalse(sut.canGoBack)
        XCTAssertNil(sut.connection)
    }

    func testAKindWithOneMethodGoesStraightToItsCredentials() {
        let sut = makeSUT(signIn: false)

        sut.chooseKind(.provider(.firebase))

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.method, .serviceAccount)
        XCTAssertEqual(sut.uiState.steps, [.type, .credentials, .review])
        XCTAssertEqual(sut.uiState.stepIndex, 1)
        XCTAssertEqual(sut.uiState.progress, 2.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(sut.connection?.uiState.providerType, .firebase)
        XCTAssertEqual(sut.connection?.uiState.credentialMode, .keyFile)
        XCTAssertTrue(analytics.trackedEvents.contains(.buttonTap(.firebaseProvider, on: .accountWizardType)))
    }

    // MARK: - App Store Connect Method step (team key, individual key, Apple ID)

    func testAppStoreConnectOffersThreeMethodsWithTheAppleIdFlagOn() {
        let sut = makeSUT(signIn: true)

        sut.chooseKind(.provider(.apple))

        XCTAssertEqual(sut.uiState.step, .method)
        XCTAssertEqual(sut.uiState.kind?.methods, [.teamApiKey, .individualApiKey, .appleIdSignIn])
    }

    func testAppStoreConnectOffersBothKeyKindsWithTheAppleIdFlagOff() {
        let sut = makeSUT(signIn: false)

        sut.chooseKind(.provider(.apple))

        XCTAssertEqual(sut.uiState.step, .method, "The key kind is always chosen first")
        XCTAssertNil(sut.uiState.method)
        XCTAssertEqual(sut.uiState.kind?.methods, [.teamApiKey, .individualApiKey])
        XCTAssertEqual(sut.uiState.steps, [.type, .method, .credentials, .review])
    }

    func testTheMethodStepCardsHaveATitleAndADescription() {
        for method in [AccountWizardMethod.teamApiKey, .individualApiKey, .appleIdSignIn] {
            let card = AccountWizardCopy.methodCard(of: method, provider: .apple)
            XCTAssertFalse(card?.title.isEmpty ?? true, "\(method)")
            XCTAssertFalse(card?.message.isEmpty ?? true, "\(method)")
        }
    }

    func testChoosingTheTeamKeyAsksForTheIssuerIDAndTracksIt() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))

        sut.chooseMethod(.teamApiKey)

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.connection?.uiState.appleKeyType, .team)
        XCTAssertEqual(sut.uiState.method?.authStyle, .configFile(fields: [.issuerID, .keyID], fileTypes: AuthStyle.p8FileTypes))
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.useTeamKey, on: .accountWizardMethod))
    }

    func testChoosingTheIndividualKeyHasNoIssuerIDAndTracksIt() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))

        sut.chooseMethod(.individualApiKey)

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.connection?.uiState.appleKeyType, .individual)
        XCTAssertEqual(sut.uiState.method?.authStyle, .configFile(fields: [.keyID], fileTypes: AuthStyle.p8FileTypes))
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.useIndividualKey, on: .accountWizardMethod))
    }

    func testSwitchingKeyKindAdaptsTheSameForm() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)
        sut.connection?.uiState.privateKeyID = "ABCD1234EFGH"
        sut.connection?.uiState.privateKey = P256.Signing.PrivateKey().pemRepresentation
        XCTAssertFalse(sut.canContinue, "A team key needs its Issuer ID")

        sut.goBack()
        sut.chooseMethod(.individualApiKey)

        XCTAssertEqual(sut.connection?.uiState.appleKeyType, .individual)
        XCTAssertTrue(sut.canContinue, "An individual key has no Issuer ID")
    }

    func testTheGuideListsTheApiKeyOnce() {
        let sut = makeSUT(signIn: true)
        sut.chooseKind(.provider(.apple))

        XCTAssertEqual(sut.guideMethods, [.apiKey, .appleIdSignIn])
    }

    func testAKindWithTwoMethodsAsksForOneThenGoesOn() {
        let sut = makeSUT()

        sut.chooseKind(.provider(.apple))
        XCTAssertEqual(sut.uiState.step, .method)
        XCTAssertNil(sut.uiState.method)

        sut.chooseMethod(.teamApiKey)

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.steps, [.type, .method, .credentials, .review])
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.useTeamKey, on: .accountWizardMethod))
    }

    func testAMethodOfAnotherKindIsRefused() {
        let sut = makeSUT()
        sut.chooseKind(.provider(.apple))

        sut.chooseMethod(.googleSignIn)

        XCTAssertEqual(sut.uiState.step, .method)
        XCTAssertNil(sut.uiState.method)
    }

    func testStoreEntrySkipsTheTypeStep() {
        let sut = makeSUT(.kind(.provider(.firebase)), signIn: false)

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.steps, [.credentials, .review])
        XCTAssertFalse(sut.canGoBack, "The first step has only Cancel")
        XCTAssertEqual(sut.connection?.uiState.providerType, .firebase)
    }

    // MARK: - Key file credentials

    func testApiKeyCredentialsNeedTheKeyIDAndKeyThenGoToReview() async {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.individualApiKey)
        XCTAssertFalse(sut.canContinue)

        sut.connection?.uiState.privateKeyID = "ABC1234567"
        XCTAssertFalse(sut.canContinue)
        sut.connection?.uiState.privateKey = P256.Signing.PrivateKey().pemRepresentation
        XCTAssertTrue(sut.canContinue, "An individual key has no Issuer ID")

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .review)
        XCTAssertFalse(sut.canContinue, "Review needs a name")
        sut.connection?.uiState.accountName = "Acme"
        XCTAssertTrue(sut.canContinue)
        XCTAssertEqual(sut.primaryTitle, String(localized: "Connect Account", comment: "Account wizard: last button, adds the account(s)."))
    }

    func testApiKeyFormatProblemStaysOnCredentialsNamingTheField() async {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)
        sut.connection?.uiState.issuerID = "69a6de7f-1234-47e3-e053-5b8c7c11a4d1"
        sut.connection?.uiState.privateKeyID = "ABC1234567"
        sut.connection?.uiState.privateKey = "pk"
        XCTAssertTrue(sut.canContinue)

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.connection?.uiState.keyIssue?.field, .privateKey)
        XCTAssertEqual(analytics.actions(of: .createAccount).last?.parameters[AnalyticsParameterKey.errorField], .string("private_key"))

        sut.connection?.uiState.privateKey = P256.Signing.PrivateKey().pemRepresentation
        XCTAssertNil(sut.connection?.uiState.keyIssue, "Editing the key clears the message")
        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .review)
    }

    func testBackKeepsWhatWasTyped() async {
        let sut = makeSUT()
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)
        let engine = sut.connection
        sut.connection?.uiState.issuerID = "issuer"

        sut.goBack()
        XCTAssertEqual(sut.uiState.step, .method)
        sut.chooseMethod(.teamApiKey)

        XCTAssertTrue(sut.connection === engine)
        XCTAssertEqual(sut.connection?.uiState.issuerID, "issuer")
    }

    func testChoosingAnotherKindStartsFresh() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)
        sut.connection?.uiState.issuerID = "issuer"

        sut.goBack()
        sut.goBack()
        XCTAssertEqual(sut.uiState.step, .type)
        sut.chooseKind(.provider(.firebase))

        XCTAssertEqual(sut.connection?.uiState.providerType, .firebase)
        XCTAssertEqual(sut.uiState.method, .serviceAccount)
    }

    func testBackToTheTypeStepShowsTheNeutralHeader() {
        let sut = makeSUT()
        XCTAssertNil(sut.uiState.tintProvider)
        XCTAssertEqual(sut.uiState.stepCount, 3)

        sut.chooseKind(.provider(.firebase))
        XCTAssertEqual(sut.uiState.step, .method)
        XCTAssertEqual(sut.uiState.tintProvider, .firebase)
        XCTAssertEqual(sut.uiState.stepCount, 4)

        sut.goBack()

        XCTAssertEqual(sut.uiState.step, .type)
        XCTAssertNil(sut.uiState.tintProvider, "No store tint while choosing the kind")
        XCTAssertEqual(sut.uiState.stepIndex, 0)
        XCTAssertEqual(sut.uiState.stepCount, 3, "Step 1 of 3, as before choosing")
        XCTAssertEqual(sut.uiState.progress, 1.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(AccountWizardCopy.stepLabel(for: sut.uiState),
                       AccountWizardCopy.stepLabel(for: makeSUT().uiState))
        XCTAssertEqual(sut.uiState.kind?.kind, .provider(.firebase), "The choice is kept for moving on again")

        sut.chooseKind(.provider(.firebase))
        XCTAssertEqual(sut.uiState.step, .method)
        XCTAssertEqual(sut.uiState.stepCount, 4)
    }

    func testGooglePlayServiceAccountConnectsAndShowsTheDoneScreen() async throws {
        let sut = makeSUT(.kind(.provider(.googlePlay)), signIn: false)
        sut.connection?.uiState.googlePlayJSON = GooglePlayTestFixtures.serviceAccountJSON()
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .review)
        sut.connection?.uiState.accountName = "Play Team"

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.result, AccountWizardResult(provider: .googlePlay, names: ["Play Team"], isReconnect: false))
        XCTAssertNil(sut.primaryTitle)
        XCTAssertFalse(sut.canGoBack)
        let saved = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(saved.map(\.name), ["Play Team"])
    }

    func testAFailedSaveStaysOnReviewWithTheError() async {
        let sut = makeSUT(.kind(.provider(.googlePlay)), signIn: false)
        sut.connection?.uiState.googlePlayJSON = #"{"type": "service_account""#
        await sut.primaryAction()
        sut.connection?.uiState.accountName = "Play Team"

        await sut.primaryAction()

        XCTAssertNil(sut.uiState.result)
        XCTAssertEqual(sut.uiState.step, .review)
        XCTAssertNotNil(sut.connection?.uiState.validationError)
    }

    // MARK: - Web sign-in

    func testGoogleSignInListsTheAppsAndMovesToItems() async {
        auth.signInResult = .success(MockGoogleAuthService.result())
        resources.playAppsResult = .success([
            GoogleAccessibleResource(id: "com.a", title: "Alpha", subtitle: "com.a")
        ])
        let sut = makeSUT(.kind(.provider(.googlePlay)))
        sut.chooseMethod(.googleSignIn)
        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.primaryTitle, String(localized: "Continue with Google", comment: "Account wizard: opens Google's sign-in page."))

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .items)
        XCTAssertTrue(sut.canContinue)
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .review)
        XCTAssertEqual(sut.connection?.uiState.accountName, "dev@example.com")

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.result?.names, ["dev@example.com"])
    }

    func testBackFromItemsToGoogleSignInDoesNotJumpForwardAgain() async {
        auth.signInResult = .success(MockGoogleAuthService.result())
        resources.firebaseProjectsResult = .success([GoogleAccessibleResource(id: "p1", title: "Prod", subtitle: nil)])
        let sut = makeSUT(.kind(.provider(.firebase)))
        sut.chooseMethod(.googleSignIn)
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .items)

        sut.goBack()

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.primaryTitle, String(localized: "Continue"), "Signed in already: Continue goes on")
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .items)
    }

    // MARK: - Email and password

    func testEmailAndPasswordFollowsTheSignInThroughCodeTeamsAndReview() async throws {
        appleFlow.startResults = [.success(.needsCode(methods: [.trustedDevice], phones: [], codeLength: 6, delivery: .trustedDevices))]
        appleFlow.submitResults = [.success(.done(teams: [.fixture(1, "Acme"), .fixture(2, "Client")]))]
        let sut = makeSUT(.kind(.provider(.apple)))
        sut.chooseMethod(.appleIdSignIn)
        XCTAssertEqual(appleModes, [.addAccounts])
        XCTAssertFalse(sut.appleSignIn?.uiState.savesPassword ?? true, "Save password is off by default")

        sut.appleSignIn?.uiState.email = "dev@example.com"
        sut.appleSignIn?.uiState.password = "secret"
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .code)

        await sut.appleSignIn?.updateCode("123456")
        XCTAssertEqual(sut.uiState.step, .items, "A complete code is submitted on its own")

        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .review)
        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.result, AccountWizardResult(provider: .apple, names: ["Acme", "Client"], isReconnect: false))
        let saved = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(Set(saved.map(\.name)), ["Acme", "Client"])
    }

    func testBackFromTheCodeStartsTheSignInOver() async {
        appleFlow.startResults = [.success(.needsCode(methods: [.trustedDevice], phones: [], codeLength: 6, delivery: .trustedDevices))]
        let sut = makeSUT(.kind(.provider(.apple)))
        sut.chooseMethod(.appleIdSignIn)
        sut.appleSignIn?.uiState.email = "dev@example.com"
        sut.appleSignIn?.uiState.password = "secret"
        await sut.primaryAction()

        sut.goBack()

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.appleSignIn?.uiState.step, .credentials)
    }

    // MARK: - Analytics screens

    /// Each step is its own `screen_view` (the view re-tracks on every step
    /// change), so the mapping must be one-to-one and never collide with the
    /// done screen, which `AccountWizardDoneView` tracks by itself.
    func testEveryStepHasItsOwnAnalyticsScreen() {
        let screens = AccountWizardStep.allCases.map(\.analyticsScreen)

        XCTAssertEqual(screens, [
            .accountWizardType, .accountWizardMethod, .accountWizardCredentials,
            .accountWizardCode, .accountWizardItems, .accountWizardReview
        ])
        XCTAssertEqual(Set(screens).count, AccountWizardStep.allCases.count)
        XCTAssertFalse(screens.contains(.accountWizardDone))
    }

    // MARK: - Connection guide (flag `accountConnectionGuide`)

    func testTheGuideOpensOnItsOwnBeforeTheFirstConnectionOnly() {
        let first = makeSUT(signIn: false, guideAlreadyShown: false)
        first.chooseKind(.provider(.apple))
        first.chooseMethod(.teamApiKey)

        first.credentialsStepDidAppear()

        XCTAssertEqual(first.uiState.guide, .firstConnection)
        first.dismissConnectionGuide()

        let second = makeSUT(signIn: false, guideAlreadyShown: false)
        second.chooseKind(.provider(.apple))
        second.chooseMethod(.teamApiKey)
        second.credentialsStepDidAppear()
        XCTAssertNil(second.uiState.guide, "Recorded as shown the first time")
    }

    func testHowItWorksReopensTheGuide() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.firebase))

        sut.showConnectionGuide()

        XCTAssertEqual(sut.uiState.guide, .reopened)
        XCTAssertEqual(sut.guideMethods, [.serviceAccount])
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.howItWorks, on: .accountWizardCredentials))
    }

    func testTheKillSwitchHidesTheGuide() {
        let sut = makeSUT(signIn: false, guide: false, guideAlreadyShown: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)

        sut.credentialsStepDidAppear()
        sut.showConnectionGuide()

        XCTAssertFalse(sut.uiState.isConnectionGuideEnabled)
        XCTAssertNil(sut.uiState.guide)
    }

    func testTheGuideIsNeverShownForAnImport() {
        let sut = makeSUT(.kind(.importFile), guideAlreadyShown: false)

        sut.credentialsStepDidAppear()
        sut.showConnectionGuide()

        XCTAssertNil(sut.uiState.guide)
    }

    // MARK: - Import

    func testImportDecryptsThenImportsUnderTheNameChosen() async throws {
        let url = try makeImportFile()
        let sut = makeSUT(.kind(.importFile))
        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertFalse(sut.canContinue)

        sut.selectImportFile(url)
        sut.uiState.importFile.password = password
        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .review)
        XCTAssertEqual(sut.uiState.importFile.accountName, "Shared Team")
        sut.uiState.importFile.accountName = "Renamed"
        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.result, AccountWizardResult(provider: .apple, names: ["Renamed"], isReconnect: false))
        XCTAssertTrue(sut.uiState.importFile.password.isEmpty, "The file password isn't kept")
        let saved = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(saved.map(\.name), ["Renamed"])
        XCTAssertEqual(saved.first?.origin, .imported)
        XCTAssertEqual(analytics.results(of: .importAccount), [.success])
    }

    func testPickingAnotherKindOfFileForTheImportIsRefusedAndTracked() {
        let sut = makeSUT(.kind(.importFile))

        sut.selectImportFile(URL(fileURLWithPath: "/tmp/AuthKey_ABC1234567.p8"))

        XCTAssertNil(sut.uiState.importFile.fileURL)
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertFalse(sut.canContinue)
        XCTAssertEqual(analytics.actions(of: .pickImportFile), [
            .action(.pickImportFile, on: .accountWizardCredentials, result: .failure,
                    parameters: [AnalyticsParameterKey.errorCategory: .string("invalid_file")])
        ])
    }

    func testPickingAnExportFileIsTracked() throws {
        let url = try makeImportFile()
        let sut = makeSUT(.kind(.importFile))

        sut.selectImportFile(url)

        XCTAssertEqual(sut.uiState.importFile.fileURL, url)
        XCTAssertNil(sut.uiState.errorMessage)
        XCTAssertEqual(analytics.results(of: .pickImportFile), [.success])
    }

    func testClosingOrFailingTheImportPickerIsTracked() {
        let sut = makeSUT(.kind(.importFile))

        sut.importFilePickerCancelled()
        sut.importFilePickerFailed()

        XCTAssertEqual(analytics.actions(of: .pickImportFile), [
            .action(.pickImportFile, on: .accountWizardCredentials, result: .cancelled),
            .action(.pickImportFile, on: .accountWizardCredentials, result: .failure,
                    parameters: [AnalyticsParameterKey.errorCategory: .string("unknown")])
        ])
    }

    func testOnlyExportFilesAreSupportedForTheImport() {
        XCTAssertTrue(AccountWizardViewModel.isSupportedImportFile(URL(fileURLWithPath: "/tmp/export-1.scexport")))
        XCTAssertTrue(AccountWizardViewModel.isSupportedImportFile(URL(fileURLWithPath: "/tmp/export-1.SCEXPORT")))
        XCTAssertTrue(AccountWizardViewModel.isSupportedImportFile(URL(fileURLWithPath: "/tmp/export")))
        XCTAssertFalse(AccountWizardViewModel.isSupportedImportFile(URL(fileURLWithPath: "/tmp/AuthKey_ABC1234567.p8")))
        XCTAssertFalse(AccountWizardViewModel.isSupportedImportFile(URL(fileURLWithPath: "/tmp/service-account.json")))
    }

    func testImportWithTheWrongPasswordStaysOnCredentials() async throws {
        let url = try makeImportFile()
        let sut = makeSUT(.kind(.importFile))
        sut.selectImportFile(url)
        sut.uiState.importFile.password = "wrong-password"

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertFalse(sut.uiState.importFile.isDecrypted)
    }

    func testReimportReplacesTheExpiredAccountInPlace() async throws {
        let expired = AccountModel(name: "Shared", providerType: .apple, origin: .imported, expirationDate: Date(timeIntervalSinceNow: -60))
        try await storage.save(expired, id: expired.id)
        let url = try makeImportFile(name: "From the file")
        let sut = makeSUT(.reconnect(expired))
        XCTAssertEqual(sut.uiState.steps, [.credentials])
        XCTAssertEqual(sut.primaryTitle, String(localized: "Import Again", comment: "Account wizard: re-imports the file of an expired shared account."))

        sut.selectImportFile(url)
        sut.uiState.importFile.password = password
        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.result, AccountWizardResult(provider: .apple, names: ["Shared"], isReconnect: true))
        let saved = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(saved.map(\.id), [expired.id])
        XCTAssertNil(saved.first?.expirationDate)
        XCTAssertEqual(analytics.results(of: .reimportAccount), [.success])
    }

    // MARK: - account_wizard_finished

    private func finishedEvents() -> [AnalyticsEvent] {
        analytics.actions(of: .accountWizardFinished)
    }

    func testClosingOnTheTypeStepIsACancelledSessionWithoutAttempts() async {
        let sut = makeSUT()

        await sut.discard()

        XCTAssertEqual(finishedEvents(), [
            .action(.accountWizardFinished, on: nil, result: .cancelled, parameters: [
                AnalyticsParameterKey.attempts: .int(0),
                AnalyticsParameterKey.lastStep: .string("account_wizard_type")
            ])
        ])
    }

    func testClosingAfterAFormatFailureReportsTheLastFailure() async {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.individualApiKey)
        sut.connection?.uiState.privateKeyID = "ABC1234567"
        sut.connection?.uiState.privateKey = "pk"
        await sut.primaryAction()

        await sut.discard()

        XCTAssertEqual(finishedEvents(), [
            .action(.accountWizardFinished, on: nil, result: .cancelled, parameters: [
                AnalyticsParameterKey.kind: .string("apple"),
                AnalyticsParameterKey.authMethod: .string("key_file"),
                AnalyticsParameterKey.keyType: .string("individual"),
                AnalyticsParameterKey.lastStep: .string("account_wizard_credentials"),
                AnalyticsParameterKey.attempts: .int(1),
                AnalyticsParameterKey.errorCategory: .string("validation"),
                AnalyticsParameterKey.errorField: .string("private_key")
            ])
        ])
    }

    func testASuccessfulSaveIsASuccessReportedOnceOnClose() async {
        let sut = makeSUT(.kind(.provider(.googlePlay)), signIn: false)
        sut.connection?.uiState.googlePlayJSON = #"{"type": "service_account""#
        await sut.primaryAction()
        sut.connection?.uiState.accountName = "Play Team"
        await sut.primaryAction() // malformed key: a failed attempt
        sut.connection?.uiState.googlePlayJSON = GooglePlayTestFixtures.serviceAccountJSON()
        await sut.primaryAction() // saved
        XCTAssertTrue(sut.uiState.isFinished)
        XCTAssertTrue(finishedEvents().isEmpty, "Sent when the wizard closes")

        await sut.discard()
        await sut.discard()

        XCTAssertEqual(finishedEvents(), [
            .action(.accountWizardFinished, on: nil, result: .success, parameters: [
                AnalyticsParameterKey.kind: .string("googlePlay"),
                AnalyticsParameterKey.authMethod: .string("key_file"),
                AnalyticsParameterKey.lastStep: .string("account_wizard_done"),
                AnalyticsParameterKey.attempts: .int(2)
            ])
        ])
    }

    func testFailedAppleIdSignInsCountAsAttempts() async {
        appleFlow.startResults = [.failure(StackError.Http(status: 503, message: #"{"errors":[{"code":"UNEXPECTED_ERROR"}]}"#))]
        let sut = makeSUT(.kind(.provider(.apple)))
        sut.chooseMethod(.appleIdSignIn)
        sut.appleSignIn?.uiState.email = "dev@example.com"
        sut.appleSignIn?.uiState.password = "secret"
        await sut.primaryAction()

        await sut.discard()

        let parameters = finishedEvents().first?.parameters
        XCTAssertEqual(finishedEvents().count, 1)
        XCTAssertEqual(parameters?[AnalyticsParameterKey.result], .string("cancelled"))
        XCTAssertEqual(parameters?[AnalyticsParameterKey.authMethod], .string("apple_id_sign_in"))
        XCTAssertEqual(parameters?[AnalyticsParameterKey.attempts], .int(1))
        XCTAssertEqual(parameters?[AnalyticsParameterKey.errorCategory], .string("server"))
        XCTAssertEqual(parameters?[AnalyticsParameterKey.httpStatus], .int(503))
        XCTAssertEqual(parameters?[AnalyticsParameterKey.errorCode], .string("UNEXPECTED_ERROR"))
    }

    func testFailedGoogleSignInsCountAsAttempts() async {
        auth.signInResult = .failure(GoogleAuthError.http(statusCode: 403, summary: GoogleAPIErrorSummary(status: "PERMISSION_DENIED")))
        let sut = makeSUT(.kind(.provider(.googlePlay)))
        sut.chooseMethod(.googleSignIn)
        await sut.primaryAction()

        await sut.discard()

        let parameters = finishedEvents().first?.parameters
        XCTAssertEqual(parameters?[AnalyticsParameterKey.authMethod], .string("google_sign_in"))
        XCTAssertEqual(parameters?[AnalyticsParameterKey.attempts], .int(1))
        XCTAssertEqual(parameters?[AnalyticsParameterKey.errorCategory], .string("forbidden"))
        XCTAssertEqual(parameters?[AnalyticsParameterKey.httpStatus], .int(403))
        XCTAssertEqual(parameters?[AnalyticsParameterKey.errorCode], .string("PERMISSION_DENIED"))
        XCTAssertEqual(analytics.actions(of: .googleSignIn).last?.parameters[AnalyticsParameterKey.httpStatus], .int(403))
    }

    func testAWrongImportPasswordIsAFailedImportAttempt() async throws {
        let url = try makeImportFile()
        let sut = makeSUT(.kind(.importFile))
        sut.selectImportFile(url)
        sut.uiState.importFile.password = "wrong-password"
        await sut.primaryAction()

        await sut.discard()

        XCTAssertEqual(finishedEvents(), [
            .action(.accountWizardFinished, on: nil, result: .cancelled, parameters: [
                AnalyticsParameterKey.authMethod: .string("import"),
                AnalyticsParameterKey.lastStep: .string("account_wizard_credentials"),
                AnalyticsParameterKey.attempts: .int(1),
                AnalyticsParameterKey.errorCategory: .string("wrong_password")
            ])
        ])
    }

    // MARK: - Cancel (has_input, attempts)

    private func cancelTap(on screen: AnalyticsScreen, hasInput: Bool, attempts: String) -> AnalyticsEvent {
        .buttonTap(.cancel, on: screen, parameters: [
            AnalyticsParameterKey.hasInput: .bool(hasInput),
            AnalyticsParameterKey.attempts: .string(attempts)
        ])
    }

    func testCancellingOnTheTypeStepHadNoInputAndNoAttempts() {
        let sut = makeSUT()

        sut.cancel()

        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardType, hasInput: false, attempts: "0")])
    }

    func testCancellingAnEmptyKeyFormHadNoInput() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)
        sut.connection?.uiState.accountName = "Only a name"

        sut.cancel()

        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardCredentials, hasInput: false, attempts: "0")],
                       "The account name is not a credential")
    }

    func testCancellingAfterPickingAP8WithoutTryingHadInput() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.individualApiKey)
        sut.connection?.uiState.privateKey = "-----BEGIN PRIVATE KEY-----"

        sut.cancel()

        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardCredentials, hasInput: true, attempts: "0")])
    }

    func testCancellingAfterFailedSavesReportsTheAttemptsBucketed() async {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.individualApiKey)
        sut.connection?.uiState.privateKeyID = "ABC1234567"
        sut.connection?.uiState.privateKey = "pk"
        for _ in 0..<3 { await sut.primaryAction() } // malformed key: three failed attempts

        sut.cancel()

        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardCredentials, hasInput: true, attempts: "3+")])
    }

    func testInputKeptAfterGoingBackStillCounts() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)
        sut.connection?.uiState.issuerID = "69a6de70-03db-47e3-e053-5b8c7c11a4d1"
        sut.goBack()

        sut.cancel()

        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardMethod, hasInput: true, attempts: "0")])
    }

    func testCancellingAnAppleIdSignInWithATypedAppleIdHadInput() {
        let sut = makeSUT(.kind(.provider(.apple)))
        sut.chooseMethod(.appleIdSignIn)
        sut.appleSignIn?.uiState.email = "dev@example.com"

        sut.cancel()

        XCTAssertEqual(analytics.taps(of: .cancel).first?.parameters[AnalyticsParameterKey.hasInput], .bool(true))
    }

    func testCancellingAnImportWithAPickedFileHadInput() throws {
        let url = try makeImportFile()
        let sut = makeSUT(.kind(.importFile))
        sut.selectImportFile(url)

        sut.cancel()

        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardCredentials, hasInput: true, attempts: "0")])
    }

    func testAReconnectSendsNoSummary() async {
        let account = AccountModel(name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
        let sut = makeSUT(.reconnect(account), signIn: false)

        await sut.discard()

        XCTAssertTrue(finishedEvents().isEmpty)
    }

    // MARK: - Reconnect

    func testReconnectingAnAppleIdAccountSignsInAgainWithTheSameAppleId() async {
        let account = AccountModel(name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
        keychain.setObject(
            AppleCredentials(webSession: AppleWebSessionReference(appleId: "dev@example.com", teamId: 1, teamName: "Acme")),
            forKey: "credentials.\(account.id)"
        )
        appleFlow.startResults = [.success(.needsCode(methods: [.trustedDevice], phones: [], codeLength: 6, delivery: .trustedDevices))]
        appleFlow.submitResults = [.success(.done(teams: [.fixture(1, "Acme")]))]

        let sut = makeSUT(.reconnect(account), signIn: false)

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.steps, [.credentials, .code])
        XCTAssertEqual(appleModes, [.signInAgain(appleId: "dev@example.com")])
        XCTAssertFalse(sut.appleSignIn?.uiState.isEmailEditable ?? true)

        sut.appleSignIn?.uiState.password = "secret"
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .code)
        await sut.appleSignIn?.updateCode("123456")

        XCTAssertEqual(sut.uiState.result, AccountWizardResult(provider: .apple, names: ["Personal"], isReconnect: true))
        XCTAssertEqual(syncRequests, 1)
    }

    func testReconnectingAnAppleIdAccountWithoutAReferenceAsksForTheAppleIdAndRestoresIt() async throws {
        let account = AccountModel(name: "Acme", providerType: .apple, authMethod: .appleIdSignIn)
        try await storage.save(account, id: account.id)
        appleFlow.startResults = [.success(.needsCode(methods: [.trustedDevice], phones: [], codeLength: 6, delivery: .trustedDevices))]
        appleFlow.submitResults = [.success(.done(teams: [.fixture(7, "Other"), .fixture(1, "Acme")]))]

        let sut = makeSUT(.reconnect(account), signIn: false)

        XCTAssertEqual(sut.uiState.steps, [.credentials, .code], "still a reconnect: no team step, nothing added")
        XCTAssertEqual(appleModes, [.reconnectAccount(accountId: account.id, accountName: "Acme")])
        XCTAssertEqual(sut.appleSignIn?.uiState.isEmailEditable, true, "never a read-only empty Apple ID")

        sut.appleSignIn?.uiState.email = "dev@example.com"
        sut.appleSignIn?.uiState.password = "secret"
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .code)
        await sut.appleSignIn?.updateCode("123456")

        XCTAssertEqual(sut.uiState.result, AccountWizardResult(provider: .apple, names: ["Acme"], isReconnect: true))
        let reference = AppleSessionReferences.reference(of: account, keychain: keychain)
        XCTAssertEqual(reference, AppleWebSessionReference(appleId: "dev@example.com", teamId: 1, teamName: "Acme"),
                       "the next reconnect resolves")
        let saved = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(saved.map(\.id), [account.id], "no duplicate account")

        // The next reconnect signs in again with the same Apple ID.
        appleModes = []
        _ = makeSUT(.reconnect(account), signIn: false)
        XCTAssertEqual(appleModes, [.signInAgain(appleId: "dev@example.com")])
    }

    // MARK: - Done

    func testAddAnotherAccountStartsAgainAtTheType() async throws {
        let url = try makeImportFile()
        let sut = makeSUT(.kind(.importFile))
        sut.selectImportFile(url)
        sut.uiState.importFile.password = password
        await sut.primaryAction()
        await sut.primaryAction()
        XCTAssertNotNil(sut.uiState.result)

        sut.addAnotherAccount()

        XCTAssertNil(sut.uiState.result)
        XCTAssertEqual(sut.uiState.entry, .chooseKind)
        XCTAssertEqual(sut.uiState.step, .type)
        XCTAssertNil(sut.uiState.kind)
        XCTAssertNil(sut.uiState.importFile.fileURL)
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.addAnotherAccount, on: .accountWizardDone))
    }

    func testClosingSignsOutAnUnusedNewGoogleLogin() async {
        auth.signInResult = .success(MockGoogleAuthService.result(isNewLogin: true))
        resources.playAppsResult = .success([GoogleAccessibleResource(id: "com.a", title: "Alpha", subtitle: nil)])
        let sut = makeSUT(.kind(.provider(.googlePlay)))
        sut.chooseMethod(.googleSignIn)
        await sut.primaryAction()

        await sut.discard()

        XCTAssertEqual(auth.signOutCalls, ["user-1"])
    }
}
