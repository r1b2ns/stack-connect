import XCTest
@testable import StackConnect

/// Now's layout (plan `now-tab.md` §2, task A4): the widget list split in
/// two columns in regular width, one in compact width, and the numbers
/// grid's columns.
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

    func testRegularWidthSplitsTheWidgetListInTheUsersOrder() {
        let all = sections(TodaySection.allCases)

        let columns = TodayLayout.columns(all, isRegularWidth: true)

        XCTAssertTrue(columns.isTwoColumns)
        XCTAssertEqual(columns.leading.map(\.section), [.live, .attention, .numbers], "The first half leads")
        XCTAssertEqual(columns.trailing.map(\.section), [.activity, .reviews])
    }

    func testLiveIsNotPinnedToTheLeadingColumn() {
        let reordered = [TodaySection.numbers, .reviews, .activity, .attention, .live]
        let all = sections(TodaySection.allCases)
        let ordered = reordered.compactMap { kind in all.first { $0.section == kind } }

        let columns = TodayLayout.columns(ordered, isRegularWidth: true)

        XCTAssertEqual(columns.leading.map(\.section), [.numbers, .reviews, .activity])
        XCTAssertEqual(columns.trailing.map(\.section), [.attention, .live], "Live goes where the user put it")
    }

    func testRegularWidthWithOneWidgetIsOneColumn() {
        let one = TodayLayout.columns(sections([.reviews]), isRegularWidth: true)
        XCTAssertFalse(one.isTwoColumns, "A single widget takes the whole width")
        XCTAssertEqual(one.leading.map(\.section), [.reviews])

        let two = TodayLayout.columns(sections([.live, .attention]), isRegularWidth: true)
        XCTAssertTrue(two.isTwoColumns)
        XCTAssertEqual(two.leading.map(\.section), [.live])
        XCTAssertEqual(two.trailing.map(\.section), [.attention])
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
