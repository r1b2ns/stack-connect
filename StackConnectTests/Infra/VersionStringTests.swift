import XCTest
@testable import StackConnect

/// `VersionString`: the version matching key shared by Today and the deliveries.
final class VersionStringTests: XCTestCase {

    func testNormalizedDropsPrefixBuildAndTrailingZeros() {
        XCTAssertEqual(VersionString.normalized("2.6.0"), "2.6")
        XCTAssertEqual(VersionString.normalized("v2.6.0"), "2.6")
        XCTAssertEqual(VersionString.normalized(" V2.6 "), "2.6")
        XCTAssertEqual(VersionString.normalized("3.0.0"), "3")
        XCTAssertEqual(VersionString.normalized("4.2.0 (4210)"), "4.2")
        XCTAssertEqual(VersionString.normalized("2.10"), "2.10")
    }

    func testNormalizedIsNilForEmptyInput() {
        XCTAssertNil(VersionString.normalized(nil))
        XCTAssertNil(VersionString.normalized(""))
        XCTAssertNil(VersionString.normalized("   "))
    }

    func testNormalizedKeepsAWordStartingWithV() {
        XCTAssertEqual(VersionString.normalized("vanilla"), "vanilla")
    }

    func testCompareIsNumericPerComponent() {
        XCTAssertEqual(VersionString.compare("2.10", "2.9"), .orderedDescending)
        XCTAssertEqual(VersionString.compare("2.6", "2.6.0"), .orderedSame)
        XCTAssertEqual(VersionString.compare("v1.2", "1.2.1"), .orderedAscending)
        XCTAssertEqual(VersionString.compare("3", "2.99.99"), .orderedDescending)
    }

    func testCompareFallsBackToStringOrderForNonNumericComponents() {
        XCTAssertEqual(VersionString.compare("1.0.beta", "1.0.alpha"), .orderedDescending)
    }
}
