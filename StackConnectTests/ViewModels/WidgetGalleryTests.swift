import XCTest
@testable import StackConnect

/// Customize Widgets groups its gallery by account category: every widget
/// kind belongs to one, the sections follow a fixed order (Stores,
/// Analytics, Code), empty ones are hidden and flag-gated kinds stay out.
@MainActor
final class WidgetGalleryTests: XCTestCase {

    private var storage: MockPersistentStorable!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
    }

    override func tearDown() async throws {
        storage = nil
        try await super.tearDown()
    }

    private func makeHome(_ flags: FeatureFlags) -> HomeViewModel {
        HomeViewModel(storage: storage, keychain: MockKeyStorable(), preferences: MockKeyStorable(),
                      syncService: .shared, featureFlags: flags)
    }

    // MARK: - Kind → category

    func testEveryKindMapsToItsAccountCategory() {
        let expected: [HomeWidgetKind: AccountCategory] = [
            .inReview: .stores,
            .awaitingRelease: .stores,
            .recentReviews: .stores,
            .currentRelease: .stores,
            .ratingAllStores: .stores,
            .downloads: .stores,
            .playTracks: .stores,
            .testFlight: .stores,
            .projectApps: .stores,
            .firebaseRealtime: .growth,
            .firebaseActiveUsers: .growth,
            .firebaseStability: .growth,
            .crashesByRelease: .growth,
            .remoteConfig: .growth,
            .codeCI: .code,
            .runningPipelines: .code
        ]
        XCTAssertEqual(Set(expected.keys), Set(HomeWidgetKind.allCases), "Every kind is mapped")
        for kind in HomeWidgetKind.allCases {
            XCTAssertEqual(kind.category, expected[kind], "\(kind)")
        }
    }

    func testTheFirebaseProjectKindsAreAnalytics() {
        for kind in HomeWidgetKind.allCases where kind.requiresFirebaseProject || kind.readsFirebaseSnapshot {
            XCTAssertEqual(kind.category, .growth, "\(kind)")
        }
    }

    // MARK: - Grouping

    func testSectionsFollowTheCategoryOrderAndKeepTheKindsOrder() {
        let sections = WidgetGallery.sections(for: [.runningPipelines, .firebaseRealtime, .recentReviews, .inReview, .codeCI, .remoteConfig])

        XCTAssertEqual(sections.map(\.category), [.stores, .growth, .code])
        XCTAssertEqual(sections[0].kinds, [.recentReviews, .inReview])
        XCTAssertEqual(sections[1].kinds, [.firebaseRealtime, .remoteConfig])
        XCTAssertEqual(sections[2].kinds, [.runningPipelines, .codeCI])
    }

    func testEmptyCategoriesAreHidden() {
        XCTAssertEqual(WidgetGallery.sections(for: [.codeCI]).map(\.category), [.code])
        XCTAssertEqual(WidgetGallery.sections(for: [.inReview, .firebaseStability]).map(\.category), [.stores, .growth])
        XCTAssertTrue(WidgetGallery.sections(for: []).isEmpty)
    }

    func testTheAnalyticsSectionSplitsTheFirebaseProjectKinds() {
        let analytics = WidgetGallery.sections(for: [.firebaseRealtime, .remoteConfig, .firebaseStability, .crashesByRelease])[0]

        XCTAssertEqual(analytics.category, .growth)
        XCTAssertEqual(analytics.simpleKinds, [.remoteConfig, .crashesByRelease])
        XCTAssertEqual(analytics.firebaseProjectKinds, [.firebaseRealtime, .firebaseStability])
    }

    func testSectionTitlesAreNotEmpty() {
        for category in AccountCategory.allCases {
            XCTAssertFalse(category.widgetGalleryTitle.isEmpty, "\(category)")
        }
    }

    // MARK: - Home gallery and flags

    /// Regression: the Code section (Running Pipelines) was hidden unless
    /// flag `today` and a code host flag were ON.
    func testTheHomeGalleryOffersRunningPipelinesUnderCodeWithNoFlag() {
        let sut = makeHome(.testing([:]))
        for widget in sut.uiState.widgets {
            sut.removeWidget(id: widget.id)
        }

        let sections = WidgetGallery.sections(for: sut.availableWidgetKinds())

        XCTAssertEqual(sections.map(\.category), [.stores, .growth, .code])
        XCTAssertEqual(sections.last?.kinds, [.runningPipelines])
        XCTAssertFalse(sections.flatMap(\.kinds).contains(where: \.isProjectOnly), "Project-only kinds stay off the global Home")
    }

    func testTheHomeGalleryOffersRunningPipelinesUnderCodeWithTheFlagsOn() {
        let sut = makeHome(.testing([.today: true, .githubAccounts: true]))
        for widget in sut.uiState.widgets {
            sut.removeWidget(id: widget.id)
        }

        let sections = WidgetGallery.sections(for: sut.availableWidgetKinds())

        XCTAssertEqual(sections.map(\.category), [.stores, .growth, .code])
        XCTAssertEqual(sections.last?.kinds, [.runningPipelines])
    }

    func testTheHomeGalleryOffersRunningPipelinesUnderCodeWithTodayOff() {
        let sut = makeHome(.testing([.today: false, .azureDevOpsAccounts: true]))
        for widget in sut.uiState.widgets {
            sut.removeWidget(id: widget.id)
        }

        let sections = WidgetGallery.sections(for: sut.availableWidgetKinds())

        XCTAssertEqual(sections.map(\.category), [.stores, .growth, .code])
        XCTAssertEqual(sections.last?.kinds, [.runningPipelines])
    }
}
