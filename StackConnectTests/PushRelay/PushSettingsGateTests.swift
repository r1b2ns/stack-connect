import XCTest
@testable import StackConnect

/// The push settings gate (`HomeCoordinator.openPushDestination`): a screen
/// that configures push opens only with a StackConnect Push subscription;
/// without one only the subscription flow shows, from its first page, and
/// the screen opens once the flow ends subscribed.
@MainActor
final class PushSettingsGateTests: XCTestCase {

    private func makeSUT(subscribed: Bool, gated: Bool = true) -> (HomeCoordinator, StubPushFeatureGate, RouteRecorder) {
        let gate = StubPushFeatureGate(isSubscribed: subscribed, isGated: gated)
        let sut = HomeCoordinator(pushGate: gate)
        let recorder = RouteRecorder()
        sut.routeHandler = { recorder.routes.append($0) }
        return (sut, gate, recorder)
    }

    // MARK: - Gate

    func testSubscribedOpensTheDestinationDirectly() async {
        let (sut, _, recorder) = makeSUT(subscribed: true)

        await sut.openPushDestination(.pushSettings).value

        XCTAssertEqual(recorder.routes, [.pushSettings])
        XCTAssertNil(sut.pushSubscriptionFlow)
        XCTAssertNil(sut.pendingPushDestination)
    }

    func testNotSubscribedPresentsTheFlowAndDoesNotOpenTheDestination() async {
        let (sut, gate, recorder) = makeSUT(subscribed: false)

        await sut.openPushDestination(.pushSettings).value

        XCTAssertTrue(recorder.routes.isEmpty, "The destination is never shown before subscribing")
        XCTAssertEqual(sut.pendingPushDestination, .pushSettings)
        XCTAssertEqual(sut.pushSubscriptionFlow?.context.origin, .pushSettings)
        XCTAssertEqual(sut.pushSubscriptionFlow?.context.profile, .other)
        XCTAssertEqual(gate.contextOrigins, [.pushSettings])
    }

    /// Regression (device test): the flow opened on the paywall; it must
    /// start on its first page so every step is seen.
    func testFlowStartsOnTheFirstPageNotThePaywall() async {
        let (sut, _, _) = makeSUT(subscribed: false)

        await sut.openPushDestination(.pushSettings).value

        XCTAssertEqual(sut.pushSubscriptionFlow?.startStep, .live)
        XCTAssertNotEqual(sut.pushSubscriptionFlow?.startStep, .paywall)
        XCTAssertEqual(PushOnboardingStep.first, .live)
    }

    func testFlowEndingSubscribedOpensTheDestination() async {
        let (sut, _, recorder) = makeSUT(subscribed: false)
        await sut.openPushDestination(.pushSettingsGitHub).value

        sut.pushSubscriptionFlowDidFinish(.subscribed)

        XCTAssertEqual(recorder.routes, [.pushSettingsGitHub])
        XCTAssertNil(sut.pushSubscriptionFlow)
        XCTAssertNil(sut.pendingPushDestination)
    }

    func testFlowDeclinedOrClosedOpensNothing() async {
        for result in [PushOnboardingResult.declined, .skipped] {
            let (sut, _, recorder) = makeSUT(subscribed: false)
            await sut.openPushDestination(.pushSettings).value

            sut.pushSubscriptionFlowDidFinish(result)

            XCTAssertTrue(recorder.routes.isEmpty, result.rawValue)
            XCTAssertNil(sut.pushSubscriptionFlow, result.rawValue)
            XCTAssertNil(sut.pendingPushDestination, result.rawValue)
        }
    }

    /// Declined, then tried again: the flow shows again (from step 1).
    func testTryingAgainAfterDecliningShowsTheFlowAgain() async {
        let (sut, _, recorder) = makeSUT(subscribed: false)
        await sut.openPushDestination(.pushSettings).value
        let first = sut.pushSubscriptionFlow?.id
        sut.pushSubscriptionFlowDidFinish(.declined)

        await sut.openPushDestination(.pushSettings).value

        XCTAssertNotNil(sut.pushSubscriptionFlow)
        XCTAssertNotEqual(sut.pushSubscriptionFlow?.id, first)
        XCTAssertEqual(sut.pushSubscriptionFlow?.startStep, .live)
        XCTAssertTrue(recorder.routes.isEmpty)
    }

    /// A second tap while the flow shows changes nothing.
    func testSecondTapWhileTheFlowShowsIsIgnored() async {
        let (sut, gate, _) = makeSUT(subscribed: false)
        await sut.openPushDestination(.pushSettings).value
        let request = sut.pushSubscriptionFlow

        await sut.openPushDestination(.pushSettingsGitLab).value

        XCTAssertEqual(sut.pushSubscriptionFlow, request)
        XCTAssertEqual(sut.pendingPushDestination, .pushSettings)
        XCTAssertEqual(gate.subscriptionReads, 1)
    }

    /// iOS before 17.2: the push pages are never offered (as in the
    /// onboarding), so the destination opens as before.
    func testNotGatedOpensTheDestinationWithoutReadingTheSubscription() async {
        let (sut, gate, recorder) = makeSUT(subscribed: false, gated: false)

        await sut.openPushDestination(.pushSettings).value

        XCTAssertEqual(recorder.routes, [.pushSettings])
        XCTAssertNil(sut.pushSubscriptionFlow)
        XCTAssertEqual(gate.subscriptionReads, 0)
    }

    /// Without a route handler (a plain stack), the subscribed destination
    /// lands on `path`.
    func testFlowEndingSubscribedPushesOnThePath() async {
        let gate = StubPushFeatureGate(isSubscribed: false)
        let sut = HomeCoordinator(pushGate: gate)
        await sut.navigateToPushSettings().value
        XCTAssertTrue(sut.path.isEmpty)

        sut.pushSubscriptionFlowDidFinish(.subscribed)

        XCTAssertEqual(sut.path.count, 1)
    }

    // MARK: - Entry points

    /// Every entry point to a push settings screen goes through the gate:
    /// without a subscription none of them opens its screen, each presents
    /// the flow with its destination pending.
    func testEveryEntryPointGoesThroughTheGate() async {
        let entries: [(String, (HomeCoordinator) -> Task<Void, Never>?, HomeRoute)] = [
            ("Settings › Push", { $0.navigateToPushSettings() }, .pushSettings),
            ("Push › GitHub", { $0.navigateToPushSettingsGitHub() }, .pushSettingsGitHub),
            ("Push › GitLab", { $0.navigateToPushSettingsGitLab() }, .pushSettingsGitLab),
            ("Push › Azure DevOps", { $0.navigateToPushSettingsAzureDevOps() }, .pushSettingsAzureDevOps),
            ("Push › App Store Connect", { $0.navigateToPushSettingsAppStoreConnect() }, .pushSettingsAppStoreConnect),
            ("Push › Google Play", { $0.navigateToPushSettingsGooglePlay() }, .pushSettingsGooglePlay),
            ("Account › Push Notifications (GitHub)", { $0.navigateToPushSettings(for: Self.account(.github, id: "gh")) },
             .accountPushSettings(.codeHost(.github), accountId: "gh")),
            ("Account › Push Notifications / Revenue gate (App Store Connect)",
             { $0.navigateToPushSettings(for: Self.account(.apple, id: "asc")) },
             .accountPushSettings(.appStoreConnect, accountId: "asc")),
            ("Account › Push Notifications / Revenue gate (Google Play)",
             { $0.navigateToPushSettings(for: Self.account(.googlePlay, id: "play")) },
             .accountPushSettings(.googlePlay, accountId: "play"))
        ]
        for (name, open, route) in entries {
            let (sut, gate, recorder) = makeSUT(subscribed: false)

            await open(sut)?.value

            XCTAssertTrue(recorder.routes.isEmpty, name)
            XCTAssertEqual(sut.pendingPushDestination, route, name)
            XCTAssertEqual(sut.pushSubscriptionFlow?.startStep, .live, name)
            XCTAssertEqual(gate.subscriptionReads, 1, name)

            sut.pushSubscriptionFlowDidFinish(.subscribed)
            XCTAssertEqual(recorder.routes, [route], name)
        }
    }

    /// iPad: the content column's gate presents on its own coordinator and,
    /// once subscribed, Settings › Push opens in the detail column.
    func testSplitViewContentColumnOpensInTheDetailOnceSubscribed() async {
        let gate = StubPushFeatureGate(isSubscribed: false)
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker(), pushGate: gate)
        sut.select(.settings, origin: .sidebar)

        await sut.contentCoordinator.navigateToPushSettings().value
        XCTAssertNil(sut.detailRoute)
        XCTAssertNotNil(sut.contentCoordinator.pushSubscriptionFlow)

        sut.contentCoordinator.pushSubscriptionFlowDidFinish(.subscribed)
        XCTAssertEqual(sut.detailRoute, .pushSettings)
    }

    private static func account(_ provider: ProviderType, id: String) -> AccountModel {
        AccountModel(id: id, name: "Account", providerType: provider)
    }
}

@MainActor
private final class RouteRecorder {
    var routes: [HomeRoute] = []
}
