import XCTest
import SwiftUI
import UIKit
@testable import StackConnect

/// Regression guard for the repository row's list separator: it must start
/// under the repository name, not under the trailing CI pill / open pull
/// request count (both `Label`s, whose title SwiftUI otherwise picks as the
/// row's `listRowSeparatorLeading`).
///
/// SwiftUI doesn't expose the separator to XCUITest, so the rows are hosted in
/// an inset-grouped `List` in a window and the separators are read from the
/// views the list's collection view draws between its cells
/// (`_UICollectionViewListSeparatorView`). The cell's
/// `separatorLayoutGuide` is not used: SwiftUI positions the separator views
/// itself and the guide keeps UIKit's default inset.
@MainActor
final class CodeRepositoryRowSeparatorTests: XCTestCase {

    /// iPhone 17 Pro width, where the bug was seen.
    private let windowSize = CGSize(width: 402, height: 874)

    /// The name's leading edge inside the row content: the 36 pt icon tile
    /// plus the row's 12 pt spacing.
    private let nameOffset: CGFloat = 36 + 12

    func testSeparatorStartsUnderTheNameWithCIPillAndPullRequestCount() throws {
        let repository = CodeHostFixtures.repository(path: "northwind-labs/trailhead-ios")
        let summary = CodeRepositorySummary(latestRun: CodeHostFixtures.run(.succeeded), openPullRequestCount: 3,
                                            loadedAt: Date(timeIntervalSince1970: 1_700_000_000))
        try assertSeparatorsUnderName {
            CodeRepositoryRow(repository: repository, summary: summary) {
                Image(systemName: "star")
            }
            CodeRepositoryRow(repository: repository, summary: summary, isArchived: true)
            CodeRepositoryRow(repository: repository, summary: summary)
        }
    }

    func testSeparatorStartsUnderTheNameWithoutSummary() throws {
        let repository = CodeHostFixtures.repository(path: "northwind-labs/ledger-pocket", visibility: .public)
        try assertSeparatorsUnderName {
            CodeRepositoryRow(repository: repository, summary: nil)
            CodeRepositoryRow(repository: repository, summary: nil, isLoadingSummary: true)
            CodeRepositoryRow(repository: repository, summary: nil)
        }
    }

    // MARK: - Helpers

    /// Hosts `rows` in an inset-grouped `List` and checks that every
    /// separator between them starts where the name does.
    private func assertSeparatorsUnderName<Rows: View>(
        file: StaticString = #filePath, line: UInt = #line,
        @ViewBuilder _ rows: () -> Rows
    ) throws {
        let host = UIHostingController(rootView: List { Section { rows() } }.listStyle(.insetGrouped))
        let window = UIWindow(frame: CGRect(origin: .zero, size: windowSize))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        var cells: [UICollectionViewListCell] = []
        var separators: [UIView] = []
        for _ in 0..<20 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.view.layoutIfNeeded()
            cells = views(of: UICollectionViewListCell.self, in: host.view)
            separators = separatorViews(in: host.view)
            if cells.count == 3, separators.count >= 2 { break }
        }
        let cell = try XCTUnwrap(cells.first, "No list cells found.", file: file, line: line)
        XCTAssertGreaterThanOrEqual(separators.count, 2, "No separators found between the rows.", file: file, line: line)

        let cellFrame = cell.convert(cell.bounds, to: window)
        let nameLeading = cellFrame.minX + cell.directionalLayoutMargins.leading + nameOffset
        for separator in separators {
            let frame = separator.convert(separator.bounds, to: window)
            XCTAssertEqual(frame.minX, nameLeading, accuracy: 1,
                           "Separator starts at \(frame.minX) pt; the name starts at \(nameLeading) pt.",
                           file: file, line: line)
        }
    }

    /// The separator views the list draws between cells, visible ones only.
    private func separatorViews(in view: UIView) -> [UIView] {
        let own = String(describing: type(of: view)).contains("ListSeparatorView") && !view.isHidden && view.alpha > 0
            ? [view] : []
        return own + view.subviews.flatMap(separatorViews(in:))
    }

    private func views<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        if let match = view as? T { return [match] }
        return view.subviews.flatMap { views(of: type, in: $0) }
    }
}
