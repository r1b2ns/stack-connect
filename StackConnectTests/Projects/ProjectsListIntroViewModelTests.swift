import XCTest
@testable import StackConnect

/// The projects intro sheet (first visit of the projects list): shown once,
/// "seen" on every way out, its last button creates the first project or
/// just closes.
@MainActor
final class ProjectsListIntroViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!
    private var store: StackProjectStore!
    private var introStore: InMemoryProjectsIntroStore!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        center = NotificationCenter()
        store = StackProjectStore(storage: storage, notificationCenter: center)
        introStore = InMemoryProjectsIntroStore()
    }

    override func tearDown() async throws {
        storage = nil
        center = nil
        store = nil
        introStore = nil
        try await super.tearDown()
    }

    private func makeSUT() -> ProjectsListViewModel {
        ProjectsListViewModel(store: store, storage: storage,
                              inventory: StubStackProjectInventoryLoader(StackProjectFixtures.inventory()),
                              analytics: MockAnalyticsTracker(), keychain: MockKeyStorable(),
                              statusProvider: MockAccountStatusProvider(), notificationCenter: center,
                              introStore: introStore)
    }

    /// The list after its first `.task`: loaded, intro considered.
    private func makeLoadedSUT() async -> ProjectsListViewModel {
        let sut = makeSUT()
        await sut.load()
        sut.presentIntroIfNeeded()
        return sut
    }

    private func createProject(named name: String = "Volt") async throws {
        try await store.create(name: name, description: nil, color: nil, items: [])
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
        introStore = InMemoryProjectsIntroStore(hasSeen: true)

        let sut = await makeLoadedSUT()

        XCTAssertFalse(sut.uiState.intro.isPresented)
    }

    /// Coming back to the list runs its `.task` again: the same list never
    /// presents the intro twice, even if the first one was not dismissed yet.
    func testTheSameListPresentsTheIntroOnlyOnce() async {
        let sut = await makeLoadedSUT()
        // Closed without the dismissal's "seen" (as if never reported).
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
        let suite = "ProjectsIntroTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ProjectsIntroPreferences(defaults: defaults)
        XCTAssertFalse(preferences.hasSeen)

        preferences.markSeen()

        XCTAssertTrue(ProjectsIntroPreferences(defaults: defaults).hasSeen)
        XCTAssertTrue(defaults.bool(forKey: ProjectsIntroPreferences.seenKey))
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

    func testGetStartedClosesAndMarksSeen() async throws {
        try await createProject()
        let sut = await makeLoadedSUT()
        sut.showIntroPage(ProjectsIntroState.lastPage)

        sut.introPrimaryAction()

        XCTAssertFalse(sut.uiState.intro.isPresented)
        XCTAssertTrue(introStore.hasSeen)
        XCTAssertEqual(sut.introDidDismiss(), .none)
    }

    func testCreateFirstProjectClosesAndMarksSeen() async {
        let sut = await makeLoadedSUT()
        sut.showIntroPage(ProjectsIntroState.lastPage)

        sut.introPrimaryAction()

        XCTAssertFalse(sut.uiState.intro.isPresented)
        XCTAssertTrue(introStore.hasSeen)
    }

    // MARK: - Paging

    func testContinueMovesToTheNextPageUpToTheLast() async {
        let sut = await makeLoadedSUT()

        sut.introPrimaryAction()
        XCTAssertEqual(sut.uiState.intro.page, 1)
        XCTAssertEqual(sut.uiState.introPrimaryButton, .continue)

        sut.introPrimaryAction()
        XCTAssertEqual(sut.uiState.intro.page, 2)
        XCTAssertEqual(sut.uiState.introPrimaryButton, .continue, "page 3 is no longer the last")

        sut.introPrimaryAction()
        XCTAssertEqual(sut.uiState.intro.page, 3)
        XCTAssertTrue(sut.uiState.intro.isLastPage)
        XCTAssertTrue(sut.uiState.intro.isPresented, "Continue never closes the sheet")
        XCTAssertFalse(introStore.hasSeen)
    }

    /// Four pages: the groups page (index 3) is the last.
    func testTheIntroHasFourPagesEndingWithGroups() {
        XCTAssertEqual(ProjectsIntroState.pageCount, 4)
        XCTAssertEqual(ProjectsIntroState.lastPage, 3)
        XCTAssertFalse(ProjectsIntroState(page: 2).isLastPage)
        XCTAssertTrue(ProjectsIntroState(page: 3).isLastPage)
    }

    func testAPageDotMovesToItsPageWithinBounds() async {
        let sut = await makeLoadedSUT()

        sut.showIntroPage(2)
        XCTAssertEqual(sut.uiState.intro.page, 2)
        sut.showIntroPage(3)
        XCTAssertEqual(sut.uiState.intro.page, 3)
        sut.showIntroPage(0)
        XCTAssertEqual(sut.uiState.intro.page, 0)
        sut.showIntroPage(7)
        XCTAssertEqual(sut.uiState.intro.page, ProjectsIntroState.lastPage)
        sut.showIntroPage(-1)
        XCTAssertEqual(sut.uiState.intro.page, 0)
    }

    // MARK: - Last page's button

    func testTheLastPageCreatesTheFirstProjectWithoutProjects() async {
        let sut = await makeLoadedSUT()

        sut.showIntroPage(2)
        XCTAssertEqual(sut.uiState.introPrimaryButton, .continue)
        sut.showIntroPage(3)

        XCTAssertEqual(sut.uiState.introPrimaryButton, .createFirstProject)
    }

    func testTheLastPageGetsStartedWithProjects() async throws {
        try await createProject()
        let sut = await makeLoadedSUT()

        sut.showIntroPage(ProjectsIntroState.lastPage)

        XCTAssertEqual(sut.uiState.introPrimaryButton, .getStarted)
    }

    /// The editor opens once the sheet is gone (the view presents it from
    /// the dismissal), the same flow as the empty state's "Create Project".
    func testCreateFirstProjectStartsTheCreateFlowAfterTheDismissal() async {
        let sut = await makeLoadedSUT()
        sut.showIntroPage(ProjectsIntroState.lastPage)
        sut.introPrimaryAction()

        XCTAssertEqual(sut.introDidDismiss(), .createProject)
        XCTAssertFalse(sut.uiState.intro.startsCreateProject)
        XCTAssertEqual(sut.introDidDismiss(), .none, "the create flow starts once")
    }

    // MARK: - Copy

    func testTheFirstPageNamesNoStore() {
        XCTAssertEqual(ProjectsIntroCopy.message(page: 0),
                       "Mobile apps, Firebase projects and repositories, even when they live in different accounts.")
    }

    func testTheLastPageTeachesGroups() {
        XCTAssertEqual(ProjectsIntroCopy.title(page: 3), "Organize projects into groups")
        XCTAssertEqual(ProjectsIntroCopy.message(page: 3),
                       "Put projects in groups, like a client or a team. Create a group from the + menu, then swipe a project to move it.")
        XCTAssertEqual(ProjectsIntroCopy.title(page: 2), "It links, it doesn't copy", "page 3 keeps its copy")
    }

    /// Regression: page 2 promised a dashboard of widgets a project's
    /// screen does not have. It describes the real screen: a list of the
    /// project's items with favorites on top.
    func testTheSecondPageDescribesTheProjectScreenWithoutWidgets() {
        let title = ProjectsIntroCopy.title(page: 1)
        let message = ProjectsIntroCopy.message(page: 1)

        XCTAssertEqual(title, "One screen per project")
        XCTAssertEqual(message,
                       "Open a project to see its apps, Firebase projects and repositories in one list. Favorite the ones you use most to keep them on top.")
        for text in [title, message] {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("widget"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("dashboard"), text)
        }
    }

    func testThePrimaryButtonsReportTheirAnalyticsButton() {
        XCTAssertEqual(ProjectsIntroPrimaryButton.continue.analyticsButton, .continue)
        XCTAssertEqual(ProjectsIntroPrimaryButton.createFirstProject.analyticsButton, .createProject)
        XCTAssertEqual(ProjectsIntroPrimaryButton.getStarted.analyticsButton, .done)
    }

    // MARK: - Fake data switch

    func testTheFakeDataSwitchForcesTheIntro() {
        XCTAssertTrue(ProjectsIntroStoreFactory.forcesIntro(arguments: ["app", "-StackFakeProjectsIntro", "YES"]))
        XCTAssertTrue(ProjectsIntroStoreFactory.forcesIntro(arguments: ["-StackFakeProjectsIntro", "1"]))
        XCTAssertFalse(ProjectsIntroStoreFactory.forcesIntro(arguments: ["-StackFakeProjectsIntro", "NO"]))
        XCTAssertFalse(ProjectsIntroStoreFactory.forcesIntro(arguments: ["-StackFakeProjectsIntro"]))
        XCTAssertFalse(ProjectsIntroStoreFactory.forcesIntro(arguments: ["-StackFakeData", "YES"]))
        XCTAssertFalse(ProjectsIntroStoreFactory.forcesIntro(arguments: ["-StackFakeProjectsIntro", "YES", "-StackFakeProjectsIntro", "NO"]))
    }
}
