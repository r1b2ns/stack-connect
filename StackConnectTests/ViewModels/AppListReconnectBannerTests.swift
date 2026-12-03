import Combine
import SwiftUI
import XCTest
import StackProtocols
@testable import StackConnect

/// The status banner of the per-account apps lists (App Store Connect,
/// Google Play, Firebase projects and apps): tappable to reconnect only when
/// the account is disconnected and can be fixed in place (sign in again,
/// re-import the file), and re-checked when the status changes or the
/// reconnect wizard closes. Asserts state, never translated text.
@MainActor
final class AppListReconnectBannerTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var provider: MockAccountStatusProvider!
    private var analytics: MockAnalyticsTracker!
    private var notificationCenter: NotificationCenter!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        provider = MockAccountStatusProvider()
        analytics = MockAnalyticsTracker()
        notificationCenter = NotificationCenter()
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        provider = nil
        analytics = nil
        notificationCenter = nil
        try await super.tearDown()
    }

    private func waitUntil(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), "condition not met in time", file: file, line: line)
    }

    // MARK: - Fixtures

    /// An Apple ID account whose session reference is on the device.
    private func makeAppleIdAccount() async throws -> AccountModel {
        let account = AccountModel(name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
        keychain.setObject(
            AppleCredentials(webSession: AppleWebSessionReference(appleId: "dev@example.com", teamId: 1, teamName: "Acme")),
            forKey: "credentials.\(account.id)"
        )
        try await storage.save(account, id: account.id)
        return account
    }

    private func makeKeyFileAccount() async throws -> AccountModel {
        let account = AccountModel(name: "Team", providerType: .apple)
        keychain.setObject(AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "pk"), forKey: "credentials.\(account.id)")
        try await storage.save(account, id: account.id)
        return account
    }

    private func makeAppListSUT(_ account: AccountModel) -> AppListViewModel {
        AppListViewModel(
            account: account,
            storage: storage,
            keychain: keychain,
            analytics: analytics,
            statusProvider: provider,
            notificationCenter: notificationCenter
        )
    }

    private func makeGooglePlaySUT(_ account: AccountModel, statusProvider: AccountStatusProviding? = nil) -> GooglePlayAppListViewModel {
        GooglePlayAppListViewModel(
            account: account,
            keychain: keychain,
            storage: storage,
            connectivity: MockConnectivityProviding(online: true),
            analytics: analytics,
            statusProvider: statusProvider ?? provider,
            notificationCenter: notificationCenter,
            dashboardDidChange: { _ in }
        )
    }

    /// The real resolver over the mocks: statuses follow the stored account
    /// record (expiry) and the Keychain.
    private func makeRealStatusProvider() -> AccountStatusService {
        AccountStatusService(
            storage: storage,
            keychain: keychain,
            resolver: AccountStatusResolver(
                keychain: keychain,
                signInExpiry: ExpiredSignInResolver(
                    keychain: keychain,
                    appleStatus: MockAppleSessionStatus(),
                    googleStatus: MockGoogleLoginStatus()
                ),
                autoReauth: MockAppleSessionAutoReauthenticator()
            ),
            notificationCenter: notificationCenter,
            syncFinished: Empty().eraseToAnyPublisher()
        )
    }

    // MARK: - App Store Connect: shown

    func testAnExpiredAppleIdSignInShowsTheSignInAgainBanner() async throws {
        let account = try await makeAppleIdAccount()
        provider.statusesById = [account.id: .of(.signInExpired)]
        let sut = makeAppListSUT(account)

        await sut.loadApps()

        XCTAssertEqual(sut.uiState.accountStatus?.level, .disconnected)
        XCTAssertEqual(sut.uiState.reconnectMethod, .appleIdSignIn)
    }

    func testAnAppleIdAccountWhoseReferenceIsGoneShowsTheSignInAgainBanner() async throws {
        let account = AccountModel(name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
        try await storage.save(account, id: account.id)
        provider.statusesById = [account.id: .of(.missingCredentials)]
        let sut = makeAppListSUT(account)

        await sut.loadApps()

        XCTAssertEqual(sut.uiState.reconnectMethod, .appleIdSignIn)
    }

    func testAnExpiredSharedAccountShowsTheReimportBanner() async throws {
        let account = AccountModel(name: "Shared", providerType: .apple, origin: .imported, expirationDate: .distantPast)
        try await storage.save(account, id: account.id)
        provider.statusesById = [account.id: .of(.accessExpired)]
        let sut = makeAppListSUT(account)

        await sut.loadApps()

        XCTAssertEqual(sut.uiState.reconnectMethod, .scexportFile)
    }

    // MARK: - App Store Connect: hidden

    func testAReconnectingAppleIdHasNoTappableBanner() async throws {
        // The app is signing in again on its own: the notice shows, the tap doesn't.
        let account = try await makeAppleIdAccount()
        provider.statusesById = [account.id: .of(.signInReconnecting)]
        let sut = makeAppListSUT(account)

        await sut.loadApps()

        XCTAssertEqual(sut.uiState.accountStatus?.level, .reconnecting)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    func testPendingAgreementsHaveNoTappableBanner() async throws {
        let account = try await makeAppleIdAccount()
        provider.statusesById = [account.id: .of(.pendingAgreements)]
        let sut = makeAppListSUT(account)

        await sut.loadApps()

        XCTAssertEqual(sut.uiState.accountStatus?.level, .needsAttention)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    func testAWorkingAccountHasNoBanner() async throws {
        let account = try await makeAppleIdAccount()
        let sut = makeAppListSUT(account)

        await sut.loadApps()

        XCTAssertNil(sut.uiState.accountStatus)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    func testAKeyFileAccountWithMissingCredentialsHasNoTappableBanner() async throws {
        // A key file is removed and added again, never reconnected.
        let account = try await makeKeyFileAccount()
        provider.statusesById = [account.id: .of(.missingCredentials)]
        let sut = makeAppListSUT(account)

        await sut.loadApps()

        XCTAssertEqual(sut.uiState.accountStatus?.level, .disconnected)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    // MARK: - App Store Connect: updates

    func testAStatusChangeClearsTheBanner() async throws {
        let account = try await makeAppleIdAccount()
        provider.statusesById = [account.id: .of(.signInExpired)]
        let sut = makeAppListSUT(account)
        await sut.loadApps()
        XCTAssertEqual(sut.uiState.reconnectMethod, .appleIdSignIn)

        provider.statusesById = [:]
        provider.sendChange()

        await waitUntil { sut.uiState.accountStatus == nil && sut.uiState.reconnectMethod == nil }
    }

    func testClosingTheReconnectWizardRechecksTheStatus() async throws {
        let account = try await makeAppleIdAccount()
        provider.statusesById = [account.id: .of(.signInExpired)]
        let sut = makeAppListSUT(account)
        await sut.loadApps()
        let requestsBefore = provider.statusRequests.count

        provider.statusesById = [:]
        await sut.reconnectDidFinish()

        XCTAssertGreaterThan(provider.statusRequests.count, requestsBefore)
        XCTAssertNil(sut.uiState.accountStatus)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    func testAnAccountsChangeRechecksTheStatus() async throws {
        // A re-import in place posts `accountsDidChange`.
        let account = AccountModel(name: "Shared", providerType: .apple, origin: .imported, expirationDate: .distantPast)
        try await storage.save(account, id: account.id)
        provider.statusesById = [account.id: .of(.accessExpired)]
        let sut = makeAppListSUT(account)
        await sut.loadApps()
        XCTAssertEqual(sut.uiState.reconnectMethod, .scexportFile)

        provider.statusesById = [:]
        notificationCenter.post(name: .accountsDidChange, object: nil)

        await waitUntil { sut.uiState.reconnectMethod == nil }
    }

    // MARK: - Google Play

    func testAnExpiredGoogleLoginShowsTheSignInAgainBannerAndAChangeClearsIt() {
        let account = AccountModel(name: "Client", providerType: .googlePlay, authMethod: .googleSignIn)
        keychain.setObject(GooglePlayCredentials(googleLoginId: "user-1"), forKey: "credentials.\(account.id)")
        provider.statusesById = [account.id: .of(.signInExpired)]
        let sut = makeGooglePlaySUT(account)

        sut.reloadAccountStatus()
        XCTAssertEqual(sut.uiState.reconnectMethod, .googleSignIn)

        provider.statusesById = [:]
        provider.sendChange()
        XCTAssertNil(sut.uiState.accountStatus)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    func testAGoogleServiceAccountHasNoTappableBanner() {
        let account = AccountModel(name: "Play", providerType: .googlePlay)
        keychain.setObject(GooglePlayCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON()), forKey: "credentials.\(account.id)")
        provider.statusesById = [account.id: .of(.missingCredentials)]
        let sut = makeGooglePlaySUT(account)

        sut.reloadAccountStatus()

        XCTAssertEqual(sut.uiState.accountStatus?.level, .disconnected)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    func testGooglePlayReimportClearsTheBannerOnceTheWizardCloses() async throws {
        // Regression guard: the list must re-read the stored account (new
        // expiry) instead of resolving the stale record it was opened with.
        let account = AccountModel(name: "Shared", providerType: .googlePlay, origin: .imported, expirationDate: .distantPast)
        keychain.setObject(GooglePlayCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON()), forKey: "credentials.\(account.id)")
        try await storage.save(account, id: account.id)
        let sut = makeGooglePlaySUT(account, statusProvider: makeRealStatusProvider())

        sut.reloadAccountStatus()
        XCTAssertEqual(sut.uiState.accountStatus?.issues, [.accessExpired])
        XCTAssertEqual(sut.uiState.reconnectMethod, .scexportFile)

        let renewed = AccountModel(
            id: account.id, name: account.name, providerType: .googlePlay,
            origin: .imported, expirationDate: Date().addingTimeInterval(30 * 24 * 3600)
        )
        try await storage.save(renewed, id: account.id)
        await sut.reconnectDidFinish()

        XCTAssertNil(sut.uiState.accountStatus)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    // MARK: - Firebase

    func testFirebaseProjectListOffersReimportAndClearsItAfterTheWizard() async throws {
        let account = AccountModel(name: "Shared", providerType: .firebase, origin: .imported, expirationDate: .distantPast)
        try await storage.save(account, id: account.id)
        provider.statusesById = [account.id: .of(.accessExpired)]
        let sut = FirebaseProjectListViewModel(
            account: account, keychain: keychain, analytics: analytics,
            statusProvider: provider, storage: storage, notificationCenter: notificationCenter
        )

        sut.reloadAccountStatus()
        XCTAssertEqual(sut.uiState.reconnectMethod, .scexportFile)

        provider.statusesById = [:]
        await sut.reconnectDidFinish()

        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    func testFirebaseAppListHidesTheTapWhileNeedingAttentionOnly() {
        let account = AccountModel(name: "Shared", providerType: .firebase, origin: .imported, expirationDate: .distantFuture)
        provider.statusesById = [account.id: .of(.accessExpiringSoon)]
        let sut = FirebaseAppListViewModel(
            account: account,
            project: FirebaseProjectModel(id: "p", displayName: "Project", projectId: "p"),
            keychain: keychain,
            analytics: analytics,
            statusProvider: provider,
            storage: storage,
            notificationCenter: notificationCenter
        )

        sut.reloadAccountStatus()

        XCTAssertEqual(sut.uiState.accountStatus?.level, .needsAttention)
        XCTAssertNil(sut.uiState.reconnectMethod)
    }

    // MARK: - Banner action

    func testTheBannerActionFollowsTheReconnectMethod() {
        XCTAssertNil(StackAccountStatusAction(reconnect: nil, on: .appList, perform: {}))

        let signIn = StackAccountStatusAction(reconnect: .googleSignIn, on: .googlePlayAppList, perform: {})
        XCTAssertEqual(signIn?.screen, .googlePlayAppList)
        XCTAssertEqual(signIn?.systemImage, AccountWizardMethod.googleSignIn.reconnectSystemImage)
        XCTAssertEqual(signIn?.title, AccountWizardMethod.appleIdSignIn.reconnectTitle)

        let reimport = StackAccountStatusAction(reconnect: .scexportFile, on: .appList, perform: {})
        XCTAssertEqual(reimport?.systemImage, "square.and.arrow.down")
        XCTAssertNotEqual(reimport?.title, signIn?.title)
    }

    func testTheBannerTapIsTrackedAsSignInAgainOnTheListScreen() {
        var tapped = false
        StackTrackedButton<EmptyView>.performTap(.signInAgain, on: .appList, with: analytics) { tapped = true }

        XCTAssertTrue(tapped)
        XCTAssertEqual(analytics.taps(of: .signInAgain).count, 1)
    }
}
