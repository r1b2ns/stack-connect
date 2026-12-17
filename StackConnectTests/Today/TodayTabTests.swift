import XCTest
@testable import StackConnect

/// The first tab is Now (plan `today.md` T6, §8; no flag): it keeps its raw
/// value and analytics destination.
@MainActor
final class TodayTabTests: XCTestCase {

    func testFirstTabIsNow() {
        XCTAssertEqual(RootTab.accounts.title, "Now")
        XCTAssertEqual(RootTab.accounts.systemImage, "dot.radiowaves.left.and.right")
    }

    func testTheFirstTabKeepsItsRawValueAndAnalyticsDestination() {
        XCTAssertEqual(RootTab.accounts.rawValue, "accounts")
        XCTAssertEqual(RootTab.accounts.analyticsDestination, .dashboard)
        XCTAssertEqual(RootTab.allCases.first, .accounts)
    }
}
