import XCTest
@testable import StackConnect

/// Settings › Push (the hub) after the push subscription lapsed: reached past
/// the gate with no subscription (`PushGateLapseTests`), it shows the
/// provider screens' one-time "Remove Webhooks / Keep for 30 Days" prompt,
/// from the relay's status, once per lapse (the same store as the provider
/// screens). "Remove" opens the webhook removal screen; closing it reloads
/// the rows' counts. Never in the subscription flow's "Choose what sends
/// alerts". Fictional values only.
@MainActor
final class PushSettingsHubLapseTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var service: MockCIPushSubscriptionService!
    private var relay: MockPushRelayClient!
    private var prompts: InMemoryPushLapsePromptStore!
    private var webhooks: MockPushWebhooksRemover!
    private var sync: MockPushEntitlementSync!
    private let lapsedAt = Date(timeIntervalSince1970: 1_800_000_000)
    private let github = CodeHostFixtures.account(.github, id: "gh.1")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        service = MockCIPushSubscriptionService()
        relay = MockPushRelayClient(identity: .fixture)
        prompts = InMemoryPushLapsePromptStore()
        webhooks = MockPushWebhooksRemover()
        sync = MockPushEntitlementSync()
    }

    override func tearDown() async throws {
        storage = nil
        service = nil
        relay = nil
        prompts = nil
        webhooks = nil
        sync = nil
        try await super.tearDown()
    }

    /// The real resolver, over in-memory doubles: `subscribed` is StoreKit's
    /// answer.
    private func makeViewModel(screen: AnalyticsScreen = .pushSettings, subscribed: Bool = false) -> PushSettingsHubViewModel {
        let access = PushAccessResolver(
            entitlement: FakePushSubscriptionPurchasing(entitlement: subscribed ? FakePushSubscriptionPurchasing.redeemedCodeEntitlement() : nil),
            sync: sync, lapsePrompts: prompts, webhooks: webhooks, gate: StubPushFeatureGate(isSubscribed: subscribed))
        return PushSettingsHubViewModel(storage: storage, service: service, appStorePush: MockAppStorePushService(),
                                        revenueHooks: InMemoryAppStoreRevenueHookStore(), relay: relay,
                                        analytics: MockAnalyticsTracker(),
                                        notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                        permission: FakePushNotificationPermission(),
                                        access: access, analyticsScreen: screen)
    }

    private func lapsedStatus() -> PushRelayDeviceStatus {
        .fixture(canPush: false, entitlement: PushRelayEntitlement(status: "expired", productId: "com.example.app.push.monthly",
                                                                    lapsedAt: lapsedAt))
    }

    // MARK: - Prompt

    func testUnansweredLapseShowsThePromptAndMarksItShown() async {
        relay.status = lapsedStatus()
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.lapsePrompt, PushSettingsLapsePrompt(lapsedAt: lapsedAt))
        XCTAssertEqual(prompts.shown, [lapsedAt], "Marked shown: the provider screens won't ask again")
    }

    func testPromptAlreadyShownForThisLapseIsNotShownAgain() async {
        relay.status = lapsedStatus()
        prompts.markShown(for: lapsedAt)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
    }

    /// Shown on the hub: a second load (back from a row's screen) doesn't ask
    /// again either.
    func testPromptShowsOnlyOncePerLapseAcrossLoads() async {
        relay.status = lapsedStatus()
        let sut = makeViewModel()
        await sut.load()
        await sut.answerLapsePrompt(removeWebhooks: false)

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertEqual(prompts.shown, [lapsedAt])
    }

    func testDeviceThatCanPushGetsNoPrompt() async {
        relay.status = .fixture(canPush: true, entitlement: PushRelayEntitlement(status: "expired", lapsedAt: lapsedAt))
        let sut = makeViewModel()

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertTrue(prompts.shown.isEmpty)
        XCTAssertTrue(sync.triggers.isEmpty, "No subscription check for a device that can push")
    }

    func testNoLapseGetsNoPrompt() async {
        relay.status = .fixture(canPush: false)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
    }

    /// StoreKit has a subscription the relay doesn't know yet: activating,
    /// not lapsed.
    func testStoreKitSubscriptionGetsNoPrompt() async {
        relay.status = lapsedStatus()
        let sut = makeViewModel(subscribed: true)

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertTrue(prompts.shown.isEmpty)
    }

    func testRelayErrorGetsNoPromptAndStillLoadsTheRows() async throws {
        try await storage.save(github, id: github.id)
        relay.status = lapsedStatus()
        relay.statusError = .network
        let sut = makeViewModel()

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertEqual(sut.uiState.gitHub, .repositoriesOn(0), "The rows load whatever the status read answered")
    }

    func testUnregisteredDeviceGetsNoPrompt() async {
        relay.identity = nil
        relay.status = lapsedStatus()
        let sut = makeViewModel()

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertTrue(prompts.shown.isEmpty)
    }

    func testRelayNotConfiguredGetsNoPrompt() async {
        relay.isConfigured = false
        relay.status = lapsedStatus()
        let sut = makeViewModel()

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
    }

    /// "Choose what sends alerts" (same view model, right after subscribing)
    /// never asks, even with a lapse on the relay.
    func testConfigureStepNeverSetsThePrompt() async {
        relay.status = lapsedStatus()
        let sut = makeViewModel(screen: .onboardingPushConfigure)

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertTrue(prompts.shown.isEmpty, "Not marked: Settings › Push still asks later")
    }

    // MARK: - Answers

    func testRemoveOpensTheRemovalScreenAndClosingItReloadsTheCounts() async throws {
        try await storage.save(github, id: github.id)
        service.items = [.fixture(accountId: github.id, path: "octo/one", hookId: "hook-1")]
        relay.status = lapsedStatus()
        let sut = makeViewModel()
        await sut.load()
        XCTAssertEqual(sut.uiState.gitHub, .repositoriesOn(1))

        await sut.answerLapsePrompt(removeWebhooks: true)

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertNotNil(sut.uiState.webhookRemoval)
        XCTAssertTrue(sut.uiState.webhookRemoval?.remover === webhooks, "The screen runs the resolver's remover")

        // The removal screen ran and turned the repository off.
        service.items = []
        await sut.webhookRemovalClosed()

        XCTAssertNil(sut.uiState.webhookRemoval)
        XCTAssertEqual(sut.uiState.gitHub, .repositoriesOn(0), "Counts reloaded")
    }

    func testKeepRemovesNothingAndNeverOpensTheRemovalScreen() async {
        relay.status = lapsedStatus()
        let sut = makeViewModel()
        await sut.load()

        await sut.answerLapsePrompt(removeWebhooks: false)

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertNil(sut.uiState.webhookRemoval)
        XCTAssertEqual(webhooks.calls, 0)
    }
}
