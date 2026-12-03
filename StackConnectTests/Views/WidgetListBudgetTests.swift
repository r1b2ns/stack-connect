import XCTest
import SwiftUI
import UIKit
import WidgetKit
import StackCore

/// Regression: the medium Awaiting Release widget showed a fixed 3 rows, so 3
/// phased releases (bar + "Day x of 7") overflowed it: header pushed off the
/// top, last line cut. Rows now fit a height budget, with "+N more" reserved.
@MainActor
final class WidgetListBudgetTests: XCTestCase {

    // Fixed line heights so the pure cases don't depend on the simulator fonts.
    private let text = WidgetTextMetrics(footnote: 16, caption: 15, caption2: 14)
    // Content heights (widget minus the 16 pt margins) of iPhone 17 Pro Max.
    private let mediumHeight: CGFloat = 170 - 32
    private let largeHeight: CGFloat = 382 - 32

    // MARK: - Row heights

    func testRowHeights_progressRowsCostMoreThanPlainRows() {
        let heights = WidgetRowHeights(text: text)
        XCTAssertEqual(heights.appRow(.fixture(progress: nil), iconSize: 28), 31)
        XCTAssertEqual(heights.appRow(.fixture(progress: .rollout), iconSize: 28), 39)
        XCTAssertEqual(heights.appRow(.fixture(progress: .phased), iconSize: 28), 55)
        // The large icon is taller than a plain row's text.
        XCTAssertEqual(heights.appRow(.fixture(progress: nil), iconSize: 36), 36)
    }

    // MARK: - Fit (pure)

    func testMedium_threePhasedRows_showsFewerAndMore() {
        let fit = appFit(.systemMedium, rows: Array(repeating: .fixture(progress: .phased), count: 3))
        XCTAssertLessThan(fit.shown, 3)
        XCTAssertEqual(fit, WidgetListFit(shown: 1, remaining: 2))
    }

    func testMedium_threePlainRows_allShowWithoutMore() {
        let fit = appFit(.systemMedium, rows: Array(repeating: .fixture(progress: nil), count: 3))
        XCTAssertEqual(fit, WidgetListFit(shown: 3, remaining: 0))
    }

    func testMedium_fivePlainRows_reservesTheMoreRow() {
        // 3 rows alone would fit; 3 rows + "+2 more" would not.
        let fit = appFit(.systemMedium, rows: Array(repeating: .fixture(progress: nil), count: 5))
        XCTAssertEqual(fit, WidgetListFit(shown: 2, remaining: 3))
    }

    func testMedium_remainingCountsRowsLeftOutOfTheSnapshot() {
        let fit = appFit(.systemMedium, rows: Array(repeating: .fixture(progress: nil), count: 2), totalCount: 12)
        XCTAssertEqual(fit, WidgetListFit(shown: 2, remaining: 10))
    }

    func testLarge_mixedRows() {
        let rows: [WidgetDashboardRow] = [
            .fixture(progress: .phased), .fixture(progress: nil), .fixture(progress: .rollout),
            .fixture(progress: .phased), .fixture(progress: nil), .fixture(progress: nil), .fixture(progress: .phased)
        ]
        let fit = appFit(.systemLarge, rows: rows, totalCount: 9, footer: true)
        XCTAssertEqual(fit, WidgetListFit(shown: 5, remaining: 4))
    }

    func testLarge_threePhasedRows_allShow() {
        let fit = appFit(.systemLarge, rows: Array(repeating: .fixture(progress: .phased), count: 3), footer: true)
        XCTAssertEqual(fit, WidgetListFit(shown: 3, remaining: 0))
    }

    func testExactFit_showsAllRowsWithoutMore() {
        // header 16 + 2 × 55 + one spacing of 8 between each of the 3 items.
        let rows = Array(repeating: WidgetDashboardRow.fixture(progress: .phased), count: 2)
        XCTAssertEqual(appFit(.systemMedium, rows: rows, available: 142),
                       WidgetListFit(shown: 2, remaining: 0))
        XCTAssertEqual(appFit(.systemMedium, rows: rows, available: 141),
                       WidgetListFit(shown: 1, remaining: 1))
    }

    func testNothingFits_showsOnlyTheMoreCount() {
        let fit = appFit(.systemMedium, rows: [.fixture(progress: .phased)], available: 40)
        XCTAssertEqual(fit, WidgetListFit(shown: 0, remaining: 1))
    }

    func testEmptyList() {
        XCTAssertEqual(appFit(.systemMedium, rows: []), WidgetListFit(shown: 0, remaining: 0))
    }

    func testMaxRowsCap() {
        let fit = WidgetListBudget.fit(rowHeights: [10, 10, 10], totalCount: 3, availableHeight: 1000,
                                       header: 16, spacing: 8, moreRow: 0, footer: nil, maxRows: 2)
        XCTAssertEqual(fit, WidgetListFit(shown: 2, remaining: 1))
    }

    // MARK: - Estimates vs real layout

    /// The estimated row heights must never be below what SwiftUI lays out
    /// (that would clip again), and not far above (that would waste rows).
    func testRowEstimatesCoverTheRenderedRows() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            let heights = WidgetRowHeights(text: .system(size))
            for progress in [nil, ProgressKind.rollout, .phased] {
                for iconSize in [CGFloat(28), 36] {
                    let row = WidgetDashboardRow.fixture(progress: progress)
                    let measured = measure(WidgetAppRow(row: row, iconData: nil, iconSize: iconSize), width: 300, size: size)
                    let estimated = heights.appRow(row, iconSize: iconSize)
                    XCTAssertGreaterThanOrEqual(estimated, measured, "\(size) \(String(describing: progress)) icon \(iconSize)")
                    XCTAssertLessThanOrEqual(estimated - measured, 5, "\(size) \(String(describing: progress)) icon \(iconSize)")
                }
            }
        }
    }

    /// The real list, cut where the budget says, fits every iPhone widget
    /// size iOS 17 supports, for phased, rollout, plain and long-named rows.
    func testRenderedListsFitEveryIPhoneWidgetSize() {
        // (family, widget size) on the iPhones iOS 17 runs on.
        let sizes: [(WidgetFamily, CGSize)] = [
            (.systemMedium, CGSize(width: 321, height: 148)), (.systemMedium, CGSize(width: 329, height: 155)),
            (.systemMedium, CGSize(width: 338, height: 158)), (.systemMedium, CGSize(width: 348, height: 157)),
            (.systemMedium, CGSize(width: 364, height: 170)),
            (.systemLarge, CGSize(width: 321, height: 324)), (.systemLarge, CGSize(width: 329, height: 345)),
            (.systemLarge, CGSize(width: 348, height: 351)), (.systemLarge, CGSize(width: 364, height: 382))
        ]
        let lists: [[WidgetDashboardRow]] = [
            Array(repeating: .fixture(progress: .phased), count: 3),
            Array(repeating: .fixture(progress: .phased), count: 8),
            Array(repeating: .fixture(progress: .rollout), count: 8),
            Array(repeating: .fixture(progress: nil, name: String(repeating: "Very Long App Name ", count: 6)), count: 8),
            [.fixture(progress: .phased), .fixture(progress: nil), .fixture(progress: .rollout),
             .fixture(progress: .phased), .fixture(progress: nil), .fixture(progress: .phased)]
        ]
        for dynamicType in [DynamicTypeSize.large, .xxxLarge] {
            for (family, widget) in sizes {
                for rows in lists {
                    let content = CGSize(width: widget.width - 32, height: widget.height - 32)
                    let snapshot = WidgetSnapshot(dashboard: WidgetDashboardSnapshot(
                        generatedAt: .now, inReview: [], awaitingRelease: rows, recentReviews: []))
                    let fit = WidgetAppListView.fit(
                        family: family, rows: rows, totalCount: rows.count + 2, snapshot: snapshot,
                        availableHeight: content.height, text: .system(dynamicType))
                    let view = WidgetAppListContent(
                        family: family, title: "Awaiting Release", tint: WidgetTint.awaiting, rows: rows,
                        totalCount: rows.count + 2, emptyText: "", snapshot: snapshot, moreURL: nil, fit: fit)
                    let height = measure(view, width: content.width, size: dynamicType)
                    XCTAssertLessThanOrEqual(height, content.height,
                                             "\(family) \(widget) \(dynamicType) shown \(fit.shown)")
                    XCTAssertEqual(fit.shown + fit.remaining, rows.count + 2)
                }
            }
        }
    }

    func testRecentReviewsFitEveryIPhoneWidgetSize() {
        let reviews = (0..<5).map { index in
            WidgetDashboardReview(id: "r\(index)", appName: "Pulse Timer", iconUrl: nil, platform: .iOS, rating: 4,
                                  title: "Great", body: "Simple and fast.", createdDate: .now, hasResponse: true,
                                  deepLink: nil)
        }
        let snapshot = WidgetSnapshot(dashboard: WidgetDashboardSnapshot(
            generatedAt: .now, inReview: [], awaitingRelease: [], recentReviews: reviews))
        let sizes: [(WidgetFamily, CGSize)] = [
            (.systemMedium, CGSize(width: 321, height: 148)), (.systemMedium, CGSize(width: 364, height: 170)),
            (.systemLarge, CGSize(width: 321, height: 324)), (.systemLarge, CGSize(width: 364, height: 382))
        ]
        for dynamicType in [DynamicTypeSize.large, .xxxLarge] {
            for (family, widget) in sizes {
                let content = CGSize(width: widget.width - 32, height: widget.height - 32)
                let fit = RecentReviewsWidgetView.fit(family: family, snapshot: snapshot,
                                                      availableHeight: content.height, text: .system(dynamicType))
                let view = RecentReviewsWidgetContent(family: family, snapshot: snapshot, shown: fit.shown)
                XCTAssertLessThanOrEqual(measure(view, width: content.width, size: dynamicType), content.height,
                                         "\(family) \(widget) \(dynamicType)")
                XCTAssertLessThanOrEqual(fit.shown, reviewRowLimit(for: family))
            }
        }
        // At the default text size the design cap still shows.
        let medium = RecentReviewsWidgetView.fit(family: .systemMedium, snapshot: snapshot,
                                                 availableHeight: 138, text: .system(.large))
        XCTAssertEqual(medium.shown, 2)
    }

    // MARK: - Helpers

    private func appFit(
        _ family: WidgetFamily, rows: [WidgetDashboardRow], totalCount: Int? = nil,
        available: CGFloat? = nil, footer: Bool = false
    ) -> WidgetListFit {
        let snapshot = WidgetSnapshot(dashboard: WidgetDashboardSnapshot(
            generatedAt: footer ? .now : .distantPast, inReview: [], awaitingRelease: rows, recentReviews: []))
        return WidgetAppListView.fit(
            family: family, rows: rows, totalCount: totalCount ?? rows.count, snapshot: snapshot,
            availableHeight: available ?? (family == .systemLarge ? largeHeight : mediumHeight), text: text)
    }

    /// Ideal height of `view` at `width` (the list's own height, before the
    /// widget frame stretches it).
    private func measure<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: view
            .environment(\.dynamicTypeSize, size)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true))
        return host.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
    }
}

fileprivate enum ProgressKind {
    case rollout, phased
}

fileprivate extension WidgetDashboardRow {
    static func fixture(progress: ProgressKind?, name: String = "Ledger Pocket") -> WidgetDashboardRow {
        let value: DashboardProgress? = switch progress {
        case .phased:  .phased(day: 4, total: 7, paused: true)
        case .rollout: .rollout(fraction: 0.2, halted: false, asOf: nil)
        case nil:      nil
        }
        return WidgetDashboardRow(
            id: UUID().uuidString, name: name, iconUrl: nil, platform: .iOS,
            statusText: progress == .rollout ? "Production · Rolling out 20%" : "Ready for Sale",
            statusColor: .green, versionText: "2.8.1", progress: value, deepLink: "stackconnect://app/a/b")
    }
}
