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

    private func flags(signIn: Bool, guide: Bool = true, networkAudit: Bool = true) -> FeatureFlags {
        let suite = "AccountWizardViewModelTests.flags.\(UUID().uuidString)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.set(signIn, forKey: FeatureFlag.appleIdSignIn.rawValue)
        defaults.set(signIn, forKey: FeatureFlag.googleSignIn.rawValue)
        defaults.set(true, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        defaults.set(guide, forKey: FeatureFlag.accountConnectionGuide.rawValue)
        defaults.set(networkAudit, forKey: FeatureFlag.networkAudit.rawValue)
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }

    private func makeSUT(
        _ entry: AccountWizardEntry = .chooseKind,
        origin: AccountWizardOrigin = .standard,
        source: AccountWizardSource? = nil,
        signIn: Bool = true,
        guide: Bool = true,
        networkAudit: Bool = true,
        guideAlreadyShown: Bool = true
    ) -> AccountWizardViewModel {
        let featureFlags = flags(signIn: signIn, guide: guide, networkAudit: networkAudit)
        let guideStore = ConnectionGuideStore(defaults: guideDefaults)
        if guideAlreadyShown { guideStore.markGuideShown() }
        return AccountWizardViewModel(
            entry: entry,
            origin: origin,
            source: source,
            storage: storage,
            keychain: keychain,
            analytics: analytics,
            featureFlags: featureFlags,
            googleAuth: auth,
            googleResources: resources,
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
        XCTAssertEqual(sut.uiState.kind?.methods, [.appleIdSignIn, .teamApiKey, .individualApiKey])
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

        XCTAssertEqual(sut.guideMethods, [.appleIdSignIn, .apiKey], "Email and password first, as on the Method step")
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
        XCTAssertTrue(sut.appleSignIn?.uiState.savesPassword ?? false, "Save password is on by default")

        sut.appleSignIn?.uiState.email = "dev@example.com"
        sut.appleSignIn?.uiState.password = "secret"
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .code)
        XCTAssertEqual(sut.toolbarPrimaryTitle, String(localized: "Verify"), "Code: the bottom button's title")
        XCTAssertTrue(sut.showsBottomPrimaryButton, "Code keeps its bottom button")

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

    func testTheGuideExplainsOnlyTheChosenMethodOnceOneIsPicked() {
        let sut = makeSUT(signIn: true)
        sut.chooseKind(.provider(.apple))
        XCTAssertEqual(sut.uiState.step, .method)
        XCTAssertNil(sut.uiState.guideChosenMethod, "Nothing chosen yet on the Method step: every method's note")

        sut.chooseMethod(.individualApiKey)
        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.guideChosenMethod, .apiKey, "Team and individual keys are the API key for the guide")

        sut.switchToEmailAndPassword()
        XCTAssertEqual(sut.uiState.guideChosenMethod, .appleIdSignIn)
    }

    func testWithEmailAndPasswordOffTheGuideNeverDescribesIt() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)

        XCTAssertEqual(sut.uiState.guideMethods, [.apiKey])
        XCTAssertEqual(sut.uiState.guideChosenMethod, .apiKey)
    }

    func testTheGuideFollowsTheNetworkAuditFlag() {
        XCTAssertTrue(makeSUT(networkAudit: true).uiState.isNetworkAuditEnabled)
        XCTAssertFalse(makeSUT(networkAudit: false).uiState.isNetworkAuditEnabled)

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

    // MARK: - Toolbar primary button

    func testToolbarPrimaryIsAbsentWhereThereIsNoPrimaryButton() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.step, .type)
        XCTAssertNil(sut.toolbarPrimaryTitle)
        XCTAssertFalse(sut.showsBottomPrimaryButton)
    }

    func testToolbarPrimaryIsContinueOnEveryCredentialsStepWithoutABottomButton() {
        let apiKey = makeSUT(signIn: false)
        apiKey.chooseKind(.provider(.apple))
        apiKey.chooseMethod(.teamApiKey)
        let google = makeSUT(.kind(.provider(.googlePlay)))
        google.chooseMethod(.googleSignIn)
        let importFile = makeSUT(.kind(.importFile))

        for sut in [apiKey, google, importFile] {
            XCTAssertEqual(sut.uiState.step, .credentials)
            XCTAssertEqual(sut.toolbarPrimaryTitle, String(localized: "Continue"))
            XCTAssertFalse(sut.showsBottomPrimaryButton, "Credentials: only the toolbar button")
        }
        XCTAssertEqual(google.primaryTitle, String(localized: "Continue with Google", comment: "Account wizard: opens Google's sign-in page."),
                       "The longer title stays on the primary title")
    }

    func testToolbarPrimaryIsAddOnReviewWithoutABottomButton() async {
        let sut = makeSUT(.kind(.provider(.googlePlay)), signIn: false)
        sut.connection?.uiState.googlePlayJSON = GooglePlayTestFixtures.serviceAccountJSON()
        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .review)
        XCTAssertEqual(sut.toolbarPrimaryTitle, String(localized: "Add"))
        XCTAssertFalse(sut.showsBottomPrimaryButton, "Review: only the toolbar button")
    }

    func testToolbarPrimaryIsImportOnTheReviewOfAnImport() async throws {
        let url = try makeImportFile()
        let sut = makeSUT(.kind(.importFile))
        sut.selectImportFile(url)
        sut.uiState.importFile.password = password
        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .review)
        XCTAssertEqual(sut.toolbarPrimaryTitle, String(localized: "Import"))
        XCTAssertFalse(sut.showsBottomPrimaryButton)
    }

    func testToolbarPrimaryIsContinueOnItemsWithoutABottomButton() async {
        auth.signInResult = .success(MockGoogleAuthService.result())
        resources.playAppsResult = .success([
            GoogleAccessibleResource(id: "com.a", title: "Alpha", subtitle: "com.a")
        ])
        let sut = makeSUT(.kind(.provider(.googlePlay)))
        sut.chooseMethod(.googleSignIn)
        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .items)
        XCTAssertEqual(sut.toolbarPrimaryTitle, sut.primaryTitle)
        XCTAssertEqual(sut.toolbarPrimaryTitle, String(localized: "Continue"))
        XCTAssertFalse(sut.showsBottomPrimaryButton, "Items: only the toolbar button")
    }

    func testToolbarPrimaryIsGoneOnceFinished() async {
        let sut = makeSUT(.kind(.provider(.googlePlay)), signIn: false)
        sut.connection?.uiState.googlePlayJSON = GooglePlayTestFixtures.serviceAccountJSON()
        await sut.primaryAction()
        sut.connection?.uiState.accountName = "Play Team"
        await sut.primaryAction()

        XCTAssertTrue(sut.uiState.isFinished)
        XCTAssertNil(sut.toolbarPrimaryTitle)
        XCTAssertFalse(sut.showsBottomPrimaryButton)
    }

    // MARK: - Cancel beside Back

    func testCancelShowsBesideBackOnTheApiKeyCredentialsStep() {
        for signIn in [true, false] {
            let sut = makeSUT(signIn: signIn)
            sut.chooseKind(.provider(.apple))
            sut.chooseMethod(.teamApiKey)

            XCTAssertEqual(sut.uiState.step, .credentials)
            XCTAssertTrue(sut.canGoBack)
            XCTAssertTrue(sut.showsCancelBesideBack, "API key form keeps Cancel next to Back (signIn: \(signIn))")
            XCTAssertEqual(sut.canSwitchToEmailAndPassword, signIn, "The offer itself still follows the flag")
        }
    }

    func testCancelDoesNotShowBesideBackOnOtherSteps() async {
        let first = makeSUT()
        XCTAssertFalse(first.showsCancelBesideBack, "The Type step has no Back: Cancel alone")

        let method = makeSUT()
        method.chooseKind(.provider(.apple))
        XCTAssertEqual(method.uiState.step, .method)
        XCTAssertFalse(method.showsCancelBesideBack)

        let emailAndPassword = makeSUT()
        emailAndPassword.chooseKind(.provider(.apple))
        emailAndPassword.chooseMethod(.appleIdSignIn)
        XCTAssertEqual(emailAndPassword.uiState.step, .credentials)
        XCTAssertFalse(emailAndPassword.showsCancelBesideBack, "Email and password: Back only")

        let firebase = makeSUT(signIn: false)
        firebase.chooseKind(.provider(.firebase))
        XCTAssertEqual(firebase.uiState.step, .credentials)
        XCTAssertFalse(firebase.showsCancelBesideBack, "A service account: Back only")

        let apiKeyReview = makeSUT(signIn: false)
        apiKeyReview.chooseKind(.provider(.apple))
        apiKeyReview.chooseMethod(.individualApiKey)
        apiKeyReview.connection?.uiState.privateKeyID = "ABC1234567"
        apiKeyReview.connection?.uiState.privateKey = P256.Signing.PrivateKey().pemRepresentation
        await apiKeyReview.primaryAction()
        XCTAssertEqual(apiKeyReview.uiState.step, .review)
        XCTAssertFalse(apiKeyReview.showsCancelBesideBack, "Review: Back only")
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

    /// E13 / E14: where the wizard was opened from, and the store's catalog
    /// name next to `kind`.
    func testTheFinishedSessionCarriesItsSourceAndProvider() async {
        let onboarding = makeSUT(.kind(.provider(.firebase)), origin: .onboarding)
        await onboarding.discard()
        let settings = makeSUT(.kind(.provider(.apple)), source: .settings, signIn: false)
        await settings.discard()

        XCTAssertEqual(finishedEvents().map { $0.parameters[AnalyticsParameterKey.source] },
                       [.string("onboarding"), .string("settings")])
        XCTAssertEqual(finishedEvents().map { $0.parameters[AnalyticsParameterKey.provider] },
                       [.string("firebase"), .string("app_store_connect")])
        XCTAssertEqual(finishedEvents().map { $0.parameters[AnalyticsParameterKey.kind] },
                       [.string("firebase"), .string("apple")], "kind keeps its old spelling")
    }

    func testTheWizardsOwnTrackerIsTheViewsToo() {
        let sut = makeSUT(.kind(.provider(.googlePlay)), source: .accountsList)

        sut.wizardAnalytics.track(.screenView(.accountWizardCredentials))

        XCTAssertEqual(analytics.trackedEvents.last?.parameters, [
            AnalyticsParameterKey.screenName: .string("account_wizard_credentials"),
            AnalyticsParameterKey.source: .string("accounts_list"),
            AnalyticsParameterKey.provider: .string("google_play")
        ])
    }

    func testClosingOnTheTypeStepIsACancelledSessionWithoutAttempts() async {
        let sut = makeSUT()

        await sut.discard()

        XCTAssertEqual(finishedEvents(), [
            .action(.accountWizardFinished, on: nil, result: .cancelled, parameters: [
                AnalyticsParameterKey.attempts: .int(0),
                AnalyticsParameterKey.lastStep: .string("account_wizard_type"),
                AnalyticsParameterKey.source: .string("other")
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
                AnalyticsParameterKey.errorField: .string("private_key"),
                AnalyticsParameterKey.source: .string("other"),
                AnalyticsParameterKey.provider: .string("app_store_connect")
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
                AnalyticsParameterKey.attempts: .int(2),
                AnalyticsParameterKey.source: .string("other"),
                AnalyticsParameterKey.provider: .string("google_play")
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
                AnalyticsParameterKey.errorCategory: .string("wrong_password"),
                AnalyticsParameterKey.source: .string("other")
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

    // MARK: Google account restored from a backup (no login on the device)

    private func restoredFirebaseAccount() async throws -> AccountModel {
        let account = AccountModel(name: "Demo Project", providerType: .firebase,
                                   appsBundles: ["demo-project"], authMethod: .googleSignIn)
        try await storage.save(account, id: account.id)
        return account
    }

    func testReconnectingARestoredGoogleAccountSignsInAndLinksTheLoginToTheSameAccount() async throws {
        let account = try await restoredFirebaseAccount()
        auth.signInResult = .success(MockGoogleAuthService.result(loginId: "user-9", email: "owner@example.com"))
        resources.firebaseProjectsResult = .success([
            GoogleAccessibleResource(id: "other-project", title: "Other", subtitle: nil),
            GoogleAccessibleResource(id: "demo-project", title: "Demo Project", subtitle: nil)
        ])
        let sut = makeSUT(.reconnect(account))

        await sut.primaryAction()

        XCTAssertEqual(auth.signInCalls.count, 1, "a fresh sign-in, not a re-authentication")
        XCTAssertTrue(auth.reauthenticateCalls.isEmpty)
        XCTAssertEqual(GoogleLoginReferences.loginId(of: account, keychain: keychain), "user-9")
        XCTAssertNil(sut.uiState.errorMessage)
        XCTAssertEqual(sut.uiState.result, AccountWizardResult(provider: .firebase, names: ["Demo Project"], isReconnect: true))
        XCTAssertEqual(syncRequests, 1)
        let saved = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(saved.map(\.id), [account.id], "no duplicate account")
        XCTAssertEqual(saved.first?.appsBundles, ["demo-project"], "same Firebase project")
        XCTAssertTrue(auth.signOutCalls.isEmpty)
    }

    func testCancellingTheSignInOfARestoredGoogleAccountChangesNothingAndShowsNoDeadEnd() async throws {
        let account = try await restoredFirebaseAccount()
        auth.signInResult = .failure(GoogleAuthError.cancelled)
        let sut = makeSUT(.reconnect(account))

        await sut.primaryAction()

        XCTAssertNil(sut.uiState.errorMessage, "closing Google's page is not an error")
        XCTAssertNil(sut.uiState.result)
        XCTAssertFalse(sut.uiState.isWorking)
        XCTAssertNil(GoogleLoginReferences.loginId(of: account, keychain: keychain))
        XCTAssertEqual(syncRequests, 0)
    }

    func testAGoogleAccountWithoutAccessToTheRestoredProjectShowsAnErrorAndLeavesTheAccountAlone() async throws {
        let account = try await restoredFirebaseAccount()
        auth.signInResult = .success(MockGoogleAuthService.result(loginId: "stranger", email: "stranger@example.com"))
        resources.firebaseProjectsResult = .success([GoogleAccessibleResource(id: "other-project", title: "Other", subtitle: nil)])
        let sut = makeSUT(.reconnect(account))

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.errorMessage, String(
            localized: "This Google account can't open this account's Firebase project. Sign in with the Google account that has access to it.",
            comment: "Account wizard: linking a Google sign-in to a Firebase account restored from a backup, but the Google account picked has no access to its project."
        ))
        XCTAssertNil(sut.uiState.result)
        XCTAssertNil(GoogleLoginReferences.loginId(of: account, keychain: keychain), "nothing linked")
        XCTAssertEqual(auth.signOutCalls, ["stranger"], "the unused new login is signed out again")
        XCTAssertEqual(syncRequests, 0)
        let saved = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(saved.map(\.id), [account.id])
        XCTAssertEqual(saved.first?.appsBundles, ["demo-project"])
    }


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

    /// Imports one `.scexport` file to reach the done screen.
    private func finishImport(_ sut: AccountWizardViewModel) async throws {
        sut.selectImportFile(try makeImportFile())
        sut.uiState.importFile.password = password
        await sut.primaryAction()
        await sut.primaryAction()
    }

    func testDoneOutsideTheOnboardingOffersViewInListAndAddAnother() async throws {
        let sut = makeSUT(.kind(.importFile))
        try await finishImport(sut)

        let result = try XCTUnwrap(sut.uiState.result)
        XCTAssertEqual(sut.uiState.origin, .standard)
        XCTAssertEqual(sut.uiState.doneCloseAction, .viewInList)
        XCTAssertTrue(sut.uiState.offersAddAnother)
        XCTAssertEqual(AccountWizardCopy.doneCloseTitle(for: sut.uiState.doneCloseAction), "View in List")
        XCTAssertEqual(AccountWizardCopy.doneMessage(for: result, origin: sut.uiState.origin),
                       AccountWizardCopy.doneMessage(for: result),
                       "the accounts list copy stays outside the onboarding")
    }

    /// Regression: "Add Another Account" restarted the wizard at the Type
    /// step instead of going back to the onboarding.
    func testDoneInTheOnboardingOffersOnlyOK() async throws {
        let sut = makeSUT(.kind(.importFile), origin: .onboarding)
        try await finishImport(sut)

        let result = try XCTUnwrap(sut.uiState.result)
        XCTAssertEqual(sut.uiState.doneCloseAction, .ok)
        XCTAssertFalse(sut.uiState.offersAddAnother, "no way to restart the wizard from the onboarding")
        XCTAssertEqual(AccountWizardCopy.doneCloseTitle(for: .ok), "OK")
        let message = AccountWizardCopy.doneMessage(for: result, origin: .onboarding)
        XCTAssertFalse(message.contains("accounts list"), "the onboarding shows no accounts list")
        XCTAssertEqual(message, "It's ready to use. Tap OK to continue the setup.")
    }

    func testAddAnotherAccountDoesNothingInTheOnboarding() async throws {
        let sut = makeSUT(.kind(.importFile), origin: .onboarding)
        try await finishImport(sut)
        let result = sut.uiState.result
        let tracked = analytics.trackedEvents.count

        sut.addAnotherAccount()

        XCTAssertEqual(sut.uiState.result, result, "stays on the done screen, OK closes back to the onboarding")
        XCTAssertEqual(sut.uiState.entry, .kind(.importFile))
        XCTAssertEqual(analytics.trackedEvents.count, tracked)
    }

    func testDoneInTheOnboardingSaysOKEvenAfterAReconnect() {
        var state = AccountWizardUiState(config: AccountWizardConfig(entry: .chooseKind, kinds: []))
        state.result = AccountWizardResult(provider: .apple, names: ["Acme"], isReconnect: true)
        XCTAssertEqual(state.doneCloseAction, .done)
        XCTAssertFalse(state.offersAddAnother)

        state.origin = .onboarding
        XCTAssertEqual(state.doneCloseAction, .ok)
        XCTAssertFalse(state.offersAddAnother)
    }

    func testDoneOnboardingMessageForSeveralAccounts() {
        let result = AccountWizardResult(provider: .firebase, names: ["A", "B"], isReconnect: false)
        XCTAssertEqual(AccountWizardCopy.doneMessage(for: result, origin: .onboarding),
                       "They're ready to use. Tap OK to continue the setup.")
        XCTAssertTrue(AccountWizardCopy.doneMessage(for: result).contains("accounts list"))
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

    // MARK: - Email and password featured (flag `appleIdSignIn`)

    func testFlagOnFeaturesEmailAndPasswordAboveTheApiKeyGroup() {
        let sut = makeSUT(signIn: true)

        sut.chooseKind(.provider(.apple))

        let kind = sut.uiState.kind
        XCTAssertEqual(kind?.methods.first, .appleIdSignIn, "Email and password comes first")
        XCTAssertEqual(kind?.featuredMethod, .appleIdSignIn)
        XCTAssertEqual(kind?.apiKeyMethods, [.teamApiKey, .individualApiKey])
        XCTAssertEqual(kind?.offersEmailAndPassword, true)
        XCTAssertNotNil(AccountWizardCopy.methodFact(of: .appleIdSignIn))
        XCTAssertFalse(AccountWizardCopy.apiKeyGroupFooter.isEmpty)
        XCTAssertEqual(sut.uiState.steps, [.type, .method, .credentials, .review],
                       "Before a choice the bar keeps the shortest path, not email and password's longer one")
    }

    func testFlagOffKeepsTheTwoEqualKeyCards() {
        let sut = makeSUT(signIn: false)

        sut.chooseKind(.provider(.apple))

        let kind = sut.uiState.kind
        XCTAssertEqual(kind?.methods, [.teamApiKey, .individualApiKey])
        XCTAssertNil(kind?.featuredMethod, "No featured card, no API Key group")
        XCTAssertEqual(kind?.offersEmailAndPassword, false)
        XCTAssertNil(AccountWizardCopy.methodFact(of: .teamApiKey))
        XCTAssertNil(AccountWizardCopy.methodFact(of: .individualApiKey))
    }

    func testOtherStoresNeverFeatureAMethod() {
        let sut = makeSUT(signIn: true)

        sut.chooseKind(.provider(.googlePlay))

        XCTAssertEqual(sut.uiState.kind?.methods, [.serviceAccount, .googleSignIn])
        XCTAssertNil(sut.uiState.kind?.featuredMethod)
    }

    // MARK: - Switching from the API key form (flag `appleIdSignIn`)

    func testTheApiKeyFormSwitchesToEmailAndPasswordInPlace() {
        let sut = makeSUT(signIn: true)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)
        sut.connection?.uiState.issuerID = "issuer"
        XCTAssertTrue(sut.canSwitchToEmailAndPassword)

        sut.switchToEmailAndPassword()

        XCTAssertEqual(sut.uiState.method, .appleIdSignIn)
        XCTAssertEqual(sut.uiState.step, .credentials, "No going back to the Method step")
        XCTAssertEqual(sut.uiState.steps, [.type, .method, .credentials, .code, .items, .review])
        XCTAssertNotNil(sut.appleSignIn)
        XCTAssertNil(sut.connection)
        XCTAssertEqual(appleModes, [.addAccounts])
        XCTAssertFalse(sut.canSwitchToEmailAndPassword, "Already on email and password")
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.switchToEmailPassword, on: .accountWizardCredentials))

        // The key typed so far is still there when coming back to it.
        sut.goBack()
        XCTAssertEqual(sut.uiState.step, .method)
        sut.chooseMethod(.teamApiKey)
        XCTAssertEqual(sut.connection?.uiState.issuerID, "issuer")
    }

    func testTheIndividualKeyFormCanSwitchToo() {
        let sut = makeSUT(signIn: true)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.individualApiKey)

        sut.switchToEmailAndPassword()

        XCTAssertEqual(sut.uiState.method, .appleIdSignIn)
    }

    func testNoSwitchWithTheFlagOff() {
        let sut = makeSUT(signIn: false)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)
        let eventCount = analytics.trackedEvents.count

        XCTAssertFalse(sut.canSwitchToEmailAndPassword)
        sut.switchToEmailAndPassword()

        XCTAssertEqual(sut.uiState.method, .teamApiKey)
        XCTAssertNil(sut.appleSignIn)
        XCTAssertEqual(analytics.trackedEvents.count, eventCount, "Nothing tracked")
    }

    func testNoSwitchOutsideTheApiKeyCredentialsStep() {
        let onMethod = makeSUT(signIn: true)
        onMethod.chooseKind(.provider(.apple))
        XCTAssertFalse(onMethod.canSwitchToEmailAndPassword, "Method step")

        let onEmail = makeSUT(signIn: true)
        onEmail.chooseKind(.provider(.apple))
        onEmail.chooseMethod(.appleIdSignIn)
        XCTAssertFalse(onEmail.canSwitchToEmailAndPassword, "Already email and password")

        let firebase = makeSUT(.kind(.provider(.firebase)), signIn: true)
        firebase.chooseMethod(.serviceAccount)
        XCTAssertEqual(firebase.uiState.step, .credentials)
        XCTAssertFalse(firebase.canSwitchToEmailAndPassword, "Not App Store Connect")
    }

    // MARK: - Rescue on cancel (flag `appleIdSignIn`)

    private func onTeamKeyCredentials(signIn: Bool) -> AccountWizardViewModel {
        let sut = makeSUT(signIn: signIn)
        sut.chooseKind(.provider(.apple))
        sut.chooseMethod(.teamApiKey)
        return sut
    }

    func testCancelOnTheApiKeyStepOffersEmailAndPasswordFirst() {
        let sut = onTeamKeyCredentials(signIn: true)

        let closes = sut.requestCancel()

        XCTAssertFalse(closes, "The prompt comes first")
        XCTAssertTrue(sut.uiState.isShowingCancelRescue)
        XCTAssertEqual(analytics.actions(of: .rescueShown), [.action(.rescueShown, on: .accountWizardCredentials)])
        XCTAssertTrue(analytics.taps(of: .cancel).isEmpty, "Not cancelled yet")
    }

    func testAcceptingTheRescueSwitchesToEmailAndPassword() {
        let sut = onTeamKeyCredentials(signIn: true)
        _ = sut.requestCancel()

        sut.acceptCancelRescue()

        XCTAssertFalse(sut.uiState.isShowingCancelRescue)
        XCTAssertEqual(sut.uiState.method, .appleIdSignIn)
        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertNotNil(sut.appleSignIn)
        XCTAssertEqual(analytics.taps(of: .rescueAccepted), [.buttonTap(.rescueAccepted, on: .accountWizardCredentials)])
        XCTAssertTrue(analytics.taps(of: .cancel).isEmpty)
    }

    func testCancelAnywayCancelsWithInputAndAttempts() {
        let sut = onTeamKeyCredentials(signIn: true)
        sut.connection?.uiState.privateKey = "-----BEGIN PRIVATE KEY-----"
        _ = sut.requestCancel()

        sut.declineCancelRescue()

        XCTAssertFalse(sut.uiState.isShowingCancelRescue)
        XCTAssertEqual(sut.uiState.method, .teamApiKey)
        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardCredentials, hasInput: true, attempts: "0")])
        XCTAssertTrue(analytics.taps(of: .rescueAccepted).isEmpty)
    }

    func testTheRescueIsOfferedOncePerWizard() {
        let sut = onTeamKeyCredentials(signIn: true)
        _ = sut.requestCancel()
        sut.dismissCancelRescue()

        let closes = sut.requestCancel()

        XCTAssertTrue(closes, "The second Cancel closes")
        XCTAssertFalse(sut.uiState.isShowingCancelRescue)
        XCTAssertEqual(analytics.actions(of: .rescueShown).count, 1)
        XCTAssertEqual(analytics.actions(of: .rescueDismissed).count, 1)
        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardCredentials, hasInput: false, attempts: "0")])
    }

    /// Regression: closing the prompt without an answer used to send nothing.
    func testDismissingTheRescueReportsItOnce() {
        let sut = onTeamKeyCredentials(signIn: true)
        _ = sut.requestCancel()

        sut.dismissCancelRescue()
        sut.dismissCancelRescue()

        XCTAssertFalse(sut.uiState.isShowingCancelRescue)
        XCTAssertEqual(sut.uiState.method, .teamApiKey, "The wizard stays on the API key step")
        XCTAssertEqual(analytics.actions(of: .rescueDismissed), [.action(.rescueDismissed, on: .accountWizardCredentials)])
        XCTAssertTrue(analytics.taps(of: .cancel).isEmpty, "Not cancelled")
        XCTAssertTrue(analytics.taps(of: .rescueAccepted).isEmpty)
    }

    /// The alert's binding setter also runs after a button: an answered
    /// prompt is not reported as dismissed too.
    func testAnsweringTheRescueIsNotAlsoADismissal() {
        let accepted = onTeamKeyCredentials(signIn: true)
        _ = accepted.requestCancel()
        accepted.acceptCancelRescue()
        accepted.dismissCancelRescue()

        let declined = onTeamKeyCredentials(signIn: true)
        _ = declined.requestCancel()
        declined.declineCancelRescue()
        declined.dismissCancelRescue()

        XCTAssertTrue(analytics.actions(of: .rescueDismissed).isEmpty)
        XCTAssertEqual(analytics.taps(of: .rescueAccepted).count, 1)
        XCTAssertEqual(analytics.taps(of: .cancel).count, 1)
    }

    func testDismissWithoutThePromptReportsNothing() {
        let sut = onTeamKeyCredentials(signIn: true)

        sut.dismissCancelRescue()

        XCTAssertTrue(analytics.actions(of: .rescueDismissed).isEmpty)
    }

    func testCancelWithTheFlagOffClosesAtOnce() {
        let sut = onTeamKeyCredentials(signIn: false)

        let closes = sut.requestCancel()

        XCTAssertTrue(closes)
        XCTAssertFalse(sut.uiState.isShowingCancelRescue)
        XCTAssertTrue(analytics.actions(of: .rescueShown).isEmpty)
        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardCredentials, hasInput: false, attempts: "0")])
    }

    func testCancelOutsideTheApiKeyStepClosesAtOnce() {
        let onMethod = makeSUT(signIn: true)
        onMethod.chooseKind(.provider(.apple))
        XCTAssertTrue(onMethod.requestCancel(), "Method step")

        let onEmail = makeSUT(signIn: true)
        onEmail.chooseKind(.provider(.apple))
        onEmail.chooseMethod(.appleIdSignIn)
        XCTAssertTrue(onEmail.requestCancel(), "Email and password step")

        XCTAssertTrue(analytics.actions(of: .rescueShown).isEmpty)
    }

    // MARK: - "Add an API Key" entry (App Detail of an email-and-password account)

    func testTheAddApiKeyEntryStartsOnTheTeamKeyFormWithoutEmailAndPassword() {
        let sut = makeSUT(.addApiKey, signIn: true)

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.method, .teamApiKey)
        XCTAssertNotNil(sut.connection)
        XCTAssertEqual(sut.uiState.kind?.kind, .provider(.apple))
        XCTAssertEqual(sut.uiState.kind?.methods, [.teamApiKey, .individualApiKey], "Only the key kinds")
        XCTAssertNil(sut.uiState.kind?.featuredMethod)
        XCTAssertEqual(sut.uiState.kind?.offersEmailAndPassword, false)
        XCTAssertEqual(sut.uiState.guideMethods, [.apiKey])
        XCTAssertEqual(sut.uiState.steps, [.method, .credentials, .review])
        XCTAssertFalse(sut.canSwitchToEmailAndPassword, "Flag ON, but this entry never offers email and password")

        let eventCount = analytics.trackedEvents.count
        sut.switchToEmailAndPassword()
        XCTAssertEqual(sut.uiState.method, .teamApiKey)
        XCTAssertNil(sut.appleSignIn)
        XCTAssertEqual(analytics.trackedEvents.count, eventCount, "Nothing tracked")
    }

    func testTheAddApiKeyEntryBackToMethodListsOnlyTheKeyKinds() {
        let sut = makeSUT(.addApiKey, signIn: true)

        sut.goBack()
        XCTAssertEqual(sut.uiState.step, .method)
        XCTAssertEqual(sut.uiState.kind?.methods, [.teamApiKey, .individualApiKey])

        sut.chooseMethod(.appleIdSignIn)
        XCTAssertEqual(sut.uiState.step, .method, "Email and password is not a choice here")
        XCTAssertNil(sut.appleSignIn)

        sut.chooseMethod(.individualApiKey)
        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.method, .individualApiKey)
        XCTAssertFalse(sut.canSwitchToEmailAndPassword)
    }

    func testCancelOnTheAddApiKeyEntryClosesWithoutTheRescue() {
        let sut = makeSUT(.addApiKey, signIn: true)
        sut.connection?.uiState.privateKey = "-----BEGIN PRIVATE KEY-----"

        let closes = sut.requestCancel()

        XCTAssertTrue(closes, "Cancel just closes")
        XCTAssertFalse(sut.uiState.isShowingCancelRescue)
        XCTAssertTrue(analytics.actions(of: .rescueShown).isEmpty)
        XCTAssertEqual(analytics.taps(of: .cancel), [cancelTap(on: .accountWizardCredentials, hasInput: true, attempts: "0")])
    }

    func testTheAddApiKeyEntryWithTheFlagOffIsTheSameKeyForm() {
        let sut = makeSUT(.addApiKey, signIn: false)

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.method, .teamApiKey)
        XCTAssertEqual(sut.uiState.kind?.methods, [.teamApiKey, .individualApiKey])
        XCTAssertFalse(sut.canSwitchToEmailAndPassword)
        XCTAssertTrue(sut.requestCancel())
    }

    /// The other entry naming the team key keeps offering email and password.
    func testTheMethodEntryOnTheTeamKeyStillOffersEmailAndPassword() {
        let sut = makeSUT(.method(.provider(.apple), .teamApiKey), signIn: true)

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.kind?.methods, [.appleIdSignIn, .teamApiKey, .individualApiKey])
        XCTAssertTrue(sut.canSwitchToEmailAndPassword)
        XCTAssertFalse(sut.requestCancel(), "The rescue comes first")
        XCTAssertTrue(sut.uiState.isShowingCancelRescue)
    }

    // MARK: - Entry with the method chosen (no-accounts call to action)

    func testEmailAndPasswordEntryOpensOnItsCredentialsWithTheFlagOn() {
        let sut = makeSUT(.method(.provider(.apple), .appleIdSignIn), signIn: true)

        XCTAssertEqual(sut.uiState.step, .credentials, "Type and Method skipped")
        XCTAssertEqual(sut.uiState.method, .appleIdSignIn)
        XCTAssertEqual(sut.uiState.kind?.kind, .provider(.apple))
        XCTAssertNotNil(sut.appleSignIn, "The email and password form is ready")
        XCTAssertNil(sut.connection)
        XCTAssertEqual(appleModes, [.addAccounts])
        XCTAssertTrue(sut.canGoBack)
        XCTAssertFalse(sut.canSwitchToEmailAndPassword, "Already on email and password")
    }

    func testBackFromThePreselectedEmailAndPasswordGoesToTheMethodStep() {
        let sut = makeSUT(.method(.provider(.apple), .appleIdSignIn), signIn: true)

        sut.goBack()

        XCTAssertEqual(sut.uiState.step, .method)
        XCTAssertEqual(sut.uiState.kind?.methods, [.appleIdSignIn, .teamApiKey, .individualApiKey])
        XCTAssertFalse(sut.canGoBack, "Method is the first step of this entry: Cancel closes")

        sut.chooseMethod(.teamApiKey)

        XCTAssertEqual(sut.uiState.step, .credentials)
        XCTAssertEqual(sut.uiState.method, .teamApiKey)
        XCTAssertNotNil(sut.connection, "An API key is one tap away")
    }

    func testEmailAndPasswordEntryOpensOnTheMethodStepWithTheFlagOff() {
        let sut = makeSUT(.method(.provider(.apple), .appleIdSignIn), signIn: false)

        XCTAssertEqual(sut.uiState.step, .method)
        XCTAssertNil(sut.uiState.method)
        XCTAssertNil(sut.appleSignIn)
        XCTAssertTrue(appleModes.isEmpty, "Nothing about email and password is prepared")
        XCTAssertEqual(sut.uiState.kind?.methods, [.teamApiKey, .individualApiKey])
    }

    func testAddAnotherAccountAfterThePreselectedEntryStartsOnTheTypeStep() {
        let sut = makeSUT(.method(.provider(.apple), .appleIdSignIn), signIn: true)
        sut.uiState.result = AccountWizardResult(provider: .apple, names: ["Team"], isReconnect: false)

        sut.addAnotherAccount()

        XCTAssertEqual(sut.uiState.entry, .chooseKind)
        XCTAssertEqual(sut.uiState.step, .type)
    }
}
