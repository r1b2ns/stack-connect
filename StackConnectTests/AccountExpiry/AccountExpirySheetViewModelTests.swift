import XCTest
import StackProtocols
@testable import StackConnect

/// The account expiry sheet's two steps: Continue (step 1's only button),
/// Not Now on step 2 only, Re-import File (close, then the re-import deep
/// link), the copy per kind, and the analytics (no account name or id).
@MainActor
final class AccountExpirySheetViewModelTests: XCTestCase {

    private var router: SpyAccountExpirySheetRouter!
    private var analytics: MockAnalyticsTracker!
    private var closeCalls = 0

    private let expired = AccountExpirySubject(accountId: "acc-1", accountName: "Northwind Labs", kind: .expired,
                                               expirationDate: Date(timeIntervalSinceReferenceDate: 800_000_000))
    private let expiringSoon = AccountExpirySubject(accountId: "acc-2", accountName: "Contoso", kind: .expiringSoon,
                                                    expirationDate: Date(timeIntervalSinceReferenceDate: 800_000_000))

    override func setUp() async throws {
        try await super.setUp()
        router = SpyAccountExpirySheetRouter()
        analytics = MockAnalyticsTracker()
        closeCalls = 0
    }

    override func tearDown() async throws {
        router = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT(_ subject: AccountExpirySubject, isForced: Bool = false) -> AccountExpirySheetViewModel {
        AccountExpirySheetViewModel(subject: subject, router: router, analytics: analytics, isForced: isForced,
                                    onClose: { [unowned self] in closeCalls += 1 })
    }

    private func events(named name: String) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.name == name }
    }

    private var screenViews: [AnalyticsEvent] { events(named: AnalyticsEventName.screenView) }
    private var taps: [AnalyticsEvent] { events(named: AnalyticsEventName.buttonTap) }
    private var outcomes: [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.parameters[AnalyticsParameterKey.actionName] == .string(AnalyticsAction.accountExpiryOutcome.rawValue)
        }
    }

    // MARK: - Steps

    func testStartsOnStepOneWithContinueOnly() {
        let sut = makeSUT(expired)

        XCTAssertEqual(sut.uiState.step, 1)
        XCTAssertEqual(sut.uiState.primaryTitle, AccountExpirySheetCopy.continueTitle)
        XCTAssertNil(sut.uiState.secondaryTitle, "No Not Now on step 1")
        XCTAssertEqual(sut.uiState.stepLabel, AccountExpirySheetCopy.stepLabel(1))
    }

    func testContinueMovesToStepTwoWithoutRouting() async {
        let sut = makeSUT(expired)

        await sut.primaryTapped()

        XCTAssertEqual(sut.uiState.step, 2)
        XCTAssertEqual(sut.uiState.primaryTitle, AccountExpirySheetCopy.reimportTitle)
        XCTAssertEqual(sut.uiState.secondaryTitle, AccountExpirySheetCopy.notNow)
        XCTAssertTrue(router.routes.isEmpty)
        XCTAssertEqual(closeCalls, 0)
    }

    func testDotsOnlyGoBackToSeenSteps() async {
        let sut = makeSUT(expired)

        sut.selectStep(2)
        XCTAssertEqual(sut.uiState.step, 1, "Step 1 can't be skipped")

        await sut.primaryTapped()
        sut.selectStep(1)
        XCTAssertEqual(sut.uiState.step, 1)
        sut.selectStep(2)
        XCTAssertEqual(sut.uiState.step, 2)
    }

    func testNotNowIsIgnoredOnStepOne() {
        let sut = makeSUT(expired)

        sut.notNowTapped()

        XCTAssertEqual(closeCalls, 0)
        XCTAssertFalse(sut.uiState.isEnding)
    }

    func testNotNowClosesWithoutRouting() async {
        let sut = makeSUT(expiringSoon)
        await sut.primaryTapped()

        sut.notNowTapped()
        sut.notNowTapped()

        XCTAssertEqual(closeCalls, 1)
        XCTAssertTrue(router.routes.isEmpty)
        XCTAssertTrue(sut.uiState.isEnding)
    }

    func testReimportClosesThenOpensTheAccountsReimport() async {
        let sut = makeSUT(expired)
        router.onOpen = { [unowned self] in XCTAssertEqual(closeCalls, 1, "Closed before routing") }
        await sut.primaryTapped()

        await sut.primaryTapped()
        await sut.primaryTapped()

        XCTAssertEqual(router.routes, [.reimport(accountId: "acc-1")])
        XCTAssertEqual(closeCalls, 1)
    }

    // MARK: - Copy

    func testExpiredCopyReusesTheOldAlert() {
        let sut = makeSUT(expired)

        XCTAssertEqual(sut.uiState.content.title, String(localized: "Account Expired"))
        XCTAssertTrue(sut.uiState.content.message.contains("Northwind Labs"))
        XCTAssertEqual(sut.uiState.kind.systemImage, "clock.badge.xmark")
    }

    func testExpiringSoonCopyShowsTheDate() async {
        let sut = makeSUT(expiringSoon)

        XCTAssertEqual(sut.uiState.content.title, String(localized: "Account Expiring Soon"))
        XCTAssertTrue(sut.uiState.content.message.contains("Contoso"))
        let step1 = sut.uiState.content
        await sut.primaryTapped()
        XCTAssertNotEqual(sut.uiState.content, step1, "Step 2 has its own text")
    }

    func testExpiringSoonWithoutADateUsesTheFallback() {
        let subject = AccountExpirySubject(accountId: "x", accountName: "Contoso", kind: .expiringSoon, expirationDate: nil)

        let content = AccountExpirySheetCopy.content(subject, step: 1)

        XCTAssertEqual(content.message, String(localized: "The account \"Contoso\" will expire soon. Request a new file from the administrator."))
    }

    // MARK: - Analytics

    func testStepOneScreenViewOnce() {
        let sut = makeSUT(expired)

        sut.onAppear()
        sut.onAppear()

        XCTAssertEqual(screenViews.count, 1)
        XCTAssertEqual(screenViews.first?.parameters[AnalyticsParameterKey.screenName],
                       .string(AnalyticsScreen.accountExpirySheet.rawValue))
        XCTAssertEqual(screenViews.first?.parameters[AnalyticsParameterKey.kind], .string("expired"))
        XCTAssertEqual(screenViews.first?.parameters[AnalyticsParameterKey.step], .int(1))
    }

    func testStepTwoScreenViewOnlyTheFirstTime() async {
        let sut = makeSUT(expiringSoon)
        sut.onAppear()

        await sut.primaryTapped()
        sut.selectStep(1)
        sut.selectStep(2)

        XCTAssertEqual(screenViews.map { $0.parameters[AnalyticsParameterKey.step] }, [.int(1), .int(2)])
        XCTAssertEqual(screenViews.last?.parameters[AnalyticsParameterKey.kind], .string("expiringSoon"))
    }

    func testTapsAndOutcomeOfAReimport() async {
        let sut = makeSUT(expired)
        sut.onAppear()

        await sut.primaryTapped()
        await sut.primaryTapped()

        XCTAssertEqual(taps.map { $0.parameters[AnalyticsParameterKey.buttonName] },
                       [.string(AnalyticsButton.continue.rawValue), .string(AnalyticsButton.reimport.rawValue)])
        XCTAssertEqual(taps.map { $0.parameters[AnalyticsParameterKey.step] }, [.int(1), .int(2)])
        XCTAssertEqual(outcomes.count, 1)
        XCTAssertEqual(outcomes.first?.parameters[AnalyticsParameterKey.outcome], .string("reimport_opened"))
        XCTAssertEqual(outcomes.first?.parameters[AnalyticsParameterKey.kind], .string("expired"))
    }

    func testTapAndOutcomeOfNotNow() async {
        let sut = makeSUT(expiringSoon)
        await sut.primaryTapped()

        sut.notNowTapped()

        XCTAssertEqual(taps.last?.parameters[AnalyticsParameterKey.buttonName], .string(AnalyticsButton.notNow.rawValue))
        XCTAssertEqual(outcomes.map { $0.parameters[AnalyticsParameterKey.outcome] }, [.string("not_now")])
    }

    func testNoAccountNameOrIdInAnyEvent() async {
        let sut = makeSUT(expired)
        sut.onAppear()
        await sut.primaryTapped()
        await sut.primaryTapped()

        for event in analytics.trackedEvents {
            for value in event.parameters.values {
                guard case .string(let text) = value else { continue }
                XCTAssertFalse(text.contains("Northwind"), "\(event.name) leaks the account name")
                XCTAssertFalse(text.contains("acc-1"), "\(event.name) leaks the account id")
            }
        }
    }

    func testForcedTagsEveryEvent() async {
        let sut = makeSUT(expired, isForced: true)
        sut.onAppear()
        await sut.primaryTapped()
        sut.notNowTapped()

        XCTAssertFalse(analytics.trackedEvents.isEmpty)
        for event in analytics.trackedEvents {
            XCTAssertEqual(event.parameters[AnalyticsParameterKey.forced], .bool(true), event.name)
        }
    }

    func testNotForcedHasNoForcedParameter() {
        let sut = makeSUT(expired)
        sut.onAppear()

        XCTAssertNil(screenViews.first?.parameters[AnalyticsParameterKey.forced])
    }

    // MARK: - Coordinator

    func testCoordinatorOpensTheReimportDeepLinkAfterTheDismissDelay() async {
        var opened: [URL] = []
        var slept: [Duration] = []
        let coordinator = AccountExpirySheetCoordinator(
            openDeepLink: { opened.append($0) },
            dismissDelay: .milliseconds(500),
            sleep: { slept.append($0) }
        )

        await coordinator.open(.reimport(accountId: "acc-1"))

        XCTAssertEqual(slept, [.milliseconds(500)])
        XCTAssertEqual(opened, [DeepLink.reimport(accountId: "acc-1").url])
    }
}

@MainActor
final class SpyAccountExpirySheetRouter: AccountExpirySheetRouting {
    private(set) var routes: [AccountExpirySheetRoute] = []
    var onOpen: (() -> Void)?

    func open(_ route: AccountExpirySheetRoute) async {
        onOpen?()
        routes.append(route)
    }
}
