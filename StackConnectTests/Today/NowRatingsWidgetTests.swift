import XCTest
@testable import StackConnect

/// Ratings (plan `now-tab.md` §6.2, D10): the average of the synced reviews
/// of both stores with their count and their 5★…1★ spread. The title, the
/// number and every star row open All reviews (Q15: no star filter exists
/// there, so none is applied).
@MainActor
final class NowRatingsWidgetTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
    }

    func testTheAverageCountAndSpreadOfTheReviews() throws {
        let summary = NowRatingsSummary(ratings: [5, 5, 5, 4, 1, 0, 9])

        XCTAssertEqual(summary.count, 5, "Ratings outside 1…5 are left out")
        XCTAssertEqual(try XCTUnwrap(summary.average), 4.0, accuracy: 0.001)
        XCTAssertEqual(summary.share(of: 5), 0.6, accuracy: 0.001)
        XCTAssertEqual(summary.share(of: 3), 0)
        XCTAssertEqual(summary.share(of: 6), 0)
    }

    func testWithoutReviewsTheWidgetIsEmpty() {
        let summary = NowRatingsSummary(ratings: [])
        XCTAssertNil(summary.average)
        XCTAssertEqual(NowWidgetData().body(for: NowWidgetConfiguration(kind: .ratings))?.isEmpty, true)
    }

    func testTheDataReaderAveragesTheSyncedReviews() async throws {
        let account = F.account("acc")
        try await storage.save(account, id: account.id)
        let app = AppModel(id: "r1", name: "Orbit", bundleId: "com.acme.orbit", platform: "IOS", accountId: "acc")
        try await storage.save(app, id: app.id)
        for (index, rating) in [5, 3].enumerated() {
            var review = CustomerReviewModel(id: "rev\(index)", rating: rating, body: "Body", createdDate: F.now)
            review.appId = "r1"
            try await storage.save(review, id: "review.r1.rev\(index)")
        }

        let data = await NowWidgetDataReader(storage: storage, featureFlags: .testing([:]), snapshot: { nil })
            .read(context: TodayContext(now: F.now, accounts: [account.id: account]))

        XCTAssertEqual(data.ratings.count, 2)
        XCTAssertEqual(data.ratings.average, 4)
    }

    func testOnNowTheTitleTheNumberAndAStarRowOpenAllReviews() async throws {
        var data = NowWidgetData(connectedProviders: [.apple])
        data.ratings = NowRatingsSummary(ratings: [5, 4])
        try await storage.save(NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .ratings)]), id: NowWidgetLayoutStore.storageId)
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(data), now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        let widget = try XCTUnwrap(sut.uiState.widgets.first)

        XCTAssertNil(widget.subtitle)
        XCTAssertEqual(sut.openHeader(widget), .allReviews)
        XCTAssertEqual(sut.openSummary(widget, element: .heroValue), .allReviews)
        XCTAssertEqual(sut.openSummary(widget, element: .heroRow), .allReviews)

        let events = analytics.actions(of: .nowWidgetTap)
        XCTAssertEqual(events.map { $0.parameters[AnalyticsParameterKey.element] }, [.string("header"), .string("hero_value"), .string("hero_row")])
        XCTAssertEqual(events.first?.parameters[AnalyticsParameterKey.widget], .string("ratings"))
        XCTAssertEqual(events.first?.parameters[AnalyticsParameterKey.destination], .string("all_reviews"))
    }

    func testTheGalleryOffersItUnderStoresOrToConnectAStore() throws {
        let connected = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: NowWidgetData(connectedProviders: [.googlePlay]))
        XCTAssertEqual(connected.first { $0.group == .stores }?.entries.map(\.kind), [.releaseRadar, .ratings, .betaFeedback, .expirations])

        let none = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: NowWidgetData(connectedProviders: [.github]))
        let entry = try XCTUnwrap(none.flatMap(\.entries).first { $0.kind == .ratings })
        XCTAssertEqual(entry.action, .connect)
    }

    func testEveryKindHasAFixedSnakeCaseAnalyticsValue() {
        let values = NowWidgetKind.allCases.map(\.analyticsValue)
        XCTAssertEqual(Set(values).count, values.count)
        for value in values {
            XCTAssertNotNil(value.range(of: "^[a-z][a-z_]*$", options: .regularExpression), value)
        }
        XCTAssertEqual(values, ["live", "attention", "numbers", "activity", "reviews", "release_radar", "ratings", "beta_feedback",
                                "expirations", "pipelines_health", "pull_requests", "realtime", "stability", "remote_config",
                                "project_spotlight"])
    }
}
