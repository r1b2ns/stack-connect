import Combine
import XCTest
@testable import StackConnect

/// Settings › Push (and the subscription flow's "Choose what sends alerts",
/// same list): the Google Play row follows `googlePlayAccounts` (App Review
/// guideline 2.3.10). Shown while the flag is ON or a Google Play account is
/// stored; with the flag OFF and no Google Play account there is no Google
/// Play row. Regression: the row always showed ("Not connected", and its
/// screen had no way to connect one).
@MainActor
final class PushSettingsHubGooglePlayVisibilityTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var flagChanges: PassthroughSubject<Void, Never>!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        flagChanges = PassthroughSubject()
    }

    override func tearDown() async throws {
        storage = nil
        flagChanges = nil
        try await super.tearDown()
    }

    private func makeViewModel(flags: FeatureFlags) -> PushSettingsHubViewModel {
        PushSettingsHubViewModel(storage: storage, service: MockCIPushSubscriptionService(),
                                 appStorePush: MockAppStorePushService(),
                                 revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                 relay: MockPushRelayClient(),
                                 featureFlags: flags,
                                 flagChanges: flagChanges.eraseToAnyPublisher())
    }

    private func saveGooglePlayAccount() async throws {
        let account = AccountModel(name: "Acme Play", providerType: .googlePlay)
        try await storage.save(account, id: account.id)
    }

    func testFlagOffWithoutAGooglePlayAccountHidesTheRow() async throws {
        let apple = AccountModel(name: "Acme", providerType: .apple)
        try await storage.save(apple, id: apple.id)
        let sut = makeViewModel(flags: .googlePlayOff)

        await sut.load()

        XCTAssertFalse(sut.uiState.showsGooglePlay)
        XCTAssertEqual(sut.uiState.appStoreConnect, .appsOn(0), "The App Store Connect row stays")
    }

    func testFlagOffHidesTheRowBeforeTheFirstLoad() {
        let sut = makeViewModel(flags: .googlePlayOff)

        XCTAssertFalse(sut.uiState.showsGooglePlay)
    }

    func testFlagOffWithAStoredGooglePlayAccountShowsTheRow() async throws {
        try await saveGooglePlayAccount()
        let sut = makeViewModel(flags: .googlePlayOff)

        await sut.load()

        XCTAssertTrue(sut.uiState.showsGooglePlay)
        XCTAssertEqual(sut.uiState.googlePlay, .appsOn(0))
    }

    func testFlagOnWithoutAGooglePlayAccountShowsTheRow() async {
        let sut = makeViewModel(flags: .googlePlayOn)

        await sut.load()

        XCTAssertTrue(sut.uiState.showsGooglePlay)
        XCTAssertEqual(sut.uiState.googlePlay, .noAccount)
    }

    func testFlagTurningOnLiveShowsTheRow() async {
        let flags = FeatureFlags.googlePlayOff
        let sut = makeViewModel(flags: flags)
        await sut.load()
        XCTAssertFalse(sut.uiState.showsGooglePlay)

        flags.setEnabled(true, for: .googlePlayAccounts)
        flagChanges.send()

        XCTAssertTrue(sut.uiState.showsGooglePlay)
    }

    func testFlagTurningOffLiveHidesTheRowWithoutAGooglePlayAccount() async {
        let flags = FeatureFlags.googlePlayOn
        let sut = makeViewModel(flags: flags)
        await sut.load()
        XCTAssertTrue(sut.uiState.showsGooglePlay)

        flags.setEnabled(false, for: .googlePlayAccounts)
        flagChanges.send()

        XCTAssertFalse(sut.uiState.showsGooglePlay)
    }

    func testFlagTurningOffLiveKeepsTheRowWithAStoredGooglePlayAccount() async throws {
        try await saveGooglePlayAccount()
        let flags = FeatureFlags.googlePlayOn
        let sut = makeViewModel(flags: flags)
        await sut.load()

        flags.setEnabled(false, for: .googlePlayAccounts)
        flagChanges.send()

        XCTAssertTrue(sut.uiState.showsGooglePlay)
    }
}
