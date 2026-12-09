import XCTest
@testable import StackConnect

@MainActor
final class ProjectWizardViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var store: MockProjectStore!
    private var catalog: MockFirebaseProjectCatalog!

    private let asc = AccountModel(id: "asc", name: "Acme Inc.", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Acme Play", providerType: .googlePlay)
    private let firebase = AccountModel(id: "fb", name: "Acme Firebase", providerType: .firebase)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        store = MockProjectStore()
        catalog = MockFirebaseProjectCatalog()
    }

    override func tearDown() async throws {
        storage = nil
        store = nil
        catalog = nil
        try await super.tearDown()
    }

    private func makeSUT(
        mode: ProjectWizardMode = .create,
        group: SuggestionGroup? = nil,
        featureFlags: FeatureFlags = .googlePlayOn
    ) -> ProjectWizardViewModel {
        ProjectWizardViewModel(
            mode: mode,
            group: group,
            store: store,
            candidates: ProjectLinkCandidatesLoader(storage: storage),
            firebaseCatalog: catalog,
            featureFlags: featureFlags
        )
    }

    /// Two App Store apps (one archived), one Play app, one Firebase account.
    private func seedAccounts() async throws {
        for account in [asc, play, firebase] {
            try await ProjectTestFixtures.seed(account, in: storage)
        }
        try await ProjectTestFixtures.seedApp(id: "1", name: "Stack", account: asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "2", name: "Clínica Vida", account: asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "3", name: "Old", account: asc, isArchived: true, in: storage)
        try await ProjectTestFixtures.seedPlayApps([ProjectTestFixtures.playApp("com.acme", title: "Acme")], account: play, in: storage)
        catalog.projectsByAccount["fb"] = [FirebaseCatalogProject(accountId: "fb", projectId: "acme-prod", displayName: "Acme Prod")]
    }

    // MARK: - Steps

    func testCreateGoesThroughIdentityLinksAndReview() async throws {
        try await seedAccounts()
        let sut = makeSUT()
        await sut.load()

        XCTAssertEqual(sut.uiState.step, .identity)
        XCTAssertFalse(sut.uiState.canContinue, "A name is required")
        sut.setStart(.empty)
        sut.uiState.name = "  Stack  "
        sut.uiState.color = .purple
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .links)

        sut.toggle(.appStoreApp(accountId: "asc", appId: "1"))
        sut.toggle(.appStoreApp(accountId: "asc", appId: "2"))
        sut.toggle(.firebaseProject(accountId: "fb", projectId: "acme-prod"))
        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .review)
        XCTAssertEqual(sut.uiState.selectedSections.map(\.service), [.appStore, .firebase])

        await sut.primaryAction()

        let projects = try await store.projects()
        let created = try XCTUnwrap(projects.first)
        XCTAssertEqual(created.name, "Stack")
        XCTAssertEqual(created.colorKey, .purple)
        XCTAssertEqual(created.links.map(\.item), [
            .appStoreApp(accountId: "asc", appId: "1"),
            .appStoreApp(accountId: "asc", appId: "2"),
            .firebaseProject(accountId: "fb", projectId: "acme-prod")
        ])
        XCTAssertEqual(sut.uiState.finishedProjectId, created.id)
        XCTAssertEqual(created.dashboard.map(\.kind), [.inReview, .awaitingRelease, .recentReviews, .firebaseStability],
                       "The default dashboard of its links")
    }

    func testAProjectCanBeCreatedWithoutLinks() async throws {
        let sut = makeSUT()
        await sut.load()
        sut.uiState.name = "Empty"
        await sut.primaryAction()
        await sut.primaryAction()
        await sut.primaryAction()

        let projects = try await store.projects()
        XCTAssertEqual(projects.map(\.name), ["Empty"])
        XCTAssertTrue(projects[0].links.isEmpty)
        XCTAssertTrue(projects[0].dashboard.isEmpty, "Nothing to feed a widget")
    }

    func testBackReturnsToThePreviousStepAndKeepsTheSelection() async throws {
        try await seedAccounts()
        let sut = makeSUT()
        await sut.load()
        sut.setStart(.empty)
        sut.uiState.name = "P"
        await sut.primaryAction()
        sut.toggle(.appStoreApp(accountId: "asc", appId: "1"))

        sut.goBack()

        XCTAssertEqual(sut.uiState.step, .identity)
        XCTAssertFalse(sut.uiState.canGoBack)
        XCTAssertEqual(sut.uiState.selection, [.appStoreApp(accountId: "asc", appId: "1")])
        XCTAssertEqual(sut.uiState.progress, 1.0 / 3.0, accuracy: 0.001)
    }

    func testCreateFailureShowsAnErrorAndStays() async throws {
        await store.failWrites()
        let sut = makeSUT()
        await sut.load()
        sut.uiState.name = "P"
        await sut.primaryAction()
        await sut.primaryAction()

        await sut.primaryAction()

        XCTAssertEqual(sut.uiState.step, .review)
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertNil(sut.uiState.finishedProjectId)
        XCTAssertFalse(sut.uiState.isSaving)
    }

    // MARK: - Linking step

    func testCandidatesAreGroupedByServiceAndAccountWithoutArchivedApps() async throws {
        try await seedAccounts()
        let sut = makeSUT()

        await sut.load()

        let sections = sut.uiState.sections
        XCTAssertEqual(sections.map(\.service), [.appStore, .googlePlay, .firebase])
        XCTAssertEqual(sections[0].title, "App Store Connect · Acme Inc.")
        XCTAssertEqual(sections[0].candidates.map(\.title), ["Clínica Vida", "Stack"])
        XCTAssertEqual(sections[1].candidates.map(\.item), [.googlePlayApp(accountId: "play", packageName: "com.acme")])
        XCTAssertEqual(sections[2].candidates.map(\.title), ["Acme Prod"], "Firebase projects load live")
        XCTAssertFalse(sections[2].isLoading)
        XCTAssertEqual(catalog.requestedAccountIds, ["fb"])
    }

    func testAnyNumberOfItemsPerServiceAndToggleOff() async throws {
        try await seedAccounts()
        let sut = makeSUT()
        await sut.load()

        sut.toggle(.appStoreApp(accountId: "asc", appId: "1"))
        sut.toggle(.appStoreApp(accountId: "asc", appId: "2"))
        sut.toggle(.appStoreApp(accountId: "asc", appId: "1"))

        XCTAssertEqual(sut.uiState.selection, [.appStoreApp(accountId: "asc", appId: "2")])
    }

    func testFirebaseFailureShowsOnItsSectionOnly() async throws {
        try await seedAccounts()
        catalog.failingAccountIds = ["fb"]
        let sut = makeSUT()

        await sut.load()

        let section = try XCTUnwrap(sut.uiState.sections.first { $0.service == .firebase })
        XCTAssertNotNil(section.errorMessage)
        XCTAssertTrue(section.candidates.isEmpty)
        XCTAssertEqual(sut.uiState.sections.first?.candidates.count, 2)
    }

    func testSearchMatchesNamesAndIdentifiers() async throws {
        try await seedAccounts()
        let sut = makeSUT()
        await sut.load()

        sut.uiState.searchText = "com.acme"

        XCTAssertEqual(sut.uiState.filteredSections.map(\.service), [.googlePlay])
    }

    // MARK: - Add links mode

    func testAddLinksShowsLinkedItemsAsDisabledAndAddsTheRest() async throws {
        try await seedAccounts()
        let existing = ProjectModel(name: "P", links: [ProjectLink(item: .appStoreApp(accountId: "asc", appId: "1"))])
        await store.seed(existing)
        let sut = makeSUT(mode: .addLinks(projectId: existing.id))

        await sut.load()

        XCTAssertEqual(sut.uiState.step, .links)
        XCTAssertEqual(sut.uiState.steps, [.links])
        XCTAssertFalse(sut.uiState.canGoBack)
        XCTAssertFalse(sut.uiState.canContinue, "Nothing picked yet")
        XCTAssertEqual(sut.uiState.primaryTitle, String(localized: "Link"), "Regression: no \"Link 0 Items\"")
        sut.toggle(.appStoreApp(accountId: "asc", appId: "1"))
        XCTAssertTrue(sut.uiState.selection.isEmpty, "Already linked items can't be picked")

        sut.toggle(.googlePlayApp(accountId: "play", packageName: "com.acme"))
        XCTAssertEqual(sut.uiState.primaryTitle, String(localized: "Link \(1) Items"))
        await sut.primaryAction()

        let stored = try await store.project(id: existing.id)
        XCTAssertEqual(stored?.links.map(\.item), [
            .appStoreApp(accountId: "asc", appId: "1"),
            .googlePlayApp(accountId: "play", packageName: "com.acme")
        ])
        XCTAssertEqual(sut.uiState.finishedProjectId, existing.id)
    }

    // MARK: - Start from an app (suggestions)

    private let stackApp = LinkedItemRef.appStoreApp(accountId: "asc", appId: "s1")
    private let stackHml = LinkedItemRef.appStoreApp(accountId: "asc", appId: "s2")
    private let stackPlay = LinkedItemRef.googlePlayApp(accountId: "play", packageName: "com.stack.app")
    private let stackFirebase = LinkedItemRef.firebaseProject(accountId: "fb", projectId: "stack-prod")
    private let otherApp = LinkedItemRef.appStoreApp(accountId: "asc", appId: "o1")

    /// Stack on both stores plus its homologation build, a Firebase project
    /// registering its bundle ID (apps loaded live) and an unrelated app.
    private func seedStackProduct() async throws {
        for account in [asc, play, firebase] {
            try await ProjectTestFixtures.seed(account, in: storage)
        }
        try await ProjectTestFixtures.seedApp(id: "s1", name: "Stack", bundleId: "com.stack.app", account: asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "s2", name: "Stack HML", bundleId: "com.stack.app.hml", account: asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "o1", name: "Ledger", bundleId: "com.ledger", account: asc, in: storage)
        try await ProjectTestFixtures.seedPlayApps([ProjectTestFixtures.playApp("com.stack.app", title: "Stack")], account: play, in: storage)
        catalog.projectsByAccount["fb"] = [
            FirebaseCatalogProject(accountId: "fb", projectId: "stack-prod", displayName: "Backend"),
            FirebaseCatalogProject(accountId: "fb", projectId: "ledger-prod", displayName: "Books")
        ]
        catalog.appsByProject["stack-prod"] = [FirebaseCatalogApp(appId: "1:1:ios:1", displayName: "Stack iOS", identifier: "com.stack.app")]
        catalog.appsByProject["ledger-prod"] = [FirebaseCatalogApp(appId: "1:2:ios:1", displayName: "Books iOS", identifier: "com.books")]
    }

    func testStartingFromAnAppIsTheDefaultAndNeedsAnApp() async throws {
        try await seedStackProduct()
        let sut = makeSUT()
        await sut.load()

        XCTAssertTrue(sut.uiState.showsStartChoice)
        XCTAssertEqual(sut.uiState.start, .app)
        XCTAssertEqual(sut.uiState.originSections.map(\.service), [.appStore, .googlePlay])
        sut.uiState.name = "Anything"
        XCTAssertFalse(sut.uiState.canContinue, "An app to start from is needed")

        sut.setStart(.empty)

        XCTAssertTrue(sut.uiState.canContinue, "An empty project needs a name only")
    }

    func testWithoutStoreAppsThereIsNoStartChoice() async throws {
        try await ProjectTestFixtures.seed(firebase, in: storage)
        let sut = makeSUT()
        await sut.load()

        XCTAssertFalse(sut.uiState.showsStartChoice)
        sut.uiState.name = "P"
        XCTAssertTrue(sut.uiState.canContinue)
    }

    func testStartingFromAnAppPrefillsTheNameAndPreselectsExactMatches() async throws {
        try await seedStackProduct()
        let sut = makeSUT()
        await sut.load()

        await sut.selectOrigin(stackApp)

        XCTAssertEqual(sut.uiState.name, "Stack", "The app's name")
        XCTAssertTrue(sut.uiState.canContinue)
        XCTAssertFalse(sut.uiState.isLoadingSuggestions)
        XCTAssertEqual(sut.uiState.suggestions.map(\.item), [stackApp, stackPlay, stackFirebase, stackHml])
        XCTAssertEqual(sut.uiState.suggestions.map(\.reason), [.origin, .samePackage, .bundleRegisteredInFirebase, .variantOfSameApp])
        XCTAssertEqual(sut.uiState.selection, [stackApp, stackPlay, stackFirebase], "Exact matches checked, the variant not")
        XCTAssertEqual(catalog.requestedAppsProjectIds, [["ledger-prod", "stack-prod"]], "Firebase apps load live, once")

        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.step, .links)
        XCTAssertTrue(sut.uiState.showsSuggestions)
        await sut.primaryAction()
        await sut.primaryAction()

        let projects = try await store.projects()
        let created = try XCTUnwrap(projects.first)
        XCTAssertEqual(created.name, "Stack")
        XCTAssertEqual(created.links.map(\.item), [stackApp, stackPlay, stackFirebase])
    }

    func testAFirebaseFailureLeavesTheOtherSuggestions() async throws {
        try await seedStackProduct()
        catalog.failingAppsAccountIds = ["fb"]
        let sut = makeSUT()
        await sut.load()

        await sut.selectOrigin(stackApp)

        XCTAssertFalse(sut.uiState.isLoadingSuggestions, "Never stuck loading")
        XCTAssertEqual(sut.uiState.suggestions.map(\.item), [stackApp, stackPlay, stackHml], "No Firebase match without its apps")
        XCTAssertEqual(sut.uiState.selection, [stackApp, stackPlay])
    }

    func testChangingTheAppReplacesItsSuggestionsButKeepsTheUserPicks() async throws {
        try await seedStackProduct()
        let sut = makeSUT()
        await sut.load()
        await sut.selectOrigin(stackApp)
        sut.toggle(stackHml)
        sut.toggle(stackPlay)
        sut.toggle(stackPlay)

        await sut.selectOrigin(otherApp)

        XCTAssertEqual(sut.uiState.name, "Ledger", "The prefilled name follows the app")
        XCTAssertEqual(sut.uiState.suggestions.map(\.item), [otherApp])
        XCTAssertEqual(sut.uiState.selection, [stackHml, stackPlay, otherApp],
                       "Items the user picked stay; the previous app's automatic picks go")
    }

    func testATypedNameIsNotReplaced() async throws {
        try await seedStackProduct()
        let sut = makeSUT()
        await sut.load()
        sut.uiState.name = "My Product"

        await sut.selectOrigin(stackApp)

        XCTAssertEqual(sut.uiState.name, "My Product")
    }

    func testSelectingTheSameAppAgainKeepsTheUserChoices() async throws {
        try await seedStackProduct()
        let sut = makeSUT()
        await sut.load()
        await sut.selectOrigin(stackApp)

        sut.toggle(stackPlay)
        await sut.selectOrigin(stackApp)

        XCTAssertFalse(sut.uiState.selection.contains(stackPlay), "Selecting the same app again changes nothing")
    }

    func testEmptyProjectDropsTheSuggestions() async throws {
        try await seedStackProduct()
        let sut = makeSUT()
        await sut.load()
        await sut.selectOrigin(stackApp)

        sut.setStart(.empty)

        XCTAssertNil(sut.uiState.origin)
        XCTAssertTrue(sut.uiState.suggestions.isEmpty)
        XCTAssertTrue(sut.uiState.selection.isEmpty)
        XCTAssertFalse(sut.uiState.showsSuggestions)
        XCTAssertEqual(sut.uiState.name, "Stack", "The name stays")
    }

    func testAGroupPrefillsTheWizard() async throws {
        try await seedStackProduct()
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [AppModel(id: "s1", name: "Stack", bundleId: "com.stack.app", accountId: "asc"),
                                  AppModel(id: "s2", name: "Stack HML", bundleId: "com.stack.app.hml", accountId: "asc")]
        inventory.googlePlayApps = [.init(accountId: "play", app: ProjectTestFixtures.playApp("com.stack.app", title: "Stack"))]
        let group = try XCTUnwrap(ProjectSuggestionEngine.unlinkedGroups(in: inventory, existingProjects: []).first)
        let sut = makeSUT(group: group)

        XCTAssertEqual(sut.uiState.name, "Stack")
        XCTAssertEqual(sut.uiState.origin, stackApp)
        XCTAssertEqual(sut.uiState.selection, [stackApp, stackPlay])
        await sut.load()
        XCTAssertTrue(sut.uiState.canContinue)

        await sut.primaryAction()
        XCTAssertEqual(sut.uiState.suggestions.map(\.item), [stackApp, stackPlay, stackHml])
        await sut.primaryAction()
        await sut.primaryAction()

        let projects = try await store.projects()
        let created = try XCTUnwrap(projects.first)
        XCTAssertEqual(created.links.map(\.item), [stackApp, stackPlay])
    }

    // MARK: - Google Play copy (App Review guideline 2.3.10)

    func testWithGooglePlayHiddenTheCopyNeverNamesGooglePlay() async throws {
        // Regression: the "Start from" option and the no-account message
        // named Google Play while `googlePlayAccounts` was OFF and no Google
        // Play account was stored.
        try await ProjectTestFixtures.seed(asc, in: storage)
        let sut = makeSUT(featureFlags: .googlePlayOff)
        XCTAssertFalse(sut.uiState.showsGooglePlay, "Before loading, the flag alone decides")

        await sut.load()

        XCTAssertFalse(sut.uiState.showsGooglePlay)
        XCTAssertEqual(sut.uiState.startTitle(.app), "An App Store app")
        XCTAssertFalse(sut.uiState.startTitle(.app).contains("Google Play"))
        XCTAssertEqual(sut.uiState.noAccountsMessage,
                       "Connect an App Store Connect or Firebase account first: a project links items from your accounts.")
        XCTAssertFalse(sut.uiState.noAccountsMessage.contains("Google Play"))
    }

    func testWithoutAnyAccountAndGooglePlayHiddenTheEmptyLinkingStepOmitsGooglePlay() async {
        let sut = makeSUT(featureFlags: .googlePlayOff)
        await sut.load()

        XCTAssertTrue(sut.uiState.sections.isEmpty)
        XCTAssertFalse(sut.uiState.noAccountsMessage.contains("Google Play"))
    }

    func testWithTheGooglePlayFlagOnTheCopyNamesGooglePlay() async {
        let sut = makeSUT(featureFlags: .googlePlayOn)
        XCTAssertTrue(sut.uiState.showsGooglePlay)

        await sut.load()

        XCTAssertTrue(sut.uiState.showsGooglePlay)
        XCTAssertEqual(sut.uiState.startTitle(.app), "An App Store or Google Play app")
        XCTAssertEqual(sut.uiState.noAccountsMessage,
                       "Connect an App Store Connect, Google Play or Firebase account first: a project links items from your accounts.")
    }

    func testAStoredGooglePlayAccountShowsGooglePlayWithTheFlagOff() async throws {
        try await ProjectTestFixtures.seed(play, in: storage)
        let sut = makeSUT(featureFlags: .googlePlayOff)

        await sut.load()

        XCTAssertTrue(sut.uiState.showsGooglePlay)
        XCTAssertTrue(sut.uiState.startTitle(.app).contains("Google Play"))
        XCTAssertTrue(sut.uiState.noAccountsMessage.contains("Google Play"))
    }

    func testTheEmptyStartOptionIsTheSameEitherWay() {
        XCTAssertEqual(ProjectWizardStart.empty.title(showsGooglePlay: true),
                       ProjectWizardStart.empty.title(showsGooglePlay: false))
    }
}
