import XCTest
@testable import StackConnect

/// Where the support sheet's primaries go, the `.supportSheet` Push origin,
/// the DEBUG force argument and the forced scheduler.
@MainActor
final class SupportSheetCoordinatorTests: XCTestCase {

    private var openedURLs: [URL] = []
    private var gate: StubPushFeatureGate!

    override func setUp() async throws {
        try await super.setUp()
        openedURLs = []
        gate = StubPushFeatureGate(isSubscribed: false)
    }

    override func tearDown() async throws {
        gate = nil
        try await super.tearDown()
    }

    private func makeSUT() -> SupportSheetCoordinator {
        SupportSheetCoordinator(openURL: { [unowned self] in openedURLs.append($0) }, pushGate: gate)
    }

    // MARK: - Routes

    func testThePrimaryRouteOfEachKind() {
        XCTAssertEqual(SupportSheetRoute.primary(of: .openSource), .openURL(ProjectLinks.contributing))
        XCTAssertEqual(SupportSheetRoute.primary(of: .gitHubStar), .openURL(ProjectLinks.repository))
        XCTAssertEqual(SupportSheetRoute.primary(of: .appStoreRating), .requestReview)
        XCTAssertEqual(SupportSheetRoute.primary(of: .pushPlan), .pushPlans)
        XCTAssertEqual(SupportSheetRoute.primary(of: .tipJar), .tipJar)
    }

    func testTheContributingGuideIsTheRepositoryFile() {
        XCTAssertEqual(ProjectLinks.contributing.absoluteString,
                       ProjectLinks.repository.absoluteString + "/blob/master/CONTRIBUTING.md")
    }

    func testALinkOpensAndCompletes() async {
        let sut = makeSUT()

        let outcome = await sut.open(.openURL(ProjectLinks.repository))

        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(openedURLs, [ProjectLinks.repository])
        XCTAssertNil(sut.presentation)
    }

    func testTheReviewRequestCompletes() async {
        let sut = makeSUT()
        var requests = 0
        sut.requestReview = { requests += 1 }

        let outcome = await sut.open(.requestReview)

        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(openedURLs.isEmpty)
    }

    func testThePushPlansArePresentedWithTheSupportSheetOrigin() async {
        let sut = makeSUT()

        let outcome = await sut.open(.pushPlans)

        XCTAssertEqual(outcome, .presented)
        XCTAssertEqual(gate.contextOrigins, [.supportSheet])
        guard case .pushPlans(let request) = sut.presentation else { return XCTFail("No Push flow") }
        XCTAssertEqual(request.context.origin, .supportSheet)
        XCTAssertEqual(request.startStep, .first)
    }

    func testTheTipJarIsPresentedAndDismissed() async {
        let sut = makeSUT()

        let outcome = await sut.open(.tipJar)

        XCTAssertEqual(outcome, .presented)
        XCTAssertEqual(sut.presentation, .tipJar)

        sut.dismissPresentation()

        XCTAssertNil(sut.presentation)
    }

    // MARK: - Push origin

    func testTheSupportSheetOrigin() {
        XCTAssertEqual(PushOnboardingOrigin.supportSheet.rawValue, "support_sheet")
        XCTAssertTrue(PushOnboardingOrigin.supportSheet.canClose, "Close on every page")
        XCTAssertEqual(PushOnboardingOrigin(rawValue: "support_sheet"), .supportSheet)
    }

    // MARK: - Force argument

    func testTheForceArgumentNamesAKind() {
        for kind in SupportSheetKind.allCases {
            XCTAssertEqual(SupportSheetForce.forcedKind(arguments: ["app", "-SupportSheetForce", kind.rawValue]), kind)
        }
    }

    func testTheForceArgumentIgnoresUnknownOrMissingValues() {
        XCTAssertNil(SupportSheetForce.forcedKind(arguments: ["app"]))
        XCTAssertNil(SupportSheetForce.forcedKind(arguments: ["app", "-SupportSheetForce"]))
        XCTAssertNil(SupportSheetForce.forcedKind(arguments: ["app", "-SupportSheetForce", "YES"]))
        XCTAssertNil(SupportSheetForce.forcedKind(arguments: ["app", "-SupportSheetForce", "TipJar"]), "Case sensitive raw values")
    }

    func testTheLastForceArgumentWins() {
        XCTAssertEqual(SupportSheetForce.forcedKind(arguments: [
            "app", "-SupportSheetForce", "openSource", "-SupportSheetForce", "tipJar"
        ]), .tipJar)
    }

    // MARK: - Forced scheduler

    private func makeForcedScheduler(_ kind: SupportSheetKind, store: InMemorySupportSheetStore) -> SupportSheetScheduler {
        // Everything closed: flag OFF, fake data process, first launch, kind ineligible.
        SupportSheetScheduler(store: store, launchCounter: StubLaunchCounter(launchCount: 1, hasRegisteredLaunch: false),
                              featureFlags: .testing([.supportSheets: false]), isEnabledForProcess: false,
                              eligibility: StubSupportSheetEligibility(ineligible: Set(SupportSheetKind.allCases)),
                              forcedKind: kind)
    }

    func testAForcedKindIgnoresTheGateOncePerRunAndRecordsNothing() async {
        let store = InMemorySupportSheetStore()
        let sut = makeForcedScheduler(.pushPlan, store: store)

        sut.recordFirstSeenIfNeeded()
        let first = await sut.nextKind()
        XCTAssertEqual(first, .pushPlan)
        sut.didPresent(.pushPlan)
        sut.notNow(.pushPlan)
        sut.primaryTapped(.pushPlan)
        let second = await sut.nextKind()

        XCTAssertNil(second, "Once per run")
        XCTAssertEqual(store.saves, 0, "The real preferences stay untouched")
    }

    func testTheProviderPresentsAForcedKind() async {
        let store = InMemorySupportSheetStore()
        let views = SpySupportSheetViewBuilder()
        let provider = SupportSheetLaunchNotice(scheduler: makeForcedScheduler(.gitHubStar, store: store), viewBuilder: views)
        let scene = LaunchNoticeTestScene()
        let center = scene.makeCenter()
        center.register(provider)
        center.sceneDidBecomeActive()
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()

        guard let notice = center.current else { return XCTFail("No sheet") }
        _ = center.view(for: notice)

        XCTAssertEqual(views.kinds, [.gitHubStar])
        views.primary?()
        views.close?()
        await center.waitUntilIdle()
        XCTAssertNil(center.current)
        XCTAssertEqual(store.saves, 0)
        withExtendedLifetime(scene) {}
    }
}
