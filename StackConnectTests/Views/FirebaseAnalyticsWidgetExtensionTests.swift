import XCTest
import SwiftUI
import WidgetKit
import StackCore

/// The Firebase Analytics home-screen widgets' data (compiled from the
/// extension into the tests): the project picker's options come from the
/// app's snapshot only, and each configuration resolves to what it draws.
@MainActor
final class FirebaseAnalyticsWidgetExtensionTests: XCTestCase {

    private var directory: URL!
    private var previousOverride: URL?

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FirebaseAnalyticsWidgetExtensionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        previousOverride = FirebaseAnalyticsWidgetSnapshotStore.directoryOverride
        FirebaseAnalyticsWidgetSnapshotStore.directoryOverride = directory
    }

    override func tearDownWithError() throws {
        FirebaseAnalyticsWidgetSnapshotStore.directoryOverride = previousOverride
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    private static let metrics = FirebaseAnalyticsWidgetMetrics(
        updatedAt: Date(timeIntervalSince1970: 1_800_000_000), realtimeTotal: 412,
        realtimePerMinute: (0..<30).map { 20 + $0 % 7 }, dau: 1_436, wau: 6_210, mau: 15_870,
        dauSeries: (0..<30).map { 1_200 + $0 * 9 }, crashFreeRate: 0.9962
    )

    private static let trailhead = FirebaseAnalyticsWidgetProject(
        accountId: "fb", projectId: "trailhead", displayName: "Trailhead", accountName: "Northwind",
        deepLink: "stackconnect://analytics/fb/trailhead", metrics: metrics
    )
    private static let mosaic = FirebaseAnalyticsWidgetProject(
        accountId: "fb", projectId: "mosaic", displayName: "Mosaic Notes", accountName: "Northwind",
        deepLink: "stackconnect://analytics/fb/mosaic"
    )

    private static let snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1, projects: [mosaic, trailhead])

    // MARK: - Entity query

    func testTheQueryOffersTheSnapshotsProjects() async throws {
        try FirebaseAnalyticsWidgetSnapshotStore.save(Self.snapshot)
        let query = FirebaseProjectEntityQuery()

        let suggested = try await query.suggestedEntities()
        let picked = try await query.entities(for: [Self.trailhead.id, "fb|gone"])
        let fallback = await query.defaultResult()

        XCTAssertEqual(suggested.map(\.id), [Self.mosaic.id, Self.trailhead.id])
        XCTAssertEqual(suggested.map(\.name), ["Mosaic Notes", "Trailhead"])
        XCTAssertEqual(suggested.first?.accountName, "Northwind")
        XCTAssertEqual(picked.map(\.id), [Self.trailhead.id], "a project the app no longer lists isn't returned")
        XCTAssertEqual(fallback?.id, Self.mosaic.id)
    }

    func testWithoutASnapshotTheQueryOffersNothing() async throws {
        let suggested = try await FirebaseProjectEntityQuery().suggestedEntities()
        let fallback = await FirebaseProjectEntityQuery().defaultResult()

        XCTAssertTrue(suggested.isEmpty)
        XCTAssertNil(fallback)
    }

    // MARK: - State

    func testStates() {
        let picked = FirebaseProjectEntity(Self.trailhead)
        XCTAssertEqual(FirebaseAnalyticsWidgetState.resolve(snapshot: nil, entity: picked), .noSnapshot)
        XCTAssertEqual(FirebaseAnalyticsWidgetState.resolve(
            snapshot: FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 0, projects: []), entity: picked), .noAccount)
        XCTAssertEqual(FirebaseAnalyticsWidgetState.resolve(snapshot: Self.snapshot, entity: nil), .notChosen)
        XCTAssertEqual(FirebaseAnalyticsWidgetState.resolve(snapshot: Self.snapshot, entity: FirebaseProjectEntity(id: "fb|gone", name: "Gone", accountName: nil)),
                       .unavailable(name: "Gone"))
        XCTAssertEqual(FirebaseAnalyticsWidgetState.resolve(snapshot: Self.snapshot, entity: FirebaseProjectEntity(Self.mosaic)), .noData(Self.mosaic))
        XCTAssertEqual(FirebaseAnalyticsWidgetState.resolve(snapshot: Self.snapshot, entity: picked), .ready(Self.trailhead, Self.metrics))
    }

    func testTapsOpenTheProjectsDashboardMarkedAsAWidgetTap() {
        let ready = FirebaseAnalyticsWidgetState.ready(Self.trailhead, Self.metrics)
        XCTAssertEqual(ready.url?.absoluteString, "stackconnect://analytics/fb/trailhead?source=widget")
        XCTAssertEqual(FirebaseAnalyticsWidgetState.noData(Self.mosaic).url?.absoluteString, "stackconnect://analytics/fb/mosaic?source=widget")
        XCTAssertEqual(FirebaseAnalyticsWidgetState.noAccount.url, WidgetLinkSource.connectAccountURL)
        XCTAssertEqual(FirebaseAnalyticsWidgetState.notChosen.url?.absoluteString, "stackconnect://home?source=widget")
    }

    func testNeedsAccessComesFromTheSnapshot() {
        var project = Self.mosaic
        project.needsAccess = true
        XCTAssertTrue(FirebaseAnalyticsWidgetState.noData(project).needsAccess)
        XCTAssertFalse(FirebaseAnalyticsWidgetState.noData(Self.mosaic).needsAccess)
    }

    // MARK: - Rendering

    /// Every widget, family and state draws something (no baseline compared).
    func testEveryWidgetRendersInEveryFamilyAndState() throws {
        let states: [FirebaseAnalyticsWidgetState] = [
            .ready(Self.trailhead, Self.metrics), .noData(Self.mosaic), .noAccount, .notChosen, .noSnapshot, .unavailable(name: "Gone")
        ]
        for metric in FirebaseWidgetMetric.allCases {
            for (family, size) in [(WidgetFamily.systemSmall, CGSize(width: 170, height: 170)), (.systemMedium, CGSize(width: 364, height: 170))] {
                for state in states {
                    let view = FirebaseAnalyticsWidgetView(metric: metric, family: family, state: state)
                        .padding(16)
                        .frame(width: size.width, height: size.height)
                    let renderer = ImageRenderer(content: view)
                    XCTAssertNotNil(renderer.uiImage, "\(metric) \(family) \(state)")
                }
            }
        }
    }
}
