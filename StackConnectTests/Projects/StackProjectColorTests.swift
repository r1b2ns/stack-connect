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
