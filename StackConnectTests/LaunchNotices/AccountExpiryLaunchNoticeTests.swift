import Combine
import SwiftUI
import XCTest
@testable import StackConnect

/// The account expiry sheet as a launch notice: its rules (expired before
/// expiring soon, one per launch, expiring soon once per account and date),
/// its level against the other notices, re-evaluation on account changes,
/// the persisted "warned" store and the DEBUG force argument.
@MainActor
final class AccountExpiryLaunchNoticeTests: XCTestCase {

    private let suiteName = "AccountExpiryLaunchNoticeTests.\(UUID().uuidString)"
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: suiteName) ?? .standard
    private var scene: LaunchNoticeTestScene!
    private var warnings: InMemoryAccountExpiryWarnings!
    private var viewBuilder: SpyAccountExpirySheetViewBuilder!
    private var accounts: [AccountModel] = []

    override func setUp() async throws {
        try await super.setUp()
        scene = LaunchNoticeTestScene()
        warnings = InMemoryAccountExpiryWarnings()
        viewBuilder = SpyAccountExpirySheetViewBuilder()
        accounts = []
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        scene = nil
        warnings = nil
        viewBuilder = nil
        accounts = []
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func account(_ id: String, name: String? = nil, expiresIn interval: TimeInterval?) -> AccountModel {
        AccountModel(id: id, name: name ?? id, providerType: .apple, origin: .imported,
                     expirationDate: interval.map { Date().addingTimeInterval($0) })
    }

    private let hour: TimeInterval = 60 * 60

    private func makeProvider(accountChanges: AnyPublisher<Void, Never>? = nil,
                              forcedKind: AccountExpiryKind? = nil) -> AccountExpiryLaunchNotice {
        AccountExpiryLaunchNotice(
            fetchAccounts: { [unowned self] in accounts },
            warnings: warnings,
            viewBuilder: viewBuilder,
            accountChanges: accountChanges,
            forcedKind: forcedKind
        )
    }

    private func activeCenter(_ providers: [any LaunchNoticeProviding]) async -> LaunchNoticeCenter {
        let center = scene.makeCenter()
        providers.forEach(center.register)
        center.sceneDidBecomeActive()
        await center.waitUntilIdle()
        return center
    }

    /// Ends the notice on screen through its view's close callback.
    private func closeSheet(_ center: LaunchNoticeCenter) async {
        guard let notice = center.current else { return XCTFail("No notice on screen") }
        _ = center.view(for: notice)
        viewBuilder.close?()
        await center.waitUntilIdle()
    }

    // MARK: - Provider

    func testRequiredLevelAskedAnyTime() {
        let provider = makeProvider()

        XCTAssertEqual(provider.level, .required)
        XCTAssertEqual(provider.trigger, .anyTime)
    }

    func testNoAccountShowsNothing() async {
        let center = await activeCenter([makeProvider()])

        XCTAssertNil(center.current)
    }

    func testAnAccountWithoutExpiryShowsNothing() async {
        accounts = [account("a", expiresIn: nil), account("b", expiresIn: 30 * 24 * hour)]

        let center = await activeCenter([makeProvider()])

        XCTAssertNil(center.current)
    }

    func testExpiredAccountShowsASheet() async {
        accounts = [account("a", expiresIn: -hour)]
        let provider = makeProvider()

        let center = await activeCenter([provider])

        XCTAssertEqual(center.current?.providerId, provider.id)
        XCTAssertEqual(center.current?.presentation, .sheet)
        XCTAssertEqual(provider.presentedSubject?.kind, .expired)
        XCTAssertEqual(provider.presentedSubject?.accountId, "a")
    }

    func testExpiredWinsOverExpiringSoon() async {
        accounts = [account("soon", expiresIn: 2 * hour), account("gone", expiresIn: -hour)]
        let provider = makeProvider()

        _ = await activeCenter([provider])

        XCTAssertEqual(provider.presentedSubject?.accountId, "gone")
        XCTAssertEqual(provider.presentedSubject?.kind, .expired)
        XCTAssertTrue(warnings.marked.isEmpty, "The expiring one is not counted as warned")
    }

    func testTheEarliestExpiredAccountIsShown() async {
        accounts = [account("recent", expiresIn: -hour), account("old", expiresIn: -48 * hour)]
        let provider = makeProvider()

        _ = await activeCenter([provider])

        XCTAssertEqual(provider.presentedSubject?.accountId, "old")
    }

    func testExpiringSoonShowsAndIsRecordedAsWarned() async throws {
        let soon = account("soon", expiresIn: 3 * hour)
        accounts = [soon]
        let provider = makeProvider()

        _ = await activeCenter([provider])

        XCTAssertEqual(provider.presentedSubject?.kind, .expiringSoon)
        let date = try XCTUnwrap(soon.expirationDate)
        XCTAssertTrue(warnings.wasWarned(accountId: "soon", expirationDate: date))
    }

    func testExpiringSoonAlreadyWarnedShowsNothing() async throws {
        let soon = account("soon", expiresIn: 3 * hour)
        accounts = [soon]
        warnings.markWarned(accountId: "soon", expirationDate: try XCTUnwrap(soon.expirationDate))

        let center = await activeCenter([makeProvider()])

        XCTAssertNil(center.current)
    }

    /// A re-imported file with a new date that nears its end warns again.
    func testExpiringSoonWithANewDateWarnsAgain() async {
        accounts = [account("soon", expiresIn: 3 * hour)]
        warnings.markWarned(accountId: "soon", expirationDate: Date().addingTimeInterval(-30 * 24 * hour))
        let provider = makeProvider()

        _ = await activeCenter([provider])

        XCTAssertEqual(provider.presentedSubject?.kind, .expiringSoon)
    }

    func testExpiringLaterThanADayShowsNothing() async {
        accounts = [account("later", expiresIn: 25 * hour)]

        let center = await activeCenter([makeProvider()])

        XCTAssertNil(center.current)
    }

    func testAtMostOneSheetPerLaunch() async {
        accounts = [account("a", expiresIn: -hour), account("b", expiresIn: 2 * hour)]
        let provider = makeProvider()
        let center = await activeCenter([provider])
        XCTAssertNotNil(center.current)

        await closeSheet(center)
        center.inputsDidChange()
        await center.waitUntilIdle()

        XCTAssertNil(center.current, "One expiry sheet per launch")
        XCTAssertTrue(provider.hasShownThisLaunch)
    }

    func testClosingTheSheetEndsTheNotice() async {
        accounts = [account("a", expiresIn: -hour)]
        let center = await activeCenter([makeProvider()])

        await closeSheet(center)

        XCTAssertNil(center.current)
        XCTAssertEqual(viewBuilder.subjects.map(\.accountId), ["a"])
        XCTAssertEqual(viewBuilder.forced, [false])
    }

    /// The old Home alert pruned nothing; the store forgets deleted accounts.
    func testPrunesWarningsOfDeletedAccounts() async {
        warnings.markWarned(accountId: "deleted", expirationDate: Date())
        accounts = [account("kept", expiresIn: nil)]

        _ = await activeCenter([makeProvider()])

        XCTAssertEqual(warnings.prunedTo, [Set(["kept"])])
    }

    func testAnAccountChangeAsksForANewEvaluation() async {
        let changes = PassthroughSubject<Void, Never>()
        let provider = makeProvider(accountChanges: changes.eraseToAnyPublisher())
        let center = await activeCenter([provider])
        XCTAssertNil(center.current)

        accounts = [account("a", expiresIn: -hour)]
        changes.send()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, provider.id)
    }

    /// Something else took the screen while the accounts were read: asked
    /// again once the scene is free, not dropped until the next activation.
    func testNotReadyAfterReadingTheAccountsIsAskedAgain() async {
        accounts = [account("a", expiresIn: -hour)]
        var reads = 0
        let provider = AccountExpiryLaunchNotice(
            fetchAccounts: { [unowned self] in
                reads += 1
                if reads == 1 { scene.isPresenting = true }
                return accounts
            },
            warnings: warnings,
            viewBuilder: viewBuilder
        )
        scene.onSleep = { [unowned self] _ in scene.isPresenting = false }

        let center = await activeCenter([provider])

        XCTAssertEqual(reads, 2)
        XCTAssertEqual(center.current?.providerId, provider.id)
        XCTAssertTrue(provider.hasShownThisLaunch)
    }

    // MARK: - Levels against the other notices

    func testBeatsReleaseNotesAndPromos() async {
        accounts = [account("a", expiresIn: -hour)]
        let whatsNew = FakeLaunchNoticeProvider("whatsNew", level: .whatsNew)
        let announcement = FakeLaunchNoticeProvider("announcement", level: .announcement)
        let support = FakeLaunchNoticeProvider("support", level: .support)
        let provider = makeProvider()

        // Registered last: the level decides, not the order.
        let center = await activeCenter([whatsNew, announcement, support, provider])

        XCTAssertEqual(center.current?.providerId, provider.id)
    }

    func testExpiringSoonAlsoBeatsReleaseNotes() async {
        accounts = [account("a", expiresIn: 2 * hour)]
        let whatsNew = FakeLaunchNoticeProvider("whatsNew", level: .whatsNew)
        let provider = makeProvider()

        let center = await activeCenter([whatsNew, provider])

        XCTAssertEqual(center.current?.providerId, provider.id)
    }

    func testReleaseNotesStillShowAfterIt() async {
        accounts = [account("a", expiresIn: -hour)]
        let whatsNew = FakeLaunchNoticeProvider("whatsNew", level: .whatsNew)
        let center = await activeCenter([makeProvider(), whatsNew])

        await closeSheet(center)

        XCTAssertEqual(center.current?.providerId, whatsNew.id, "`required` excludes nothing")
    }

    /// No preemption: an account that expires while another notice is on
    /// screen waits for it to finish.
    func testWaitsForANoticeOnScreen() async {
        let changes = PassthroughSubject<Void, Never>()
        let onboarding = FakeLaunchNoticeProvider("onboarding", level: .onboarding)
        let provider = makeProvider(accountChanges: changes.eraseToAnyPublisher())
        let center = await activeCenter([onboarding, provider])
        XCTAssertEqual(center.current?.providerId, onboarding.id)

        accounts = [account("a", expiresIn: -hour)]
        changes.send()
        await center.waitUntilIdle()
        XCTAssertEqual(center.current?.providerId, onboarding.id, "No preemption of a notice on screen")

        if let notice = center.current { center.finish(notice, outcome: .finished) }
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, provider.id, "Required shows after anything")
    }

    func testAppleSessionRegisteredFirstGoesFirst() async {
        accounts = [account("a", expiresIn: -hour)]
        let appleSession = FakeLaunchNoticeProvider("appleSession", level: .required)
        let provider = makeProvider()

        let center = await activeCenter([appleSession, provider])

        XCTAssertEqual(center.current?.providerId, appleSession.id, "Same level: registration order")
    }

    // MARK: - Forced (DEBUG)

    func testForcedShowsTheFirstAccountWithoutRecording() async throws {
        accounts = [account("z", name: "Zeta", expiresIn: nil), account("a", name: "Alpha", expiresIn: nil)]
        let provider = makeProvider(forcedKind: .expiringSoon)

        let center = await activeCenter([provider])

        XCTAssertEqual(center.current?.providerId, provider.id)
        XCTAssertEqual(provider.presentedSubject?.accountId, "a")
        XCTAssertEqual(provider.presentedSubject?.kind, .expiringSoon)
        XCTAssertNotNil(provider.presentedSubject?.expirationDate)
        XCTAssertTrue(warnings.marked.isEmpty, "A forced run records nothing")
        _ = center.view(for: try XCTUnwrap(center.current))
        XCTAssertEqual(viewBuilder.forced, [true])
    }

    func testForceArgumentParsing() {
        XCTAssertEqual(AccountExpiryForce.forcedKind(arguments: ["app", "-AccountExpiryForce", "expired"]), .expired)
        XCTAssertEqual(AccountExpiryForce.forcedKind(arguments: ["-AccountExpiryForce", "expired",
                                                                 "-AccountExpiryForce", "expiringSoon"]), .expiringSoon)
        XCTAssertNil(AccountExpiryForce.forcedKind(arguments: ["-AccountExpiryForce", "nope"]))
        XCTAssertNil(AccountExpiryForce.forcedKind(arguments: ["-AccountExpiryForce"]))
        XCTAssertNil(AccountExpiryForce.forcedKind(arguments: []))
    }

    // MARK: - Rules (pure)

    func testRulesNothingOnceShownThisLaunch() {
        let subject = AccountExpiryRules.subject(in: [account("a", expiresIn: -hour)], hasShownThisLaunch: true) { _, _ in false }

        XCTAssertNil(subject)
    }

    func testRulesExpiringTieBreaksByName() {
        let date = Date().addingTimeInterval(hour)
        let first = AccountModel(id: "2", name: "Beta", providerType: .firebase, expirationDate: date)
        let second = AccountModel(id: "1", name: "Alpha", providerType: .apple, expirationDate: date)

        let subject = AccountExpiryRules.subject(in: [first, second], hasShownThisLaunch: false) { _, _ in false }

        XCTAssertEqual(subject?.accountId, "1")
    }

    // MARK: - Warning store

    func testWarningStorePersistsPerAccountAndDate() {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000.4)
        let store = AccountExpiryWarningStore(defaults: defaults)
        store.markWarned(accountId: "a", expirationDate: date)

        let reloaded = AccountExpiryWarningStore(defaults: defaults)

        XCTAssertTrue(reloaded.wasWarned(accountId: "a", expirationDate: date))
        XCTAssertFalse(reloaded.wasWarned(accountId: "a", expirationDate: date.addingTimeInterval(3600)))
        XCTAssertFalse(reloaded.wasWarned(accountId: "b", expirationDate: date))
    }

    func testWarningStorePrunes() {
        let date = Date()
        let store = AccountExpiryWarningStore(defaults: defaults)
        store.markWarned(accountId: "a", expirationDate: date)
        store.markWarned(accountId: "b", expirationDate: date)

        store.prune(keeping: ["b"])

        XCTAssertFalse(store.wasWarned(accountId: "a", expirationDate: date))
        XCTAssertTrue(store.wasWarned(accountId: "b", expirationDate: date))
    }
}

// MARK: - Test doubles

@MainActor
final class InMemoryAccountExpiryWarnings: AccountExpiryWarningStoring {
    private(set) var warned: [String: Date] = [:]
    private(set) var marked: [String] = []
    private(set) var prunedTo: [Set<String>] = []

    func wasWarned(accountId: String, expirationDate: Date) -> Bool {
        warned[accountId] == expirationDate
    }

    func markWarned(accountId: String, expirationDate: Date) {
        marked.append(accountId)
        warned[accountId] = expirationDate
    }

    func prune(keeping accountIds: Set<String>) {
        prunedTo.append(accountIds)
        warned = warned.filter { accountIds.contains($0.key) }
    }
}

@MainActor
final class SpyAccountExpirySheetViewBuilder: AccountExpirySheetViewBuilding {
    private(set) var subjects: [AccountExpirySubject] = []
    private(set) var forced: [Bool] = []
    var close: (() -> Void)?

    func makeAccountExpirySheet(subject: AccountExpirySubject, isForced: Bool,
                                onClose: @escaping () -> Void) -> AnyView {
        subjects.append(subject)
        forced.append(isForced)
        close = onClose
        return AnyView(EmptyView())
    }
}
