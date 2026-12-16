import XCTest
@testable import StackConnect

/// The push pages over the Home after an update (`PushUpdatePromptViewModel`):
/// once per install, for someone who completed the onboarding before and
/// has no subscription, on iOS 17.2+, never over something else.
@MainActor
final class PushUpdatePromptViewModelTests: XCTestCase {

    private var store: InMemoryPushUpdatePromptStore!
    private var gate: StubPushFeatureGate!
    private var presenter: SpyFlowPresenter!

    override func setUp() async throws {
        try await super.setUp()
        store = InMemoryPushUpdatePromptStore()
        gate = StubPushFeatureGate(isSubscribed: false)
        presenter = SpyFlowPresenter()
    }

    override func tearDown() async throws {
        store = nil
        gate = nil
        presenter = nil
        try await super.tearDown()
    }

    private func makeSUT(isEnabled: Bool = true, onboarded: Bool = true) -> PushUpdatePromptViewModel {
        PushUpdatePromptViewModel(isEnabled: isEnabled, hasCompletedOnboarding: { onboarded }, store: store, gate: gate)
    }

    func testShowsForAnOnboardedNonSubscriberFromTheFirstPage() async {
        let sut = makeSUT()

        await sut.evaluate(isBlocked: { false }, via: presenter)

        XCTAssertEqual(presenter.requests.count, 1)
        XCTAssertEqual(presenter.requests.first?.startStep, .live)
        XCTAssertEqual(presenter.requests.first?.context.origin, .update)
        XCTAssertTrue(store.hasShown, "Marked as soon as presented")
    }

    func testNotForSubscribers() async {
        gate.isSubscribed = true
        let sut = makeSUT()

        await sut.evaluate(isBlocked: { false }, via: presenter)

        XCTAssertTrue(presenter.requests.isEmpty)
        XCTAssertFalse(store.hasShown)
    }

    func testNotBeforeTheOnboardingIsCompleted() async {
        let sut = makeSUT(onboarded: false)

        await sut.evaluate(isBlocked: { false }, via: presenter)

        XCTAssertTrue(presenter.requests.isEmpty)
        XCTAssertEqual(gate.subscriptionReads, 0)
    }

    /// iOS before 17.2: the push pages are never offered.
    func testNotBeforeiOS172() async {
        gate.isGated = false
        let sut = makeSUT()

        await sut.evaluate(isBlocked: { false }, via: presenter)

        XCTAssertTrue(presenter.requests.isEmpty)
    }

    func testNotWhileSomethingElseShows() async {
        let sut = makeSUT()

        await sut.evaluate(isBlocked: { true }, via: presenter)

        XCTAssertTrue(presenter.requests.isEmpty)
        XCTAssertFalse(store.hasShown, "Shown later, once nothing else is up")
    }

    /// Something opened while the subscription was read: held back.
    func testNotWhenBlockedAfterReadingTheSubscription() async {
        let sut = makeSUT()
        var checks = 0

        await sut.evaluate(isBlocked: { checks += 1; return checks > 1 }, via: presenter)

        XCTAssertTrue(presenter.requests.isEmpty)
        XCTAssertFalse(store.hasShown)
    }

    func testDisabledNeverShows() async {
        let sut = makeSUT(isEnabled: false)

        await sut.evaluate(isBlocked: { false }, via: presenter)

        XCTAssertTrue(presenter.requests.isEmpty)
    }

    func testNotASecondTimeAfterCloseOrFinish() async {
        for result in [PushOnboardingResult.declined, .subscribed] {
            store = InMemoryPushUpdatePromptStore()
            let sut = makeSUT()
            await sut.evaluate(isBlocked: { false }, via: presenter)
            sut.flowDidFinish(result)

            await sut.evaluate(isBlocked: { false }, via: presenter)
            // A new launch (new view model, same store).
            await makeSUT().evaluate(isBlocked: { false }, via: presenter)

            XCTAssertTrue(store.hasShown, result.rawValue)
        }
        XCTAssertEqual(presenter.requests.count, 2, "Once per install for each run")
    }

    /// A fresh install's onboarding marks it shown (push pages inside it).
    func testAlreadyMarkedNeverShows() async {
        store.markShown()
        let sut = makeSUT()

        await sut.evaluate(isBlocked: { false }, via: presenter)

        XCTAssertTrue(presenter.requests.isEmpty)
    }

    func testPreferencesPersistAcrossInstances() {
        let suite = "PushUpdatePromptTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(PushUpdatePromptPreferences(defaults: defaults).hasShown)
        PushUpdatePromptPreferences(defaults: defaults).markShown()

        XCTAssertTrue(PushUpdatePromptPreferences(defaults: defaults).hasShown)
        XCTAssertFalse(AppPreferencesWipePolicy.keeps(PushUpdatePromptPreferences.shownKey),
                       "Delete All Accounts resets it with the onboarding")
    }

    func testCoordinatorPresentsAndDismisses() {
        let coordinator = PushUpdatePromptCoordinator()
        let request = PushSubscriptionFlowRequest(context: PushOnboardingContext(profile: nil, connected: .stores, origin: .update))

        coordinator.presentPushSubscription(request)
        XCTAssertEqual(coordinator.flow, request)

        coordinator.dismiss()
        XCTAssertNil(coordinator.flow)
    }
}

@MainActor
private final class SpyFlowPresenter: PushSubscriptionFlowPresenting {
    private(set) var requests: [PushSubscriptionFlowRequest] = []

    func presentPushSubscription(_ request: PushSubscriptionFlowRequest) {
        requests.append(request)
    }
}
