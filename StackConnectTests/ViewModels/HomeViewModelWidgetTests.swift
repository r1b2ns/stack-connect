import XCTest
@testable import StackConnect

@MainActor
final class HomeViewModelWidgetTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var preferences: MockKeyStorable!
    private var sut: HomeViewModel!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        preferences = MockKeyStorable()
        sut = HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: preferences,
            syncService: .shared,
            featureFlags: .googlePlayOn
        )
    }

    override func tearDown() async throws {
        sut = nil
        preferences = nil
        storage = nil
        try await super.tearDown()
    }

    // MARK: - Defaults

    private func makeSUT(featureFlags: FeatureFlags) -> HomeViewModel {
        HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: preferences,
            syncService: .shared,
            featureFlags: featureFlags
        )
    }

    /// Regression: `googlePlayAccounts` OFF only gates new accounts; a stored
    /// Google Play account still counts in the Home's Accounts summary.
    func testSummaryCountsAStoredGooglePlayAccountWithTheFlagOff() async throws {
        let play = AccountModel(id: "play", name: "Play", providerType: .googlePlay)
        try await storage.save(play, id: play.id)
        let viewModel = makeSUT(featureFlags: .googlePlayOff)

        await viewModel.loadDashboard()

        XCTAssertEqual(viewModel.uiState.accountsSummary.total, 1)
        XCTAssertEqual(viewModel.uiState.accountsSummary.providers.map(\.provider), [.googlePlay])
    }

    func testSummaryHasNoGooglePlayWithoutGooglePlayAccounts() async throws {
        let apple = AccountModel(id: "asc", name: "ASC", providerType: .apple)
        try await storage.save(apple, id: apple.id)

        for flags in [FeatureFlags.googlePlayOff, .googlePlayOn] {
            let viewModel = makeSUT(featureFlags: flags)
            await viewModel.loadDashboard()
            XCTAssertEqual(viewModel.uiState.accountsSummary.providers.map(\.provider), [.apple])
        }
    }

    func testDefaultsToNoWidgetsOnFreshInstall() {
        XCTAssertEqual(sut.uiState.widgets.count, HomeWidgetRegistry.defaultConfigurations.count)
        XCTAssertTrue(sut.uiState.widgets.isEmpty)
    }

    func testLoadsConfigurationsFromPreferences() {
        let stored = [
            HomeWidgetConfiguration(kind: .recentReviews, size: .compact)
        ]
        preferences.setObject(stored, forKey: "home.widget.configurations")

        let viewModel = HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: preferences,
            syncService: .shared
        )

        XCTAssertEqual(viewModel.uiState.widgets.count, 1)
        XCTAssertEqual(viewModel.uiState.widgets.first?.configuration.size, .compact)
    }

    // MARK: - Add

    func testAddWidgetAppendsAndPersists() {
        sut.addWidget(.recentReviews)

        XCTAssertEqual(sut.uiState.widgets.count, 1)
        XCTAssertEqual(sut.uiState.widgets.first?.kind, .recentReviews)
        let stored: [HomeWidgetConfiguration]? = preferences.object(forKey: "home.widget.configurations")
        XCTAssertEqual(stored?.first?.kind, .recentReviews)
    }

    func testAddWidgetDoesNotDuplicateExistingKind() {
        sut.addWidget(.recentReviews)
        let countAfterFirstAdd = sut.uiState.widgets.count

        sut.addWidget(.recentReviews)

        XCTAssertEqual(sut.uiState.widgets.count, countAfterFirstAdd)
    }

    // MARK: - Remove

    func testRemoveWidgetTakesIdAndPersists() {
        sut.addWidget(.inReview)
        guard let widget = sut.uiState.widgets.first else {
            return XCTFail("Expected an added widget")
        }
        let id = widget.id

        sut.removeWidget(id: id)

        XCTAssertTrue(sut.uiState.widgets.isEmpty)
        let stored: [HomeWidgetConfiguration]? = preferences.object(forKey: "home.widget.configurations")
        XCTAssertEqual(stored?.count, 0)
    }

    // MARK: - Move

    func testMoveWidgetsReordersAndPersists() {
        sut.addWidget(.recentReviews)
        sut.addWidget(.inReview)

        sut.moveWidgets(from: IndexSet(integer: 1), to: 0)

        XCTAssertEqual(sut.uiState.widgets.first?.kind, .inReview)
        let stored: [HomeWidgetConfiguration]? = preferences.object(forKey: "home.widget.configurations")
        XCTAssertEqual(stored?.first?.kind, .inReview)
    }

    // MARK: - Available

    func testAvailableWidgetKindsExcludesActive() {
        let available = sut.availableWidgetKinds()
        let active = sut.uiState.widgets.map { $0.kind }
        for kind in active {
            XCTAssertFalse(available.contains(kind))
        }
    }

    func testAvailableWidgetKindsIncludesEverythingWhenEmpty() {
        for widget in sut.uiState.widgets {
            sut.removeWidget(id: widget.id)
        }
        // Flag `today` is OFF here: Running Pipelines is not offered.
        XCTAssertEqual(Set(sut.availableWidgetKinds()),
                       Set(HomeWidgetKind.allCases.filter { !$0.isProjectOnly && $0 != .runningPipelines }))
        XCTAssertFalse(sut.availableWidgetKinds().contains(.currentRelease), "Project-only kinds stay off the global Home")
    }

    func testAddWidgetIgnoresProjectOnlyKinds() {
        let before = sut.uiState.widgets.count
        sut.addWidget(.projectApps)
        XCTAssertEqual(sut.uiState.widgets.count, before)
    }
}
