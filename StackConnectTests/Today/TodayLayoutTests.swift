import XCTest
@testable import StackConnect

/// Today's layout (plan `today.md` phase 6): two columns in regular width,
/// one in compact width, and the numbers grid's columns.
final class TodayLayoutTests: XCTestCase {

    private typealias F = TodayFixtures

    private func sections(_ kinds: [TodaySection]) -> [TodayFeedSection] {
        let cards = kinds.map { F.card("\($0)", section: $0) }
        return TodayFeedBuilder.build(F.input(cards)).sections
    }

    // MARK: Columns

    func testCompactWidthIsOneColumnInScreenOrder() {
        let all = sections(TodaySection.allCases)

        let columns = TodayLayout.columns(all, isRegularWidth: false)

        XCTAssertEqual(columns.leading.map(\.section), [.live, .attention, .numbers, .activity, .reviews])
        XCTAssertTrue(columns.trailing.isEmpty)
        XCTAssertFalse(columns.isTwoColumns)
    }

    func testRegularWidthPutsWhatAsksForActionBesideWhatToRead() {
        let all = sections(TodaySection.allCases)

        let columns = TodayLayout.columns(all, isRegularWidth: true)

        XCTAssertTrue(columns.isTwoColumns)
        XCTAssertEqual(columns.leading.map(\.section), [.live, .attention])
        XCTAssertEqual(columns.trailing.map(\.section), [.numbers, .activity, .reviews])
    }

    func testRegularWidthWithAnEmptySideIsOneColumn() {
        let onlyReading = TodayLayout.columns(sections([.numbers, .reviews]), isRegularWidth: true)
        XCTAssertFalse(onlyReading.isTwoColumns, "No Live nor Needs attention: the reading side takes the width")
        XCTAssertEqual(onlyReading.leading.map(\.section), [.numbers, .reviews])

        let onlyAction = TodayLayout.columns(sections([.live, .attention]), isRegularWidth: true)
        XCTAssertFalse(onlyAction.isTwoColumns)
        XCTAssertEqual(onlyAction.leading.map(\.section), [.live, .attention])
    }

    func testMetricGridColumns() {
        XCTAssertEqual(TodayLayout.metricColumnCount(isRegularWidth: false, isTwoColumns: false, isAccessibilitySize: false), 2)
        XCTAssertEqual(TodayLayout.metricColumnCount(isRegularWidth: false, isTwoColumns: false, isAccessibilitySize: true), 1,
                       "Accessibility sizes on a phone: one tile per row, so tiles grow instead of clipping")
        XCTAssertEqual(TodayLayout.metricColumnCount(isRegularWidth: true, isTwoColumns: true, isAccessibilitySize: false), 2)
        XCTAssertEqual(TodayLayout.metricColumnCount(isRegularWidth: true, isTwoColumns: false, isAccessibilitySize: false), 3)
        XCTAssertEqual(TodayLayout.metricColumnCount(isRegularWidth: true, isTwoColumns: true, isAccessibilitySize: true), 2)
    }
}
