import XCTest
import APIProviderFirebase
@testable import StackConnect

/// `FeatureFlag.googleSensitiveScopes` and its single policy
/// `GoogleSensitiveScopePolicy`: while OFF the app never asks Google for
/// `cloud-platform` / `analytics.readonly`. The Remote Config and Analytics
/// screens of a Google sign-in account without the scope explain that they need
/// a service account key; a login that already granted the scope keeps using
/// it; `GoogleAuthService` drops / refuses the sensitive scopes. ON: the
/// incremental "Grant Access" flow as before.
@MainActor
final class GoogleSensitiveScopesFlagTests: XCTestCase {

    private typealias Fixtures = GoogleSignInFirebaseFixtures

    private var suites: [String] = []
    private var previousProviders: (any FirebaseProviderMaking)!
    private var executor: ScriptedFirebaseExecutor!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var storage: MockPersistentStorable!
    private var adapter: MockGrowthAdapter!
    private let account = GoogleSignInFirebaseFixtures.account()
    private let project = GoogleSignInFirebaseFixtures.project
    private let remoteKey = "google_sensitive_scopes_enabled"

    override func setUp() async throws {
        try await super.setUp()
        previousProviders = BackendEnvironment.firebaseProviders
        executor = ScriptedFirebaseExecutor { request in Self.answer(request) }
        BackendEnvironment.firebaseProviders = ScriptedFirebaseProviderFactory(executor: executor)
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        storage = MockPersistentStorable()
        adapter = MockGrowthAdapter()
        Fixtures.storeCredentials(for: account, in: keychain)
    }

    override func tearDown() async throws {
        BackendEnvironment.firebaseProviders = previousProviders
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        previousProviders = nil
        executor = nil
        keychain = nil
        analytics = nil
        storage = nil
        adapter = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// `enabled` stored for the flag (`nil`: not stored), with `remote` values.
    private func flags(_ enabled: Bool?, remote: [String: Bool] = [:]) -> FeatureFlags {
        let suite = "GoogleSensitiveScopesFlagTests.\(UUID().uuidString)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        if let enabled {
            defaults.set(enabled, forKey: FeatureFlag.googleSensitiveScopes.rawValue)
        }
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: remote))
    }

    private func policy(_ enabled: Bool) -> GoogleSensitiveScopePolicy {
        GoogleSensitiveScopePolicy(featureFlags: flags(enabled))
    }

    private func recovery(auth: MockGoogleAuthService, enabled: Bool, account: AccountModel? = nil) -> GoogleAccessRecovery {
        GoogleAccessRecovery(account: account ?? self.account, keychain: keychain, auth: auth,
                             sensitiveScopes: policy(enabled), analytics: analytics, screen: .remoteConfig)
    }

    private func remoteConfig(auth: MockGoogleAuthService, enabled: Bool) -> RemoteConfigViewModel {
        RemoteConfigViewModel(project: project, account: account, keychain: keychain, analytics: analytics,
                              googleAuth: auth, featureFlags: flags(enabled))
    }

    private func analyticsDashboard(auth: MockGoogleAuthService, enabled: Bool) -> AnalyticsDashboardViewModel {
        AnalyticsDashboardViewModel(project: project, account: account, keychain: keychain, analytics: analytics,
                                    googleAuth: auth, featureFlags: flags(enabled))
    }

    private func growthFlags(auth: MockGoogleAuthService, enabled: Bool) -> GrowthFlagsViewModel {
        GrowthFlagsViewModel(project: GrowthFixtures.project(accountId: account.id), account: account, screen: .growthFlags,
                             storage: storage, keychain: keychain, analytics: analytics, googleAuth: auth,
                             adapterFactory: MockGrowthAdapterFactory(adapter: adapter), featureFlags: flags(enabled))
    }

    private func growthMetrics(auth: MockGoogleAuthService, enabled: Bool) -> GrowthMetricsViewModel {
        GrowthMetricsViewModel(project: GrowthFixtures.project(accountId: account.id), account: account,
                               storage: storage, keychain: keychain, analytics: analytics, googleAuth: auth,
                               adapterFactory: MockGrowthAdapterFactory(adapter: adapter), featureFlags: flags(enabled))
    }

    // MARK: - Flag definition

    func testFlagDefinitionAndRemoteKey() {
        XCTAssertEqual(FeatureFlag.googleSensitiveScopes.rawValue, "featureFlag.googleSensitiveScopes")
        XCTAssertEqual(FeatureFlag.googleSensitiveScopes.remoteConfigKey, remoteKey)
        #if DEBUG
        XCTAssertTrue(FeatureFlag.googleSensitiveScopes.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.googleSensitiveScopes.defaultValue)
        #endif
    }

    func testRemoteValueDrivesTheFlagAndAStoredValueWins() {
        XCTAssertEqual(flags(nil).isEnabled(.googleSensitiveScopes), FeatureFlag.googleSensitiveScopes.defaultValue)
        XCTAssertTrue(flags(nil, remote: [remoteKey: true]).isEnabled(.googleSensitiveScopes))
        XCTAssertFalse(flags(nil, remote: [remoteKey: false]).isEnabled(.googleSensitiveScopes))
        XCTAssertFalse(flags(false, remote: [remoteKey: true]).isEnabled(.googleSensitiveScopes))
        XCTAssertTrue(flags(true, remote: [remoteKey: false]).isEnabled(.googleSensitiveScopes))
    }

    // MARK: - Policy

    func testSensitiveScopesAreTheFeatureScopesAndNotInTheSignInSet() {
        XCTAssertEqual(GoogleSensitiveScopePolicy.sensitiveScopes, [GoogleOAuthScope.cloudPlatform, GoogleOAuthScope.analyticsReadOnly])
        XCTAssertTrue(GoogleSensitiveScopePolicy.sensitiveScopes.isDisjoint(with: GoogleOAuthScope.signIn))
    }

    func testPolicyDropsSensitiveScopesOnlyWhileOff() {
        let scopes = GoogleOAuthScope.signIn + [GoogleOAuthScope.cloudPlatform, GoogleOAuthScope.analyticsReadOnly]

        XCTAssertFalse(policy(false).allowsSensitiveScopes)
        XCTAssertEqual(policy(false).requestableScopes(scopes), GoogleOAuthScope.signIn)
        XCTAssertTrue(policy(true).allowsSensitiveScopes)
        XCTAssertEqual(policy(true).requestableScopes(scopes), scopes)
    }

    func testPolicyReasonForAMissingScopeFollowsTheFlag() {
        XCTAssertEqual(policy(false).missingScopeReason(for: .remoteConfig), .serviceAccountRequired(.remoteConfig))
        XCTAssertEqual(policy(false).missingScopeReason(for: .analytics), .serviceAccountRequired(.analytics))
        XCTAssertEqual(policy(true).missingScopeReason(for: .remoteConfig), .permissionNeeded(.remoteConfig))
        XCTAssertEqual(policy(true).missingScopeReason(for: .analytics), .permissionNeeded(.analytics))
    }

    // MARK: - GoogleAccessRecovery

    func testRecoveryOffWithoutGrantExplainsAndNeverRequests() async {
        let auth = Fixtures.auth()
        let sut = recovery(auth: auth, enabled: false)

        let prompt = sut.promptBeforeLoading(.remoteConfig)
        XCTAssertEqual(prompt, GoogleAccessPrompt(reason: .serviceAccountRequired(.remoteConfig), email: Fixtures.email))

        let resolved = await sut.resolve(XCTUnwrapOrFail(prompt)) { _ in XCTFail("nothing to update") }
        XCTAssertFalse(resolved)
        XCTAssertTrue(auth.additionalScopesCalls.isEmpty)
        XCTAssertTrue(auth.reauthenticateCalls.isEmpty)
    }

    func testRecoveryOffKeepsUsingAnExistingGrant() {
        let sut = recovery(auth: Fixtures.auth(extraScopes: [GoogleOAuthScope.cloudPlatform]), enabled: false)

        XCTAssertNil(sut.promptBeforeLoading(.remoteConfig))
        XCTAssertEqual(sut.promptBeforeLoading(.analytics)?.reason, .serviceAccountRequired(.analytics), "each screen checks its own scope")
    }

    func testRecoveryOffTurnsAScopeInsufficientAnswerIntoTheExplanation() {
        let sut = recovery(auth: Fixtures.auth(extraScopes: [GoogleOAuthScope.cloudPlatform]), enabled: false)
        let response = try? APIProviderFirebase.jsonDecoder.decode(
            ErrorResponse.self, from: Data(ScriptedFirebaseExecutor.scopeInsufficientJSON.utf8))
        let error = APIProviderFirebase.Error.requestFailure(403, response, nil)

        XCTAssertEqual(sut.prompt(for: error, feature: .remoteConfig)?.reason, .serviceAccountRequired(.remoteConfig))
    }

    func testRecoveryOffNeverGrantsFromAStaleGrantAccessPrompt() async {
        let auth = Fixtures.auth()
        let sut = recovery(auth: auth, enabled: false)
        var updates: [GoogleAccessPrompt] = []

        let resolved = await sut.resolve(GoogleAccessPrompt(reason: .permissionNeeded(.analytics), email: Fixtures.email)) { updates.append($0) }

        XCTAssertFalse(resolved)
        XCTAssertTrue(auth.additionalScopesCalls.isEmpty)
        XCTAssertEqual(updates.last?.reason, .serviceAccountRequired(.analytics))
        XCTAssertEqual(updates.last?.isWorking, false)
    }

    func testRecoveryOnAsksForTheScope() async {
        let auth = Fixtures.auth()
        auth.additionalScopesResult = .success(Fixtures.result(scopes: GoogleOAuthScope.signIn + [GoogleOAuthScope.cloudPlatform]))
        let sut = recovery(auth: auth, enabled: true)

        let prompt = sut.promptBeforeLoading(.remoteConfig)
        XCTAssertEqual(prompt?.reason, .permissionNeeded(.remoteConfig))

        let resolved = await sut.resolve(XCTUnwrapOrFail(prompt)) { _ in }
        XCTAssertTrue(resolved)
        XCTAssertEqual(auth.additionalScopesCalls.map(\.scopes), [[GoogleOAuthScope.cloudPlatform]])
    }

    func testServiceAccountsAreUntouchedWhileOff() {
        let serviceAccount = AccountModel(id: "sa", name: "SA", providerType: .firebase)
        keychain.setObject(FirebaseCredentials(serviceAccountJSON: "{}"), forKey: "credentials.sa")
        let sut = recovery(auth: Fixtures.auth(), enabled: false, account: serviceAccount)

        XCTAssertNil(sut.promptBeforeLoading(.remoteConfig))
        XCTAssertNil(sut.promptBeforeLoading(.analytics))
    }

    // MARK: - GoogleAuthService

    private func authService(enabled: Bool, http: MockGoogleHTTPClient, authenticator: MockGoogleWebAuthenticator) -> GoogleAuthService {
        GoogleAuthService(
            configuration: GoogleAuthFixtures.configuration,
            http: http,
            store: GoogleLoginKeychainStore(keychain: keychain),
            authenticator: authenticator,
            status: MockGoogleLoginStatus(),
            sensitiveScopes: policy(enabled)
        )
    }

    private func requestedScopes(_ authenticator: MockGoogleWebAuthenticator) -> [String] {
        guard let url = authenticator.authorizationURLs.first,
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "scope" })?.value
        else { return [] }
        return value.split(separator: " ").map(String.init)
    }

    func testServiceOffRefusesAnIncrementalRequestWithoutOpeningGoogle() async {
        let http = MockGoogleHTTPClient()
        let authenticator = MockGoogleWebAuthenticator()
        GoogleLoginKeychainStore(keychain: keychain).save(GoogleAuthFixtures.grant())
        let sut = authService(enabled: false, http: http, authenticator: authenticator)

        do {
            _ = try await sut.requestAdditionalScopes([GoogleOAuthScope.analyticsReadOnly], for: "user-1")
            XCTFail("Expected sensitiveScopeUnavailable")
        } catch {
            XCTAssertEqual(error as? GoogleAuthError, .sensitiveScopeUnavailable)
        }
        XCTAssertTrue(authenticator.authorizationURLs.isEmpty, "Google's page never opened")
        XCTAssertTrue(http.requests.isEmpty)
    }

    func testServiceOffSignInAgainDropsAPreviouslyGrantedSensitiveScope() async throws {
        let http = MockGoogleHTTPClient()
        let authenticator = MockGoogleWebAuthenticator()
        GoogleLoginKeychainStore(keychain: keychain).save(GoogleAuthFixtures.grant(scopes: GoogleOAuthScope.signIn + [GoogleOAuthScope.cloudPlatform]))
        http.respond(to: "/token", json: GoogleAuthFixtures.tokenResponse(refreshToken: "new-refresh"))
        let sut = authService(enabled: false, http: http, authenticator: authenticator)

        _ = try await sut.reauthenticate(loginId: "user-1")

        let requested = Set(requestedScopes(authenticator))
        XCTAssertTrue(requested.isSuperset(of: GoogleOAuthScope.signIn))
        XCTAssertTrue(requested.isDisjoint(with: GoogleSensitiveScopePolicy.sensitiveScopes))
    }

    func testServiceOffSignInNeverAsksForASensitiveScope() async throws {
        let http = MockGoogleHTTPClient()
        let authenticator = MockGoogleWebAuthenticator()
        http.respond(to: "/token", json: GoogleAuthFixtures.tokenResponse())
        let sut = authService(enabled: false, http: http, authenticator: authenticator)

        _ = try await sut.signIn(scopes: GoogleOAuthScope.signIn + [GoogleOAuthScope.analyticsReadOnly])

        XCTAssertEqual(Set(requestedScopes(authenticator)), Set(GoogleOAuthScope.signIn))
    }

    func testServiceOnStillRequestsTheSensitiveScope() async throws {
        let http = MockGoogleHTTPClient()
        let authenticator = MockGoogleWebAuthenticator()
        GoogleLoginKeychainStore(keychain: keychain).save(GoogleAuthFixtures.grant())
        http.respond(to: "/token", json: GoogleAuthFixtures.tokenResponse(refreshToken: nil, scopes: GoogleOAuthScope.signIn + [GoogleOAuthScope.cloudPlatform]))
        let sut = authService(enabled: true, http: http, authenticator: authenticator)

        _ = try await sut.requestAdditionalScopes([GoogleOAuthScope.cloudPlatform], for: "user-1")

        XCTAssertTrue(requestedScopes(authenticator).contains(GoogleOAuthScope.cloudPlatform))
    }

    // MARK: - Remote Config screen

    func testRemoteConfigOffWithoutGrantShowsTheServiceAccountMessage() async {
        let auth = Fixtures.auth()
        let sut = remoteConfig(auth: auth, enabled: false)

        await sut.load()
        await sut.resolveGoogleAccess()

        XCTAssertEqual(sut.uiState.googleAccessPrompt?.reason, .serviceAccountRequired(.remoteConfig))
        XCTAssertNil(sut.uiState.error)
        XCTAssertTrue(executor.requests.isEmpty, "no API call")
        XCTAssertTrue(auth.additionalScopesCalls.isEmpty, "never asks Google")
    }

    func testRemoteConfigOffWithAnExistingGrantLoads() async {
        let sut = remoteConfig(auth: Fixtures.auth(extraScopes: [GoogleOAuthScope.cloudPlatform]), enabled: false)

        await sut.load()

        XCTAssertNil(sut.uiState.googleAccessPrompt)
        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.parameters.map(\.name), ["welcome_flag"])
    }

    func testRemoteConfigOnWithoutGrantOffersGrantAccess() async {
        let sut = remoteConfig(auth: Fixtures.auth(), enabled: true)

        await sut.load()

        XCTAssertEqual(sut.uiState.googleAccessPrompt?.reason, .permissionNeeded(.remoteConfig))
    }

    // MARK: - Analytics screen

    func testAnalyticsOffWithoutGrantShowsTheServiceAccountMessage() async {
        let auth = Fixtures.auth()
        let sut = analyticsDashboard(auth: auth, enabled: false)

        await sut.load()
        await sut.resolveGoogleAccess()

        XCTAssertEqual(sut.uiState.googleAccessPrompt?.reason, .serviceAccountRequired(.analytics))
        XCTAssertTrue(executor.requests.isEmpty)
        XCTAssertTrue(auth.additionalScopesCalls.isEmpty)
    }

    func testAnalyticsOffWithAnExistingGrantLoads() async {
        let sut = analyticsDashboard(auth: Fixtures.auth(extraScopes: [GoogleOAuthScope.analyticsReadOnly]), enabled: false)

        await sut.load()

        XCTAssertNil(sut.uiState.googleAccessPrompt)
        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.propertyId, "123")
    }

    func testAnalyticsOnWithoutGrantOffersGrantAccess() async {
        let sut = analyticsDashboard(auth: Fixtures.auth(), enabled: true)

        await sut.load()

        XCTAssertEqual(sut.uiState.googleAccessPrompt?.reason, .permissionNeeded(.analytics))
    }

    // MARK: - Growth screens

    func testGrowthFlagsFollowThePolicy() async {
        let auth = Fixtures.auth()
        let off = growthFlags(auth: auth, enabled: false)
        await off.load()
        await off.resolveGoogleAccess()
        XCTAssertEqual(off.uiState.googleAccessPrompt?.reason, .serviceAccountRequired(.remoteConfig))
        XCTAssertTrue(auth.additionalScopesCalls.isEmpty)
        XCTAssertTrue(adapter.calls.isEmpty)

        let on = growthFlags(auth: Fixtures.auth(), enabled: true)
        await on.load()
        XCTAssertEqual(on.uiState.googleAccessPrompt?.reason, .permissionNeeded(.remoteConfig))
    }

    func testGrowthFlagsOffWithAnExistingGrantLoad() async {
        let project = GrowthFixtures.project(accountId: account.id)
        adapter.documents = [project.id: .success(GrowthFixtures.document(project: project))]
        let sut = growthFlags(auth: Fixtures.auth(extraScopes: [GoogleOAuthScope.cloudPlatform]), enabled: false)

        await sut.load()

        XCTAssertNil(sut.uiState.googleAccessPrompt)
        XCTAssertEqual(adapter.calls, ["flags:demo"])
    }

    func testGrowthMetricsFollowThePolicy() async {
        let auth = Fixtures.auth()
        let off = growthMetrics(auth: auth, enabled: false)
        await off.load()
        await off.resolveGoogleAccess()
        XCTAssertEqual(off.uiState.googleAccessPrompt?.reason, .serviceAccountRequired(.analytics))
        XCTAssertTrue(auth.additionalScopesCalls.isEmpty)
        XCTAssertTrue(adapter.calls.isEmpty)

        let on = growthMetrics(auth: Fixtures.auth(), enabled: true)
        await on.load()
        XCTAssertEqual(on.uiState.googleAccessPrompt?.reason, .permissionNeeded(.analytics))

        let granted = growthMetrics(auth: Fixtures.auth(extraScopes: [GoogleOAuthScope.analyticsReadOnly]), enabled: false)
        await granted.load()
        XCTAssertNil(granted.uiState.googleAccessPrompt)
        XCTAssertEqual(adapter.calls, ["metrics:demo"])
    }

    // MARK: - Firebase answers

    private nonisolated static func answer(_ request: URLRequest) -> (status: Int, json: String) {
        let url = request.url?.absoluteString ?? ""
        if url.contains("remoteConfig") {
            return (200, #"{"parameters": {"welcome_flag": {"defaultValue": {"value": "on"}}}}"#)
        }
        if url.contains("analyticsDetails") {
            return (200, #"{"analyticsProperty": {"id": "123", "displayName": "Demo"}}"#)
        }
        if url.contains(":runReport") {
            return (200, #"{"rows": [{"dimensionValues": [{"value": "20261118"}], "metricValues": [{"value": "7"}, {"value": "20"}, {"value": "40"}]}]}"#)
        }
        return (404, "{}")
    }
}

private extension XCTestCase {
    /// The prompt, or a placeholder after recording a failure.
    func XCTUnwrapOrFail(_ prompt: GoogleAccessPrompt?, file: StaticString = #filePath, line: UInt = #line) -> GoogleAccessPrompt {
        guard let prompt else {
            XCTFail("Expected a prompt", file: file, line: line)
            return GoogleAccessPrompt(reason: .signInRequired)
        }
        return prompt
    }
}
