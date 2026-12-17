import XCTest
@testable import StackConnect

/// Now's widget layout and its store (plan `now-tab.md` §2, task A3).
final class NowWidgetLayoutTests: XCTestCase {

    // MARK: - Kinds

    func testOnlyTheCurrentSectionsAreAvailable() {
        XCTAssertEqual(NowWidgetKind.available, [.live, .attention, .numbers, .activity, .reviews, .releaseRadar, .betaFeedback, .expirations, .pipelinesHealth, .pullRequests, .realtime, .stability, .remoteConfig, .projectSpotlight])
        XCTAssertEqual(NowWidgetKind.allCases.count, 15, "Every kind of the plan is declared")
        for kind in NowWidgetKind.allCases where kind.section != nil {
            XCTAssertTrue(kind.isAvailable, "\(kind)")
        }
        for section in TodaySection.allCases {
            XCTAssertEqual(NowWidgetKind(section: section).section, section)
        }
    }

    func testListAndTargetKinds() {
        XCTAssertTrue(NowWidgetKind.live.isList)
        XCTAssertFalse(NowWidgetKind.numbers.isList, "A summary widget has no See all")
        XCTAssertTrue(NowWidgetKind.realtime.pinsTarget)
        XCTAssertFalse(NowWidgetKind.live.pinsTarget)
    }

    // MARK: - Default

    func testTheDefaultLayout() {
        let layout = NowWidgetLayout.makeDefault()

        XCTAssertEqual(layout.version, NowWidgetLayout.currentVersion)
        XCTAssertEqual(layout.kinds, [.live, .attention, .numbers, .activity, .reviews])
        XCTAssertEqual(Set(layout.widgets.map(\.id)).count, 5)
    }

    // MARK: - Codable

    func testRoundTrip() throws {
        var layout = NowWidgetLayout.makeDefault()
        layout.add(.realtime, target: .firebaseProject(accountId: "acc", projectId: "p1"))

        let decoded = try JSONDecoder().decode(NowWidgetLayout.self, from: JSONEncoder().encode(layout))

        XCTAssertEqual(decoded, layout)
    }

    func testAnUnknownKindIsDroppedOnDecodeAndTheRestIsKept() throws {
        let json = """
        {"version": 1, "widgets": [
          {"id": "\(UUID().uuidString)", "kind": "live"},
          {"id": "\(UUID().uuidString)", "kind": "weather"},
          {"id": "\(UUID().uuidString)", "kind": "reviews"}
        ]}
        """

        let layout = try JSONDecoder().decode(NowWidgetLayout.self, from: Data(json.utf8))

        XCTAssertEqual(layout.kinds, [.live, .reviews])
    }

    func testDuplicateKindsAreDroppedOnDecode() throws {
        let json = """
        {"version": 1, "widgets": [
          {"id": "\(UUID().uuidString)", "kind": "attention"},
          {"id": "\(UUID().uuidString)", "kind": "live"},
          {"id": "\(UUID().uuidString)", "kind": "attention"}
        ]}
        """

        let layout = try JSONDecoder().decode(NowWidgetLayout.self, from: Data(json.utf8))

        XCTAssertEqual(layout.kinds, [.attention, .live], "The first one stays")
    }

    // MARK: - Changes

    func testAddingAKindAlreadyOnNowChangesNothing() {
        var layout = NowWidgetLayout.makeDefault()

        XCTAssertFalse(layout.add(.live))
        XCTAssertEqual(layout.kinds, NowWidgetLayout.defaultKinds)
    }

    func testTargetPinningKindsAreOncePerTarget() {
        var layout = NowWidgetLayout(widgets: [])

        XCTAssertTrue(layout.add(.realtime, target: .firebaseProject(accountId: "acc", projectId: "a")))
        XCTAssertTrue(layout.add(.realtime, target: .firebaseProject(accountId: "acc", projectId: "b")))
        XCTAssertFalse(layout.add(.realtime, target: .firebaseProject(accountId: "acc", projectId: "a")))
        XCTAssertEqual(layout.kinds, [.realtime, .realtime])
    }

    func testRemoveAndMove() throws {
        var layout = NowWidgetLayout.makeDefault()
        let live = try XCTUnwrap(layout.widgets.first)
        let reviews = try XCTUnwrap(layout.widgets.last)

        XCTAssertTrue(layout.move(id: live.id, to: 4), "Live is not pinned")
        XCTAssertEqual(layout.kinds, [.attention, .numbers, .activity, .reviews, .live])
        XCTAssertTrue(layout.move(id: reviews.id, to: 0))
        XCTAssertEqual(layout.kinds, [.reviews, .attention, .numbers, .activity, .live])
        XCTAssertFalse(layout.move(id: reviews.id, to: 0), "Already there")

        XCTAssertTrue(layout.remove(id: live.id))
        XCTAssertFalse(layout.remove(id: live.id))
        XCTAssertEqual(layout.kinds, [.reviews, .attention, .numbers, .activity])
    }

    // MARK: - Store

    func testNothingStoredLoadsTheDefault() async {
        let store = NowWidgetLayoutStore(storage: MockPersistentStorable())

        let layout = await store.load()

        XCTAssertEqual(layout.kinds, NowWidgetLayout.defaultKinds)
    }

    func testTheStoreRoundTrips() async {
        let storage = MockPersistentStorable()
        let store = NowWidgetLayoutStore(storage: storage)
        var layout = NowWidgetLayout.makeDefault()
        layout.remove(id: layout.widgets[0].id)

        await store.save(layout)
        let loaded = await store.load()

        XCTAssertEqual(loaded, layout)
        XCTAssertEqual(NowWidgetLayoutStore.storageId, "now.widgetLayout")
    }

    func testAFailedReadGivesTheDefault() async throws {
        let storage = MockPersistentStorable()
        // Something unreadable as a layout under the same key.
        try await storage.save(Corrupt.NowWidgetLayout(version: "x"), id: NowWidgetLayoutStore.storageId)

        let layout = await NowWidgetLayoutStore(storage: storage).load()

        XCTAssertEqual(layout.kinds, NowWidgetLayout.defaultKinds)
    }

    func testAFailedWriteIsSwallowed() async {
        let storage = MockPersistentStorable()
        await storage.failSave(NowWidgetLayout.self)
        let store = NowWidgetLayoutStore(storage: storage)

        await store.save(NowWidgetLayout(widgets: []))

        let loaded = await store.load()
        XCTAssertEqual(loaded.kinds, NowWidgetLayout.defaultKinds)
    }
}

/// A type the mock storage files under the same name as the layout.
private enum Corrupt {
    struct NowWidgetLayout: Codable {
        let version: String
    }
}
