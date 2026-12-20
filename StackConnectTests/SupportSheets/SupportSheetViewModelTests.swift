import XCTest
import StackProtocols
@testable import StackConnect

/// The support sheet's two steps: Continue (step 1's only button), Not Now on
/// step 2 only, step 2's primary (retire, route, close) for every kind, and
/// the analytics.
@MainActor
final class SupportSheetViewModelTests: XCTestCase {

    private var router: SpySupportSheetRouter!
    private var prices: StubSupportSheetPrices!
    private var analytics: MockAnalyticsTracker!
    private var notNowCalls = 0
    private var primaryCalls = 0
    private var closeCalls = 0

    override func setUp() async throws {
        try await super.setUp()
        router = SpySupportSheetRouter()
        prices = StubSupportSheetPrices()
        analytics = MockAnalyticsTracker()
        notNowCalls = 0
        primaryCalls = 0
        closeCalls = 0
    }

    override func tearDown() async throws {
        router = nil
        prices = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT(_ kind: SupportSheetKind,
                         context: SupportSheetPresentationContext = .first) -> SupportSheetViewModel {
        SupportSheetViewModel(
            kind: kind, router: router, prices: prices, analytics: analytics, context: context,
            onNotNow: { [unowned self] in notNowCalls += 1 },
            onPrimary: { [unowned self] in primaryCalls += 1 },
            onClose: { [unowned self] in closeCalls += 1 }
        )
    }

    private var screenViews: [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.name == AnalyticsEventName.screenView }
    }

    private var taps: [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.name == AnalyticsEventName.buttonTap }
    }

    private var outcomes: [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.parameters[AnalyticsParameterKey.actionName] == .string(AnalyticsAction.supportSheetOutcome.rawValue)
        }
    }

    // MARK: - Steps

    func testStartsOnStepOneWithContinue() {
        let sut = makeSUT(.openSource)

        XCTAssertEqual(sut.uiState.step, 1)
        XCTAssertFalse(sut.uiState.isLastStep)
        XCTAssertEqual(sut.uiState.primaryTitle, SupportSheetCopy.continueTitle)
        XCTAssertEqual(sut.uiState.content, SupportSheetCopy.content(.openSource, step: 1))
        XCTAssertNil(sut.uiState.secondaryTitle, "No Not Now on step 1")
    }

    func testContinueMovesToStepTwoWithoutRouting() async {
        let sut = makeSUT(.gitHubStar)

        await sut.primaryTapped()

        XCTAssertEqual(sut.uiState.step, 2)
        XCTAssertEqual(sut.uiState.primaryTitle, SupportSheetCopy.primaryTitle(.gitHubStar))
        XCTAssertEqual(sut.uiState.secondaryTitle, SupportSheetCopy.notNow, "Not Now on step 2")
        XCTAssertTrue(router.routes.isEmpty)
        XCTAssertEqual(primaryCalls, 0)
        XCTAssertEqual(closeCalls, 0)
    }

    func testPageDotsCannotSkipStepOne() {
        let sut = makeSUT(.tipJar)

        sut.selectStep(2)
        sut.selectStep(9)

        XCTAssertEqual(sut.uiState.step, 1, "Step 2 is reached through Continue only")
        XCTAssertNil(sut.uiState.secondaryTitle)
    }

    func testPageDotsGoBackToAStepSeenAndForwardAgain() async {
        let sut = makeSUT(.tipJar)
        await sut.primaryTapped()

        sut.selectStep(1)
        XCTAssertEqual(sut.uiState.step, 1)
        XCTAssertNil(sut.uiState.secondaryTitle, "Back on step 1: still no way out but Continue")
        sut.selectStep(9)
        XCTAssertEqual(sut.uiState.step, 2, "Clamped to the last step")
    }

    // MARK: - Not Now

    func testNotNowIsIgnoredOnStepOne() {
        let sut = makeSUT(.appStoreRating)

        sut.notNowTapped()

        XCTAssertEqual(notNowCalls, 0)
        XCTAssertFalse(sut.uiState.isEnding)
        XCTAssertTrue(taps.isEmpty)
    }

    func testNotNowIsIgnoredBackOnStepOne() async {
        let sut = makeSUT(.openSource)
        await sut.primaryTapped()
        sut.selectStep(1)

        sut.notNowTapped()

        XCTAssertEqual(notNowCalls, 0)
        XCTAssertEqual(sut.uiState.step, 1)
    }

    func testNotNowOnStepTwo() async {
        let sut = makeSUT(.pushPlan)
        await sut.primaryTapped()

        sut.notNowTapped()

        XCTAssertEqual(notNowCalls, 1)
        XCTAssertEqual(primaryCalls, 0)
        XCTAssertTrue(router.routes.isEmpty)
        XCTAssertEqual(taps.last, .supportSheetTap(.notNow, kind: .pushPlan, step: 2))
    }

    func testNotNowOnlyOnce() async {
        let sut = makeSUT(.openSource)
        await sut.primaryTapped()

        sut.notNowTapped()
        sut.notNowTapped()

        XCTAssertEqual(notNowCalls, 1)
    }

    // MARK: - Primary

    func testEachKindRoutesItsPrimary() async {
        let expected: [SupportSheetKind: SupportSheetRoute] = [
            .openSource: .openURL(ProjectLinks.contributing),
            .gitHubStar: .openURL(ProjectLinks.repository),
            .appStoreRating: .requestReview,
            .pushPlan: .pushPlans,
            .tipJar: .tipJar
        ]
        for kind in SupportSheetKind.allCases {
            router = SpySupportSheetRouter()
            let sut = makeSUT(kind)
            await sut.primaryTapped()
            await sut.primaryTapped()
            XCTAssertEqual(router.routes, [expected[kind]], "\(kind)")
        }
    }

    func testAnImmediateRouteRetiresAndCloses() async {
        let sut = makeSUT(.gitHubStar)
        await sut.primaryTapped()

        await sut.primaryTapped()

        XCTAssertEqual(primaryCalls, 1)
        XCTAssertEqual(closeCalls, 1)
        XCTAssertEqual(notNowCalls, 0)
        XCTAssertEqual(taps.last, .supportSheetTap(.supportSheetPrimary, kind: .gitHubStar, step: 2))
    }

    func testAPresentedFlowRetiresOnTapAndClosesWhenItEnds() async {
        router.outcome = .presented
        let sut = makeSUT(.tipJar)
        await sut.primaryTapped()

        await sut.primaryTapped()

        XCTAssertEqual(primaryCalls, 1, "Retired on the tap")
        XCTAssertEqual(closeCalls, 0, "The tip jar is over the sheet")
        XCTAssertTrue(outcomes.isEmpty, "Not ended yet")

        router.flowResult = .tipped
        sut.presentedFlowDidEnd()
        sut.presentedFlowDidEnd()

        XCTAssertEqual(closeCalls, 1)
        XCTAssertEqual(outcomes, [.supportSheetOutcome(kind: .tipJar, outcome: .tipped)], "Once")
    }

    func testTheRetiredKindIgnoresFurtherTaps() async {
        let sut = makeSUT(.openSource)
        await sut.primaryTapped()
        await sut.primaryTapped()

        await sut.primaryTapped()
        sut.notNowTapped()

        XCTAssertEqual(router.routes.count, 1)
        XCTAssertEqual(primaryCalls, 1)
        XCTAssertEqual(notNowCalls, 0)
    }

    func testAFlowEndingBeforeAnyTapClosesNothing() {
        let sut = makeSUT(.pushPlan)
        router.flowResult = .declined

        sut.presentedFlowDidEnd()

        XCTAssertEqual(closeCalls, 0)
        XCTAssertTrue(outcomes.isEmpty)
    }

    // MARK: - Analytics

    func testThePresentationIsReportedOnceWithItsCounters() async {
        let context = SupportSheetPresentationContext(kindShownCount: 2, shownCount: 4, launchCount: 17)
        let sut = makeSUT(.openSource, context: context)

        await sut.onAppear()
        await sut.onAppear()

        XCTAssertEqual(screenViews, [.supportSheetShown(kind: .openSource, context: context)])
        XCTAssertEqual(screenViews.first?.parameters, [
            "screen_name": .string("support_sheet"),
            "kind": .string("openSource"),
            "step": .int(1),
            "times_shown": .int(2),
            "shown_count": .int(4),
            "launch_count": .int(17)
        ])
    }

    func testEachStepIsReportedOnceWithKindAndStep() async {
        let sut = makeSUT(.openSource)

        await sut.onAppear()
        await sut.primaryTapped()
        // Back to step 1 and forward again with the dots: seen already.
        sut.selectStep(1)
        sut.selectStep(2)

        XCTAssertEqual(screenViews, [
            .supportSheetShown(kind: .openSource, context: .first),
            .supportSheetStep(kind: .openSource, step: 2)
        ])
        XCTAssertEqual(taps, [.supportSheetTap(.continue, kind: .openSource, step: 1)])
    }

    func testTheFullFunnelOfAnImmediateRoute() async {
        router.outcome = .completed(.reviewRequested)
        let sut = makeSUT(.appStoreRating)

        await sut.onAppear()
        await sut.primaryTapped()
        await sut.primaryTapped()

        XCTAssertEqual(analytics.trackedEvents, [
            .supportSheetShown(kind: .appStoreRating, context: .first),
            .supportSheetTap(.continue, kind: .appStoreRating, step: 1),
            .supportSheetStep(kind: .appStoreRating, step: 2),
            .supportSheetTap(.supportSheetPrimary, kind: .appStoreRating, step: 2),
            .supportSheetOutcome(kind: .appStoreRating, outcome: .reviewRequested)
        ])
    }

    func testNotNowIsReportedOnStepTwoWithoutAnOutcome() async {
        let sut = makeSUT(.gitHubStar)
        await sut.onAppear()
        await sut.primaryTapped()

        sut.notNowTapped()

        XCTAssertEqual(taps.last, .supportSheetTap(.notNow, kind: .gitHubStar, step: 2))
        XCTAssertTrue(outcomes.isEmpty)
    }

    func testEachRouteResultIsReported() async {
        let cases: [(SupportSheetKind, SupportSheetRouteOutcome, SupportSheetRouteResult?, SupportSheetRouteResult)] = [
            (.openSource, .completed(.linkOpened), nil, .linkOpened),
            (.gitHubStar, .completed(.linkOpened), nil, .linkOpened),
            (.appStoreRating, .completed(.reviewRequested), nil, .reviewRequested),
            (.pushPlan, .presented, .subscribed, .subscribed),
            (.pushPlan, .presented, .declined, .declined),
            (.tipJar, .presented, .noTip, .noTip)
        ]
        for (kind, outcome, flowResult, expected) in cases {
            analytics = MockAnalyticsTracker()
            router = SpySupportSheetRouter()
            router.outcome = outcome
            router.flowResult = flowResult
            let sut = makeSUT(kind)
            await sut.primaryTapped()
            await sut.primaryTapped()
            sut.presentedFlowDidEnd()

            XCTAssertEqual(outcomes, [.supportSheetOutcome(kind: kind, outcome: expected)], "\(kind) \(expected)")
            XCTAssertEqual(outcomes.first?.parameters, [
                "action_name": .string("support_sheet_outcome"),
                "screen_name": .string("support_sheet"),
                "kind": .string(kind.rawValue),
                "outcome": .string(expected.rawValue)
            ])
        }
    }

    func testAForcedPresentationTagsEveryEvent() async {
        router.outcome = .completed(.linkOpened)
        let sut = makeSUT(.gitHubStar, context: SupportSheetPresentationContext(kindShownCount: 1, shownCount: 1,
                                                                               launchCount: 3, isForced: true))

        await sut.onAppear()
        await sut.primaryTapped()
        await sut.primaryTapped()

        XCTAssertEqual(analytics.trackedEvents.count, 5)
        XCTAssertTrue(analytics.trackedEvents.allSatisfy { $0.parameters[AnalyticsParameterKey.forced] == .bool(true) })
    }

    func testARealPresentationIsNotTagged() async {
        let sut = makeSUT(.gitHubStar)

        await sut.onAppear()
        await sut.primaryTapped()

        XCTAssertFalse(analytics.trackedEvents.isEmpty)
        XCTAssertTrue(analytics.trackedEvents.allSatisfy { $0.parameters[AnalyticsParameterKey.forced] == nil })
    }

    func testNothingIsSentWhileAnalyticsIsOff() async {
        analytics = MockAnalyticsTracker(isEnabled: false)
        let sut = makeSUT(.openSource)

        await sut.onAppear()
        await sut.primaryTapped()
        await sut.primaryTapped()

        XCTAssertTrue(analytics.trackedEvents.isEmpty)
    }

    func testTheEventsCarryTheirParameters() {
        let event = AnalyticsEvent.supportSheetTap(.supportSheetPrimary, kind: .tipJar, step: 2)

        XCTAssertEqual(event.name, AnalyticsEventName.buttonTap)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.buttonName], .string("support_sheet_primary"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.screenName], .string("support_sheet"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.kind], .string("tipJar"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.step], .int(2))

        let screen = AnalyticsEvent.supportSheetStep(kind: .pushPlan, step: 1)
        XCTAssertEqual(screen.name, AnalyticsEventName.screenView)
        XCTAssertEqual(screen.parameters[AnalyticsParameterKey.kind], .string("pushPlan"))
        XCTAssertEqual(screen.parameters[AnalyticsParameterKey.step], .int(1))
    }

    // MARK: - Prices

    func testPushPlanLoadsOnlyThePlanPrices() async {
        prices.push = [.monthly: "US$ 0.99", .yearly: "US$ 9.99"]
        let sut = makeSUT(.pushPlan)

        await sut.onAppear()

        XCTAssertEqual(sut.uiState.pushPlanPrices[.yearly], "US$ 9.99")
        XCTAssertEqual(prices.pushReads, 1)
        XCTAssertEqual(prices.tipReads, 0)
    }

    func testTipJarLoadsTheTipPrices() async {
        prices.tips = [.coffee: "$0.99"]
        let sut = makeSUT(.tipJar)

        await sut.onAppear()

        XCTAssertEqual(sut.uiState.tipPrices, [.coffee: "$0.99"])
        XCTAssertEqual(prices.pushReads, 0)
    }

    func testFreeKindsLoadNoPrices() async {
        for kind in [SupportSheetKind.openSource, .gitHubStar, .appStoreRating] {
            await makeSUT(kind).onAppear()
        }

        XCTAssertEqual(prices.pushReads + prices.tipReads, 0)
    }

    func testUnavailablePricesKeepTheTilesWithoutPrices() async {
        let sut = makeSUT(.pushPlan)

        await sut.onAppear()

        XCTAssertTrue(sut.uiState.pushPlanPrices.isEmpty)
    }
}

// MARK: - Doubles

@MainActor
final class SpySupportSheetRouter: SupportSheetRouting {
    var outcome: SupportSheetRouteOutcome = .completed(.linkOpened)
    var flowResult: SupportSheetRouteResult?
    private(set) var routes: [SupportSheetRoute] = []

    var presentedFlowResult: SupportSheetRouteResult? { flowResult }

    func open(_ route: SupportSheetRoute) async -> SupportSheetRouteOutcome {
        routes.append(route)
        return outcome
    }
}

@MainActor
final class StubSupportSheetPrices: SupportSheetPriceLoading {
    var push: [PushSubscriptionPlan: String] = [:]
    var tips: [TipJarCatalog.Tip: String] = [:]
    private(set) var pushReads = 0
    private(set) var tipReads = 0

    func pushPlanPrices() async -> [PushSubscriptionPlan: String] {
        pushReads += 1
        return push
    }

    func tipPrices() async -> [TipJarCatalog.Tip: String] {
        tipReads += 1
        return tips
    }
}
