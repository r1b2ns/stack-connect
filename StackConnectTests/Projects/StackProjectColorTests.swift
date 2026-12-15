import XCTest
@testable import StackConnect

/// A project's color (picked in the onboarding): stored as a palette key,
/// optional for projects saved before colors existed.
final class StackProjectColorTests: XCTestCase {

    func testAProjectWithoutColorDecodesWithNone() throws {
        let json = #"{"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3301","name":"Old","items":[],"createdAt":0,"sortIndex":0}"#

        let project = try JSONDecoder().decode(StackProject.self, from: Data(json.utf8))

        XCTAssertNil(project.color)
    }

    func testAnUnknownColorKeyDecodesAsNone() throws {
        let json = #"{"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3301","name":"New","items":[],"createdAt":0,"sortIndex":0,"color":"teal"}"#

        let project = try JSONDecoder().decode(StackProject.self, from: Data(json.utf8))

        XCTAssertNil(project.color, "A color from a newer version doesn't break the project")
        XCTAssertEqual(project.name, "New")
    }

    func testTheColorRoundTrips() throws {
        let project = StackProject(name: "Checkout", color: .purple)

        let decoded = try JSONDecoder().decode(StackProject.self, from: JSONEncoder().encode(project))

        XCTAssertEqual(decoded.color, .purple)
        XCTAssertEqual(decoded, project)
    }

    // MARK: Description

    func testAProjectWithoutDescriptionDecodesWithNone() throws {
        let json = #"{"id":"3F2504E0-4F89-11D3-9A0C-0305E82C3301","name":"Old","items":[],"createdAt":0,"sortIndex":0,"color":"green"}"#

        let project = try JSONDecoder().decode(StackProject.self, from: Data(json.utf8))

        XCTAssertNil(project.description, "Projects saved before descriptions keep decoding")
        XCTAssertEqual(project.name, "Old")
        XCTAssertEqual(project.color, .green)
    }

    func testTheDescriptionRoundTrips() throws {
        let project = StackProject(name: "Checkout", items: [StackProjectFixtures.iosItem], color: .orange,
                                   description: "Payments for the web store.")

        let data = try JSONEncoder().encode(project)
        let decoded = try JSONDecoder().decode(StackProject.self, from: data)

        XCTAssertEqual(decoded, project)
        XCTAssertEqual(decoded.description, "Payments for the web store.")
        let plain = try JSONDecoder().decode(StackProject.self, from: JSONEncoder().encode(StackProject(name: "Plain")))
        XCTAssertNil(plain.description)
    }

    func testTheStoreTrimsTheDescriptionAndSavesBlankAsNil() async throws {
        let store = StackProjectStore(storage: MockPersistentStorable(), notificationCenter: NotificationCenter())

        let described = try await store.create(name: "Checkout", description: "  For payments \n", color: nil, items: [])
        let blank = try await store.create(name: "Loyalty", description: "   ", color: nil, items: [])
        let updated = try await store.update(id: described.id, name: "Checkout", description: "", items: [])

        XCTAssertEqual(described.description, "For payments")
        XCTAssertNil(blank.description)
        XCTAssertNil(updated.description, "Cleared by an update")
    }

    // MARK: Name limit

    func testTheStoreCutsANameOverTheLimit() async throws {
        let store = StackProjectStore(storage: MockPersistentStorable(), notificationCenter: NotificationCenter())
        let long = String(repeating: "x", count: 55)

        let created = try await store.create(name: long, items: [])
        let updated = try await store.update(id: created.id, name: "  " + String(repeating: "y", count: 41), description: nil, items: [])

        XCTAssertEqual(created.name.count, StackProject.maxNameLength)
        XCTAssertEqual(updated.name, String(repeating: "y", count: 40))
    }

    func testAnOldLongNameStillLoadsAndIsKeptUntilEdited() async throws {
        let long = String(repeating: "z", count: 60)
        let id = UUID()
        let json = #"{"id":"\#(id.uuidString)","name":"\#(long)","items":[],"createdAt":0,"sortIndex":0}"#
        let decoded = try JSONDecoder().decode(StackProject.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.name, long, "A name saved before the limit loads whole")

        let storage = MockPersistentStorable()
        try await storage.save(decoded, id: decoded.storageId)
        let store = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        let loaded = try await store.project(id: id)
        XCTAssertEqual(loaded?.name, long)

        // Saved without touching the name (e.g. only the items changed): kept.
        let kept = try await store.update(id: id, name: long, description: "New", items: [])
        XCTAssertEqual(kept.name, long)

        // Edited: the limit applies.
        let edited = try await store.update(id: id, name: long + "!", description: nil, items: [])
        XCTAssertEqual(edited.name.count, 40)
    }

    func testThePaletteCycles() {
        XCTAssertEqual((0..<7).map(StackProjectColor.cycling), [.blue, .green, .orange, .purple, .pink, .gray, .blue])
    }

    func testTheStoreSavesTheColor() async throws {
        let store = StackProjectStore(storage: MockPersistentStorable(), notificationCenter: NotificationCenter())

        let created = try await store.create(name: "Checkout", color: .orange, items: [StackProjectFixtures.iosItem])
        let plain = try await store.create(name: "Loyalty", items: [])

        let stored = try await store.projects()
        XCTAssertEqual(stored.map(\.color), [.orange, nil])
        XCTAssertEqual(created.color, .orange)
        XCTAssertNil(plain.color)
    }
}
