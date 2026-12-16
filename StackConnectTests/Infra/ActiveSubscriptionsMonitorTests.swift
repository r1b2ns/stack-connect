import Combine
import XCTest
@testable import StackConnect

/// "Any active subscription": the union of every subscription group, cached
/// for the tip prompts.
@MainActor
final class ActiveSubscriptionsMonitorTests: XCTestCase {

    func testUnknownUntilTheFirstRead() {
        let sut = ActiveSubscriptionsMonitor(readers: [StubActiveSubscriptionReader(groupName: "push", isActive: true)])
        XCTAssertEqual(sut.supporterState, .unknown)
    }

    func testAnActiveGroupMakesASupporter() async {
        let sut = ActiveSubscriptionsMonitor(readers: [
            StubActiveSubscriptionReader(groupName: "push", isActive: false),
            StubActiveSubscriptionReader(groupName: "ai", isActive: true)
        ])

        await sut.refreshSupporterState()

        XCTAssertEqual(sut.supporterState, .supporter)
    }

    func testNoActiveGroupIsNotASupporter() async {
        let sut = ActiveSubscriptionsMonitor(readers: [
            StubActiveSubscriptionReader(groupName: "push", isActive: false),
            StubActiveSubscriptionReader(groupName: "ai", isActive: false)
        ])

        await sut.refreshSupporterState()

        XCTAssertEqual(sut.supporterState, .notSupporter)
    }

    func testNoGroupAtAllIsNotASupporter() async {
        let sut = ActiveSubscriptionsMonitor(readers: [])

        await sut.refreshSupporterState()

        XCTAssertEqual(sut.supporterState, .notSupporter)
    }

    func testDisabledMonitorNeverReadsAndStaysUnknown() async {
        let sut = ActiveSubscriptionsMonitor(readers: [StubActiveSubscriptionReader(groupName: "push", isActive: true)],
                                             isEnabled: false)

        await sut.refreshSupporterState()

        XCTAssertEqual(sut.supporterState, .unknown)
    }

    func testPublisherFollowsAnEndingSubscription() async {
        let reader = MutableSubscriptionReader(isActive: true)
        let sut = ActiveSubscriptionsMonitor(readers: [reader])
        var received: [SupporterState] = []
        let cancellable = sut.supporterStatePublisher.sink { received.append($0) }

        await sut.refreshSupporterState()
        reader.isActive = false
        await sut.refreshSupporterState()
        await sut.refreshSupporterState()

        XCTAssertEqual(received, [.unknown, .supporter, .notSupporter])
        cancellable.cancel()
    }

    func testPushReaderFollowsTheEntitlement() async {
        let subscribed = PushActiveSubscriptionReader(entitlement: FakePushSubscriptionPurchasing(
            entitlement: FakePushSubscriptionPurchasing.redeemedCodeEntitlement()))
        let none = PushActiveSubscriptionReader(entitlement: FakePushSubscriptionPurchasing(entitlement: nil))

        let subscribedResult = await subscribed.hasActiveSubscription()
        let noneResult = await none.hasActiveSubscription()

        XCTAssertTrue(subscribedResult)
        XCTAssertFalse(noneResult)
    }

    func testUnion() {
        XCTAssertEqual(ActiveSubscriptionsMonitor.state(of: []), .notSupporter)
        XCTAssertEqual(ActiveSubscriptionsMonitor.state(of: [false, false]), .notSupporter)
        XCTAssertEqual(ActiveSubscriptionsMonitor.state(of: [false, true]), .supporter)
    }

    func testFakeDataModeSubscribedSwitchMakesASupporter() async {
        let subscribed = FakePushOnboardingScenario(arguments: ["app", "-StackFakePushSubscribed", "YES"])
        let notSubscribed = FakePushOnboardingScenario(arguments: ["app"])
        let supporter = ActiveSubscriptionsMonitor(readers: subscribed.supporterReaders())
        let nonSupporter = ActiveSubscriptionsMonitor(readers: notSubscribed.supporterReaders())

        await supporter.refreshSupporterState()
        await nonSupporter.refreshSupporterState()

        XCTAssertEqual(supporter.supporterState, .supporter)
        XCTAssertEqual(nonSupporter.supporterState, .notSupporter)
    }
}

/// A group whose subscription can end between reads.
private final class MutableSubscriptionReader: ActiveSubscriptionReading, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool
    let groupName = "push"

    init(isActive: Bool) { stored = isActive }

    var isActive: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func hasActiveSubscription() async -> Bool { isActive }
}
