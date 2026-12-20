import XCTest
@testable import StackConnect

/// StackConnect Push billing on the app side (plan `push-billing.md`
/// A1–A3): the purchase's owner token, the reports to the push service
/// (`PushEntitlementSync`), the paywall's reporter and Settings › Push's
/// access resolution. Fictional ids and JWS only.
@MainActor
final class PushEntitlementSyncTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var transactions: StubPushEntitlementTransactions!
    private var pending: InMemoryPushEntitlementReportPendingStore!
    private var analytics: MockAnalyticsTracker!
    private var center: NotificationCenter!

    override func setUp() async throws {
        try await super.setUp()
        relay = MockPushRelayClient(identity: .fixture)
        transactions = StubPushEntitlementTransactions(jws: ["jws.monthly"])
        pending = InMemoryPushEntitlementReportPendingStore()
        analytics = MockAnalyticsTracker()
        center = NotificationCenter()
    }

    private func makeSync(subscribed: Bool = true) -> PushEntitlementSync {
        let relay = relay!
        return PushEntitlementSync(
            relay: { relay }, transactions: transactions,
            entitlement: FakePushSubscriptionPurchasing(entitlement: subscribed ? FakePushSubscriptionPurchasing.redeemedCodeEntitlement() : nil),
            pending: pending, analytics: analytics, isEnabled: true)
    }

    // MARK: - Report

    func testStoreReportSendsTheVerifiedTransactions() async {
        let outcome = await makeSync().report(.store)

        XCTAssertEqual(relay.reportedTransactions, [["jws.monthly"]])
        XCTAssertTrue(outcome.canPush)
        XCTAssertFalse(pending.isPending)
    }

    func testAStoreReportRegistersAnUnregisteredDeviceFirst() async {
        relay.identity = nil

        let outcome = await makeSync().report(.store)

        XCTAssertEqual(relay.registerCalls, 1)
        XCTAssertEqual(relay.reportedTransactions.count, 1)
        XCTAssertTrue(outcome.canPush)
    }

    func testARenewalNeverRegistersTheDevice() async {
        relay.identity = nil

        let outcome = await makeSync().report(.transactionUpdate)

        XCTAssertEqual(outcome, .skipped)
        XCTAssertEqual(relay.registerCalls, 0)
        XCTAssertTrue(relay.reportedTransactions.isEmpty)
        XCTAssertFalse(pending.isPending)
    }

    func testFailedRegistrationIsRetriedOnTheNextLaunch() async {
        relay.identity = nil
        relay.registerError = .offline

        let outcome = await makeSync().report(.store)

        XCTAssertEqual(outcome, .failed(.offline))
        XCTAssertTrue(pending.isPending)
        XCTAssertEqual(analytics.actions(of: .entitlementReportFailed).count, 1)
    }

    /// 502: the App Store is unavailable to the relay. Logged, tracked with
    /// its category only, retried next launch; never surfaced.
    func testAppStoreUnavailableIsRetriedOnTheNextLaunch() async throws {
        relay.reportEntitlementsError = .server(statusCode: 502)

        let outcome = await makeSync().report(.store)

        XCTAssertEqual(outcome, .failed(.server(statusCode: 502)))
        XCTAssertTrue(pending.isPending)
        let event = try XCTUnwrap(analytics.actions(of: .entitlementReportFailed).first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.result], .string("failure"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.errorCategory], .string("server"))
        XCTAssertNil(event.parameters[AnalyticsParameterKey.errorCode])
    }

    func testARejectedTransactionIsNotRetriedForever() async {
        relay.reportEntitlementsError = .rejected(statusCode: 422)

        let outcome = await makeSync().report(.store)

        XCTAssertEqual(outcome, .failed(.rejected(statusCode: 422)))
        XCTAssertFalse(pending.isPending)
    }

    func testDisabledSyncSendsNothing() async {
        let relay = relay!
        let sync = PushEntitlementSync(relay: { relay }, transactions: transactions,
                                       entitlement: FakePushSubscriptionPurchasing(), pending: pending, analytics: analytics,
                                       isEnabled: false)

        let outcome = await sync.report(.store)

        XCTAssertEqual(outcome, .skipped)
        XCTAssertTrue(relay.reportedTransactions.isEmpty)
    }

    func testAReportDuringAnotherIsSentAfterIt() async {
        let sync = makeSync()

        async let first = sync.report(.store)
        async let second = sync.report(.transactionUpdate)
        _ = await (first, second)

        XCTAssertEqual(relay.reportedTransactions.count, 2)
    }

    // MARK: - Registration (plan §3.2)

    func testEveryRegistrationReportsWithoutUserAction() async {
        let sync = makeSync()
        sync.start(center: center)
        try? await Task.sleep(for: .milliseconds(50))
        let before = relay.reportedTransactions.count

        center.post(name: .pushRelayDeviceRegistered, object: nil)
        await waitForReports(before + 1)

        XCTAssertEqual(relay.reportedTransactions.count, before + 1)
    }

    func testTheSyncsOwnRegistrationIsReportedOnce() async {
        relay.identity = nil
        relay.onRegister = { [center] in center?.post(name: .pushRelayDeviceRegistered, object: nil) }
        pending.isPending = false
        let sync = makeSync(subscribed: false)
        sync.start(center: center)

        await sync.report(.store)
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(relay.reportedTransactions.count, 1)
    }

    // MARK: - Launch

    func testLaunchSendsTheReportThatFailedBefore() async {
        pending.isPending = true

        await makeSync().reconcileOnLaunch()

        XCTAssertEqual(relay.reportedTransactions.count, 1)
        XCTAssertFalse(pending.isPending)
    }

    func testLaunchReportsASubscriptionThePushServiceDoesNotKnow() async {
        relay.status = .fixture(canPush: false)

        await makeSync().reconcileOnLaunch()

        XCTAssertEqual(relay.reportedTransactions.count, 1)
    }

    func testLaunchSendsNothingWhenThePushServiceAlreadyDelivers() async {
        relay.status = .fixture(canPush: true)

        await makeSync().reconcileOnLaunch()

        XCTAssertTrue(relay.reportedTransactions.isEmpty)
    }

    func testLaunchSendsNothingWithoutASubscription() async {
        relay.status = .fixture(canPush: false)

        await makeSync(subscribed: false).reconcileOnLaunch()

        XCTAssertTrue(relay.reportedTransactions.isEmpty)
    }

    // MARK: - Reporter (paywall)

    func testThePaywallReporterReportsInTheBackground() async {
        let sync = MockPushEntitlementSync()
        let reporter = RelayPushEntitlementReporter(sync: { sync })

        await reporter.report(FakePushSubscriptionPurchasing.redeemedCodeEntitlement())
        for _ in 0..<20 where sync.triggers.isEmpty { await Task.yield() }

        XCTAssertEqual(sync.triggers, [.store])
    }

    // MARK: - Owner token (A1)

    func testTheOwnerTokenIsTheRegisteredOwnerId() async {
        let ownerId = "7d3f0c2e-5b1a-4c8e-9f60-2a4b6c8d0e1f"
        relay.identity = PushRelayIdentity(ownerId: ownerId, deviceId: "device-1", deviceSecret: "secret-abc", environment: .sandbox)
        let relay = relay!

        let token = await RelayPushPurchaseOwner(relay: { relay }).appAccountToken()

        XCTAssertEqual(token, UUID(uuidString: ownerId))
    }

    func testTheOwnerTokenRegistersTheDeviceFirst() async {
        relay.identity = nil
        let relay = relay!

        _ = await RelayPushPurchaseOwner(relay: { relay }).appAccountToken()

        XCTAssertEqual(relay.registerCalls, 1)
    }

    func testAFailedRegistrationLetsThePurchaseGoOnWithoutAToken() async {
        relay.identity = nil
        relay.registerError = .offline
        let relay = relay!

        let token = await RelayPushPurchaseOwner(relay: { relay }).appAccountToken()

        XCTAssertNil(token)
    }

    func testAPurchaseWithoutAnOwnerProviderHasNoOptions() async {
        let options = await StoreKitPushSubscriptionPurchasing().purchaseOptions()

        XCTAssertTrue(options.isEmpty)
    }

    func testAPurchaseCarriesTheOwnerToken() async {
        let token = UUID(uuidString: "7d3f0c2e-5b1a-4c8e-9f60-2a4b6c8d0e1f")!
        let purchasing = StoreKitPushSubscriptionPurchasing(owner: StubPushPurchaseOwner(token: token))

        let options = await purchasing.purchaseOptions()

        XCTAssertEqual(options, [.appAccountToken(token)])
    }

    // MARK: - Transaction updates

    func testOnlyVerifiedPushTransactionsAreHandled() {
        let ids = Set(PushSubscriptionCatalog.productIDs)

        XCTAssertTrue(PushTransactionObserver.shouldHandle(productID: PushSubscriptionCatalog.monthlyProductID, isVerified: true, productIDs: ids))
        XCTAssertFalse(PushTransactionObserver.shouldHandle(productID: PushSubscriptionCatalog.monthlyProductID, isVerified: false, productIDs: ids))
        XCTAssertFalse(PushTransactionObserver.shouldHandle(productID: "com.example.app.tip", isVerified: true, productIDs: ids))
    }

    // MARK: - Reportable transactions

    // Regression: a StoreKit testing transaction from Xcode made the push
    // service refuse the whole report (400), so Settings › Push stayed on
    // "Activating your subscription…" forever.
    func testOnlyAppStoreSignedTransactionsAreReportable() {
        XCTAssertTrue(PushEntitlementTransactionFilter.isReportable(.production))
        XCTAssertTrue(PushEntitlementTransactionFilter.isReportable(.sandbox))
        XCTAssertFalse(PushEntitlementTransactionFilter.isReportable(.xcode))
    }

    func testAnXcodeTransactionIsLeftOutOfTheReport() {
        let candidates = [
            PushEntitlementTransactionCandidate(jws: "jws.xcode", environment: .xcode),
            PushEntitlementTransactionCandidate(jws: "jws.sandbox", environment: .sandbox),
            PushEntitlementTransactionCandidate(jws: "jws.production", environment: .production)
        ]

        XCTAssertEqual(PushEntitlementTransactionFilter.reportableJWS(of: candidates), ["jws.sandbox", "jws.production"])
    }

    func testOnlyXcodeTransactionsReportNothing() {
        let candidates = [PushEntitlementTransactionCandidate(jws: "jws.xcode", environment: .xcode)]

        XCTAssertEqual(PushEntitlementTransactionFilter.reportableJWS(of: candidates), [])
    }

    func testTheReportableLimitCountsOnlyReportableTransactions() {
        let candidates = [PushEntitlementTransactionCandidate(jws: "jws.xcode", environment: .xcode)]
            + (1...3).map { PushEntitlementTransactionCandidate(jws: "jws.\($0)", environment: .sandbox) }

        XCTAssertEqual(PushEntitlementTransactionFilter.reportableJWS(of: candidates, limit: 2), ["jws.1", "jws.2"])
    }

    func testTheDefaultLimitIsTheReportMaximum() {
        let candidates = (1...(PushRelayEntitlementReport.maxTransactions + 2))
            .map { PushEntitlementTransactionCandidate(jws: "jws.\($0)", environment: .production) }

        XCTAssertEqual(PushEntitlementTransactionFilter.reportableJWS(of: candidates).count,
                       PushRelayEntitlementReport.maxTransactions)
    }

    // MARK: - Settings › Push (A3)

    private func makeResolver(subscribed: Bool, sync: MockPushEntitlementSync = MockPushEntitlementSync(),
                              prompts: InMemoryPushLapsePromptStore = InMemoryPushLapsePromptStore(),
                              webhooks: MockPushWebhooksRemover = MockPushWebhooksRemover()) -> PushAccessResolver {
        PushAccessResolver(
            entitlement: FakePushSubscriptionPurchasing(entitlement: subscribed ? FakePushSubscriptionPurchasing.redeemedCodeEntitlement() : nil),
            sync: sync, lapsePrompts: prompts, webhooks: webhooks, gate: StubPushFeatureGate(isSubscribed: subscribed))
    }

    func testCanPushIsReady() async {
        let status = await makeResolver(subscribed: false).status(for: .fixture(canPush: true))

        XCTAssertEqual(status, .ready)
    }

    func testNoSubscriptionShowsThePaywallNotTheAllowlist() async {
        let status = await makeResolver(subscribed: false).status(for: .fixture(canPush: false))

        XCTAssertEqual(status, .subscriptionRequired(ownerId: "owner-1"))
    }

    // Regression: with only a StoreKit testing transaction, nothing counts
    // as a subscription, so Settings › Push shows the plans, not
    // "Activating your subscription…", and nothing is reported.
    func testNoReportableSubscriptionIsNeverActivating() async {
        let sync = MockPushEntitlementSync()

        let status = await makeResolver(subscribed: false, sync: sync).status(for: .fixture(canPush: false))

        XCTAssertEqual(status, .subscriptionRequired(ownerId: "owner-1"))
        XCTAssertNotEqual(status, .activating(isRetrying: false))
        XCTAssertTrue(sync.triggers.isEmpty)
    }

    func testSubscribedButUnknownToThePushServiceIsReportedThenActivating() async {
        let sync = MockPushEntitlementSync()
        sync.outcome = .failed(.server(statusCode: 502))

        let status = await makeResolver(subscribed: true, sync: sync).status(for: .fixture(canPush: false))

        XCTAssertEqual(status, .activating(isRetrying: false))
        XCTAssertEqual(sync.triggers, [.activation])
    }

    func testSubscribedAndLinkedByTheReportIsReady() async {
        let sync = MockPushEntitlementSync()
        sync.outcome = .reported(PushRelayEntitlementReport(ownerId: "owner-1", canPush: true))

        let status = await makeResolver(subscribed: true, sync: sync).status(for: .fixture(canPush: false))

        XCTAssertEqual(status, .ready)
    }

    func testTheLapsePromptShowsOncePerLapse() {
        let prompts = InMemoryPushLapsePromptStore()
        let resolver = makeResolver(subscribed: false, prompts: prompts)
        let lapsed = PushRelayEntitlement(status: "expired", lapsedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let later = PushRelayEntitlement(status: "expired", lapsedAt: Date(timeIntervalSince1970: 1_900_000_000))

        XCTAssertNotNil(resolver.lapsePrompt(for: .fixture(canPush: false, entitlement: lapsed)))
        XCTAssertNil(resolver.lapsePrompt(for: .fixture(canPush: false, entitlement: lapsed)))
        XCTAssertNotNil(resolver.lapsePrompt(for: .fixture(canPush: false, entitlement: later)), "A new lapse asks again")
    }

    func testNoLapsePromptWithoutALapse() {
        let resolver = makeResolver(subscribed: false)

        XCTAssertNil(resolver.lapsePrompt(for: .fixture(canPush: false)))
        XCTAssertNil(resolver.lapsePrompt(for: .fixture(canPush: false, entitlement: PushRelayEntitlement(status: "expired"))))
        XCTAssertNil(resolver.lapsePrompt(for: .fixture(canPush: true, entitlement: PushRelayEntitlement(
            status: "expired", lapsedAt: Date(timeIntervalSince1970: 1_800_000_000)))), "Allowlisted: nothing lapsed for the user")
    }

    func testRemovingTheWebhooksGoesThroughTheRemover() async throws {
        let webhooks = MockPushWebhooksRemover()

        _ = try await makeResolver(subscribed: false, webhooks: webhooks).webhookRemover.removeEveryWebhook(progress: nil)

        XCTAssertEqual(webhooks.calls, 1)
    }

    func testTheLapsePromptStoreRemembersTheLapse() throws {
        let suite = "PushLapsePromptStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PushLapsePromptStore(defaults: defaults)
        let lapsedAt = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertFalse(store.wasShown(for: lapsedAt))
        store.markShown(for: lapsedAt)
        XCTAssertTrue(store.wasShown(for: lapsedAt))
        XCTAssertFalse(store.wasShown(for: lapsedAt.addingTimeInterval(60)))
    }

    // MARK: - Helpers

    private func waitForReports(_ count: Int) async {
        for _ in 0..<200 where relay.reportedTransactions.count < count {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// A scripted owner token.
private struct StubPushPurchaseOwner: PushPurchaseOwnerProviding {
    let token: UUID?
    func appAccountToken() async -> UUID? { token }
}
