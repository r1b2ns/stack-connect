import XCTest
@testable import StackConnect

/// The matching shared by every searchable list (`StackSearch`).
final class StackSearchTests: XCTestCase {

    func testEmptyOrWhitespaceQueryIsNotASearch() {
        XCTAssertFalse(StackSearch.isActive(""))
        XCTAssertFalse(StackSearch.isActive("   \n"))
        XCTAssertTrue(StackSearch.isActive(" a "))
    }

    func testEmptyQueryMatchesEverything() {
        XCTAssertTrue(StackSearch.matches("", in: [nil]))
        XCTAssertTrue(StackSearch.matches("  ", in: ["anything"]))
    }

    func testMatchIsCaseInsensitive() {
        XCTAssertTrue(StackSearch.matches("ALICE", in: ["alice@example.com"]))
        XCTAssertTrue(StackSearch.matches("alice", in: ["Alice Doe"]))
    }

    func testMatchIsDiacriticInsensitive() {
        XCTAssertTrue(StackSearch.matches("jose", in: ["José Álvarez"]))
        XCTAssertTrue(StackSearch.matches("JOSÉ", in: ["jose"]))
    }

    func testQueryIsTrimmedBeforeMatching() {
        XCTAssertTrue(StackSearch.matches("  doe  ", in: ["Alice Doe"]))
    }

    func testAnyFieldCanMatchAndNilFieldsNeverMatch() {
        XCTAssertTrue(StackSearch.matches("admin", in: [nil, "Bob", "Admin, Developer"]))
        XCTAssertFalse(StackSearch.matches("admin", in: [nil, "Bob"]))
    }

    func testFilterKeepsOrderAndReturnsAllForEmptyQuery() {
        let items = ["Charlie", "alpha", "Bravo", "Álpine"]

        XCTAssertEqual(StackSearch.filter(items, query: "") { [$0] }, items)
        XCTAssertEqual(StackSearch.filter(items, query: "al") { [$0] }, ["alpha", "Álpine"])
        XCTAssertEqual(StackSearch.filter(items, query: "zzz") { [$0] }, [])
    }
}
