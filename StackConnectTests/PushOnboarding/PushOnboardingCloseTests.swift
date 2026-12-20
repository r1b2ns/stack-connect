import XCTest
import StackProtocols
@testable import StackConnect

/// Close at the top of the push pages outside the onboarding (the push
/// settings gate, the prompt after an update): leaves at any page; the
/// onboarding keeps no Close. Every origin starts on the first page.
@MainActor
final class PushOnboardingCloseTests: XCTestCase {

    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT(origin: PushOnboardingOrigin = .pushSettings,
                         purchasing: FakePushSubscriptionPurchasing = FakePushSubscriptionPurchasing()) -> PushOnboardingViewModel {
        PushOnboardingViewModel(
            context: PushOnboardingContext(profile: nil, connected: .both, origin: origin),
            dependencies: PushOnboardingDependencies(purchasing: purchasing, entitlementReporter: RecordingPushEntitlementReporter(),
                                                     permission: FakePushNotificationPermission(),
                                                     analytics: analytics)
        )
    }

    private var closeTaps: [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.buttonTap && $0.parameters[AnalyticsParameterKey.buttonName] == .string(AnalyticsButton.close.rawValue)
        }
    }

    // MARK: - First page

    func testEveryOriginStartsOnTheFirstPageWithoutBack() async {
        for origin in [PushOnboardingOrigin.onboarding, .pushSettings, .update, .supportSheet] {
            let sut = makeSUT(origin: origin)
            await sut.start()

            XCTAssertEqual(sut.uiState.step, .live, origin.rawValue)
            XCTAssertFalse(sut.uiState.canGoBack, "No Back on the first page (\(origin.rawValue))")
        }
    }

    // MARK: - Close

    func testOnboardingHasNoClose() async {
        let sut = makeSUT(origin: .onboarding)
        await sut.start()

        XCTAssertFalse(sut.uiState.showsClose)
        sut.close()

        XCTAssertNil(sut.uiState.result)
        XCTAssertTrue(closeTaps.isEmpty)
    }

    /// Close on any page before subscribing (the permission page
    /// included: it comes before the paywall) ends as declined.
    func testCloseFromAnyPageBeforeSubscribingEndsDeclined() async {
        for origin in [PushOnboardingOrigin.pushSettings, .update, .supportSheet] {
            for pagesForward in 0...4 {
                let sut = makeSUT(origin: origin)
                await sut.start()
                for _ in 0..<pagesForward { await sut.primary() }
                let step = sut.uiState.step
                XCTAssertTrue(sut.uiState.showsClose)
                XCTAssertTrue(sut.uiState.canClose, "\(origin.rawValue) \(step.rawValue)")

                sut.close()

                XCTAssertEqual(sut.uiState.result, .declined, "\(origin.rawValue) \(step.rawValue)")
            }
        }
        XCTAssertEqual(closeTaps.count, 15)
    }

    /// Past the purchase the subscription exists: Close ends subscribed, so
    /// the gate still opens the screen asked for.
    func testCloseAfterSubscribingEndsSubscribed() async {
        let sut = makeSUT()
        await sut.start()
        for _ in 0..<5 { await sut.primary() } // … permission allowed, bought
        XCTAssertEqual(sut.uiState.step, .configure)

        sut.close()

        XCTAssertEqual(sut.uiState.result, .subscribed)
    }

    func testCloseWithAnActiveSubscriptionEndsSubscribed() async {
        let sut = makeSUT(purchasing: FakePushSubscriptionPurchasing(entitlement: FakePushSubscriptionPurchasing.redeemedCodeEntitlement()))
        await sut.start()

        sut.close()

        XCTAssertEqual(sut.uiState.result, .subscribed)
    }

    func testCloseTwiceEndsOnce() async {
        let sut = makeSUT()
        await sut.start()

        sut.close()
        sut.close()

        XCTAssertEqual(sut.uiState.result, .declined)
        XCTAssertEqual(closeTaps.count, 1)
    }

    // MARK: - Analytics

    func testPaywallReportsTheUpdateSource() async {
        let sut = makeSUT(origin: .update)
        await sut.start()
        for _ in 0..<4 { await sut.primary() } // … permission allowed
        XCTAssertEqual(sut.uiState.step, .paywall)

        let screens = analytics.trackedEvents.filter { $0.name == AnalyticsEventName.screenView }
        XCTAssertEqual(screens.last?.parameters[AnalyticsParameterKey.source], .string("update"))
        let permission = screens.first { $0.parameters[AnalyticsParameterKey.screenName] == .string("onboarding_push_permission") }
        XCTAssertEqual(permission?.parameters[AnalyticsParameterKey.source], .string("update"), "The permission page too")
    }
}
