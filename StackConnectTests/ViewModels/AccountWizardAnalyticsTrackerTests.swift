import XCTest
import StackProtocols
@testable import StackConnect

/// `AccountWizardAnalyticsTracker` (`docs/plans/onboarding-analytics.md`
/// §7: E13, E14): `source` and `provider` on the wizard's own events only.
@MainActor
final class AccountWizardAnalyticsTrackerTests: XCTestCase {

    private var base: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        base = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        base = nil
        try await super.tearDown()
    }

    private func makeSUT(_ source: AccountWizardSource = .onboarding, provider: ProviderType? = nil) -> AccountWizardAnalyticsTracker {
        let sut = AccountWizardAnalyticsTracker(base: base, source: source)
        sut.currentProvider = { provider }
        return sut
    }

    func testCreateAccountGetsSourceAndTheCatalogProviderKeepingKind() {
        let sut = makeSUT(.onboarding)

        sut.track(.action(.createAccount, on: .addAccount, result: .success, parameters: [
            AnalyticsParameterKey.kind: .string("googlePlay")
        ]))

        XCTAssertEqual(base.trackedEvents.last, .action(.createAccount, on: .addAccount, result: .success, parameters: [
            AnalyticsParameterKey.kind: .string("googlePlay"),
            AnalyticsParameterKey.source: .string("onboarding"),
            AnalyticsParameterKey.provider: .string("google_play")
        ]))
    }

    func testEventsWithoutKindUseTheWizardsProvider() {
        let sut = makeSUT(.settings, provider: .apple)

        sut.track(.action(.appleIdSignIn, on: .appleIdSignIn, result: .failure))
        sut.track(.screenView(.accountWizardCredentials))

        XCTAssertEqual(base.trackedEvents.map { $0.parameters[AnalyticsParameterKey.source] }, [.string("settings"), .string("settings")])
        XCTAssertEqual(base.trackedEvents.map { $0.parameters[AnalyticsParameterKey.provider] },
                       [.string("app_store_connect"), .string("app_store_connect")])
    }

    func testEveryEnrichedEvent() {
        let sut = makeSUT(.accountsList, provider: .azureDevOps)

        sut.track(.action(.googleSignIn, on: .accountWizardCredentials, result: .success))
        sut.track(.action(.accountWizardFinished, on: nil, result: .cancelled))
        sut.track(.screenView(.accountWizardType))
        sut.track(.screenView(.accountWizardDone))

        XCTAssertTrue(base.trackedEvents.allSatisfy { $0.parameters[AnalyticsParameterKey.source] == .string("accounts_list") })
        XCTAssertTrue(base.trackedEvents.allSatisfy { $0.parameters[AnalyticsParameterKey.provider] == .string("azure_devops") })
    }

    func testOtherEventsPassUntouched() {
        let sut = makeSUT(.home, provider: .github)
        let events: [AnalyticsEvent] = [
            .buttonTap(.useTeamKey, on: .accountWizardMethod),
            .action(.googleSignInStarted, on: .accountWizardCredentials),
            .screenView(.appleIdSignIn),
            .errorShown(on: .accountWizardCredentials, presentation: .inline, category: .network)
        ]

        events.forEach(sut.track)

        XCTAssertEqual(base.trackedEvents, events)
    }

    func testAnExistingSourceIsKept() {
        let sut = makeSUT(.home)
        sut.track(.screenView(.accountWizardType, parameters: [AnalyticsParameterKey.source: .string("swipe")]))
        XCTAssertEqual(base.trackedEvents.last?.parameters[AnalyticsParameterKey.source], .string("swipe"))
    }

    func testNoProviderIsSentWhenNoneIsKnown() {
        let sut = makeSUT(.accountsList, provider: nil)
        sut.track(.action(.accountWizardFinished, on: nil, result: .cancelled))
        XCTAssertNil(base.trackedEvents.last?.parameters[AnalyticsParameterKey.provider])
        XCTAssertEqual(base.trackedEvents.last?.parameters[AnalyticsParameterKey.source], .string("accounts_list"))
    }

    func testTheOptOutIsTheBasesOwn() {
        let sut = makeSUT()
        sut.setEnabled(false)
        XCTAssertFalse(sut.isEnabled)
        XCTAssertEqual(base.setEnabledCalls, [false])
    }

    func testSourceResolution() {
        XCTAssertEqual(AccountWizardSource.resolve(nil, origin: .onboarding), .onboarding)
        XCTAssertEqual(AccountWizardSource.resolve(nil, origin: .standard), .other)
        XCTAssertEqual(AccountWizardSource.resolve(.revenue, origin: .standard), .revenue)
    }
}
