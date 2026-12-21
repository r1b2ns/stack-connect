import XCTest
@testable import StackConnect

/// The Authenticator intro sheet (first visit of the Authenticator tab):
/// shown once, "seen" on every way out, its last button adds the first code
/// or just closes.
@MainActor
final class AuthenticatorListIntroViewModelTests: XCTestCase {

    private var store: MockAuthenticatorStore!
    private var introStore: InMemoryAuthenticatorIntroStore!

    override func setUp() async throws {
        try await super.setUp()
        store = MockAuthenticatorStore()
        introStore = InMemoryAuthenticatorIntroStore()
    }

    override func tearDown() async throws {
        store = nil
        introStore = nil
        try await super.tearDown()
    }

    private func makeSUT() -> AuthenticatorListViewModel {
        AuthenticatorListViewModel(
            store: store,
            preferences: AuthenticatorFixtures.preferences(),
            lock: MockAppLock(),
            pasteboard: MockAuthenticatorPasteboard(),
            linkableAccounts: MockAuthenticatorLinkableAccounts(accounts: []),
            notificationCenter: NotificationCenter(),
            introStore: introStore
        )
    }

    /// The list after its first `.task`: loaded, intro considered.
    private func makeLoadedSUT() async -> AuthenticatorListViewModel {
        let sut = makeSUT()
        await sut.load()
        sut.presentIntroIfNeeded()
        return sut
    }

    private func seedCode() {
        store = MockAuthenticatorStore(accounts: [AuthenticatorFixtures.account("GitHub", account: "octo-dev", order: 0)])
    }

    // MARK: - Shown once

    func testTheFirstVisitPresentsTheIntroOnItsFirstPage() async {
        let sut = await makeLoadedSUT()

        XCTAssertTrue(sut.uiState.intro.isPresented)
        XCTAssertEqual(sut.uiState.intro.page, 0)
        XCTAssertEqual(sut.uiState.introPrimaryButton, .continue)
        XCTAssertFalse(introStore.hasSeen, "seen only once it is dismissed")
    }

    func testTheIntroIsNotPresentedOnceSeen() async {
        introStore = InMemoryAuthenticatorIntroStore(hasSeen: true)

        let sut = await makeLoadedSUT()

        XCTAssertFalse(sut.uiState.intro.isPresented)
    }

    /// Coming back to the list runs its `.task` again: the same list never
    /// presents the intro twice, even if the first one was not dismissed yet.
    func testTheSameListPresentsTheIntroOnlyOnce() async {
        let sut = await makeLoadedSUT()
        sut.closeIntro()
        XCTAssertFalse(introStore.hasSeen)

        await sut.load()
        sut.presentIntroIfNeeded()

        XCTAssertFalse(sut.uiState.intro.isPresented)
    }

    /// A new list (the next visit) reads the stored "seen".
    func testANewListAfterTheIntroWasSeenDoesNotPresentIt() async {
        let first = await makeLoadedSUT()
        first.skipIntro()
        _ = first.introDidDismiss()

        let second = await makeLoadedSUT()

        XCTAssertFalse(second.uiState.intro.isPresented)
    }

    func testThePreferencesPersistSeenInUserDefaults() throws {
        let suite = "AuthenticatorIntroTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AuthenticatorIntroPreferences(defaults: defaults)
        XCTAssertFalse(preferences.hasSeen)

        preferences.markSeen()

        XCTAssertTrue(AuthenticatorIntroPreferences(defaults: defaults).hasSeen)
        XCTAssertEqual(AuthenticatorIntroPreferences.seenKey, "authenticatorIntro.seen")
        XCTAssertTrue(defaults.bool(forKey: AuthenticatorIntroPreferences.seenKey))
    }

    /// Like the projects intro: "Delete All Accounts" wipes the flag, so the
    /// intro shows again after a reset.
    func testTheSeenFlagIsNotKeptByDeleteAllAccounts() {
        XCTAssertFalse(AppPreferencesWipePolicy.keeps(AuthenticatorIntroPreferences.seenKey))
        XCTAssertFalse(AppPreferencesWipePolicy.keeps(ProjectsIntroPreferences.seenKey))
    }

    // MARK: - Seen on every dismiss path

    func testSkipClosesAndMarksSeen() async {
        let sut = await makeLoadedSUT()

        sut.skipIntro()

        XCTAssertFalse(sut.uiState.intro.isPresented)
        XCTAssertTrue(introStore.hasSeen)
        XCTAssertEqual(sut.introDidDismiss(), .none)
    }

    func testSwipingDownMarksSeen() async {
        let sut = await makeLoadedSUT()
        sut.showIntroPage(1)

        sut.closeIntro()
        let outcome = sut.introDidDismiss()

        XCTAssertFalse(sut.uiState.intro.isPresented)
        XCTAssertTrue(introStore.hasSeen)
        XCTAssertEqual(outcome, .none)
    }

    func testGetStartedClosesAndMarksSeen() async {
        seedCode()
        let sut = await makeLoadedSUT()
        sut.showIntroPage(AuthenticatorIntroState.lastPage)

        sut.introPrimaryAction()

        XCTAssertFalse(sut.uiState.intro.isPresented)
        XCTAssertTrue(introStore.hasSeen)
        XCTAssertEqual(sut.introDidDismiss(), .none)
    }

    func testAddFirstCodeClosesAndMarksSeen() async {
        let sut = await makeLoadedSUT()
        sut.showIntroPage(AuthenticatorIntroState.lastPage)

        sut.introPrimaryAction()

        XCTAssertFalse(sut.uiState.intro.isPresented)
        XCTAssertTrue(introStore.hasSeen)
    }

    // MARK: - Paging

    func testContinueMovesToTheNextPageUpToTheLast() async {
        let sut = await makeLoadedSUT()

        for page in 1..<AuthenticatorIntroState.lastPage {
            sut.introPrimaryAction()
            XCTAssertEqual(sut.uiState.intro.page, page)
            XCTAssertEqual(sut.uiState.introPrimaryButton, .continue)
        }

        sut.introPrimaryAction()
        XCTAssertEqual(sut.uiState.intro.page, 3)
        XCTAssertTrue(sut.uiState.intro.isLastPage)
        XCTAssertTrue(sut.uiState.intro.isPresented, "Continue never closes the sheet")
        XCTAssertFalse(introStore.hasSeen)
    }

    func testTheIntroHasFourPages() {
        XCTAssertEqual(AuthenticatorIntroState.pageCount, 4)
        XCTAssertEqual(AuthenticatorIntroState.lastPage, 3)
        XCTAssertFalse(AuthenticatorIntroState(page: 2).isLastPage)
        XCTAssertTrue(AuthenticatorIntroState(page: 3).isLastPage)
    }

    func testAPageDotMovesToItsPageWithinBounds() async {
        let sut = await makeLoadedSUT()

        sut.showIntroPage(2)
        XCTAssertEqual(sut.uiState.intro.page, 2)
        sut.showIntroPage(0)
        XCTAssertEqual(sut.uiState.intro.page, 0)
        sut.showIntroPage(9)
        XCTAssertEqual(sut.uiState.intro.page, AuthenticatorIntroState.lastPage)
        sut.showIntroPage(-1)
        XCTAssertEqual(sut.uiState.intro.page, 0)
    }

    // MARK: - Last page's button

    func testThePrimaryButtonPerPageWithoutCodes() async {
        let sut = await makeLoadedSUT()

        for page in 0..<AuthenticatorIntroState.lastPage {
            sut.showIntroPage(page)
            XCTAssertEqual(sut.uiState.introPrimaryButton, .continue, "page \(page + 1)")
        }
        sut.showIntroPage(AuthenticatorIntroState.lastPage)

        XCTAssertEqual(sut.uiState.introPrimaryButton, .addFirstCode)
        XCTAssertEqual(sut.uiState.introPrimaryButton.title, "Add First Code")
    }

    func testThePrimaryButtonPerPageWithCodes() async {
        seedCode()
        let sut = await makeLoadedSUT()

        for page in 0..<AuthenticatorIntroState.lastPage {
            sut.showIntroPage(page)
            XCTAssertEqual(sut.uiState.introPrimaryButton, .continue, "page \(page + 1)")
        }
        sut.showIntroPage(AuthenticatorIntroState.lastPage)

        XCTAssertEqual(sut.uiState.introPrimaryButton, .getStarted)
        XCTAssertEqual(sut.uiState.introPrimaryButton.title, "Get Started")
    }

    /// Add opens once the sheet is gone (the view presents it from the
    /// dismissal), the same flow as the toolbar's "Add Code".
    func testAddFirstCodeOpensAddAfterTheDismissal() async {
        let sut = await makeLoadedSUT()
        sut.showIntroPage(AuthenticatorIntroState.lastPage)
        sut.introPrimaryAction()

        XCTAssertEqual(sut.introDidDismiss(), .addCode)
        XCTAssertFalse(sut.uiState.intro.startsAddCode)
        XCTAssertEqual(sut.introDidDismiss(), .none, "Add opens once")
    }

    func testThePrimaryButtonsReportTheirAnalyticsButton() {
        XCTAssertEqual(AuthenticatorIntroPrimaryButton.continue.analyticsButton, .continue)
        XCTAssertEqual(AuthenticatorIntroPrimaryButton.addFirstCode.analyticsButton, .add)
        XCTAssertEqual(AuthenticatorIntroPrimaryButton.getStarted.analyticsButton, .done)
        XCTAssertEqual(AuthenticatorIntroPrimaryButton.continue.title, "Continue")
        XCTAssertEqual(AnalyticsScreen.authenticatorIntro.rawValue, "authenticator_intro")
    }

    // MARK: - Copy

    func testThePagesCopy() {
        XCTAssertEqual(AuthenticatorIntroCopy.title(page: 0), "Your two-factor codes, next to your accounts")
        XCTAssertEqual(AuthenticatorIntroCopy.title(page: 1), "Add a code in seconds")
        XCTAssertEqual(AuthenticatorIntroCopy.title(page: 2), "Bring the codes you already have")
        XCTAssertEqual(AuthenticatorIntroCopy.title(page: 3), "Tap to copy, only on this device")
        XCTAssertEqual(AuthenticatorIntroCopy.message(page: 1),
                       "Point the camera at the QR code the service shows, pick a screenshot with the code, or type the setup key.")
    }

    // MARK: - Fake data switch

    func testTheFakeDataSwitchForcesTheIntro() {
        XCTAssertTrue(AuthenticatorIntroStoreFactory.forcesIntro(arguments: ["app", "-StackFakeAuthenticatorIntro", "YES"]))
        XCTAssertTrue(AuthenticatorIntroStoreFactory.forcesIntro(arguments: ["-StackFakeAuthenticatorIntro", "true"]))
        XCTAssertTrue(AuthenticatorIntroStoreFactory.forcesIntro(arguments: ["-StackFakeAuthenticatorIntro", "1"]))
        XCTAssertFalse(AuthenticatorIntroStoreFactory.forcesIntro(arguments: ["-StackFakeAuthenticatorIntro", "NO"]))
        XCTAssertFalse(AuthenticatorIntroStoreFactory.forcesIntro(arguments: ["-StackFakeAuthenticatorIntro"]))
        XCTAssertFalse(AuthenticatorIntroStoreFactory.forcesIntro(arguments: ["-StackFakeProjectsIntro", "YES"]),
                       "the projects switch is not the Authenticator's")
        XCTAssertFalse(AuthenticatorIntroStoreFactory.forcesIntro(arguments: ["-StackFakeAuthenticatorIntro", "YES", "-StackFakeAuthenticatorIntro", "NO"]))
    }
}
