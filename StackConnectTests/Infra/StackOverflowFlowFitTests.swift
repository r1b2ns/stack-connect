import XCTest
import SwiftUI
@testable import StackConnect

/// Regression: the Home Accounts card squeezed its store chips into one line,
/// cutting their counts ("4", "1") or leaving only the icon. The chips now
/// keep their ideal width, wrap onto two lines at most and the rest become a
/// "+N" chip (`StackOverflowFlowFit`, `StackOverflowFlowLayout`).
final class StackOverflowFlowFitTests: XCTestCase {

    /// "+N" chips 30 points wide.
    private let overflow: (Int) -> CGFloat = { _ in 30 }

    private func visible(_ widths: [CGFloat], in width: CGFloat, spacing: CGFloat = 6, maxLines: Int = 2,
                         overflow: ((Int) -> CGFloat)? = nil) -> Int {
        StackOverflowFlowFit.visibleCount(itemWidths: widths, overflowWidth: overflow ?? self.overflow,
                                          containerWidth: width, spacing: spacing, maxLines: maxLines)
    }

    func testAllChipsOnOneLine() {
        // 50 + 6 + 50 + 6 + 50 = 162.
        XCTAssertEqual(visible([50, 50, 50], in: 162), 3)
        XCTAssertEqual(StackOverflowFlowFit.lineIndices(of: [50, 50, 50], containerWidth: 162, spacing: 6), [0, 0, 0])
    }

    func testChipsWrapToASecondLine() {
        XCTAssertEqual(StackOverflowFlowFit.lineIndices(of: [50, 50, 50, 50], containerWidth: 120, spacing: 6), [0, 0, 1, 1])
        XCTAssertEqual(visible([50, 50, 50, 50], in: 120), 4, "two lines are allowed")
    }

    func testOverflowChipReplacesTheChipsBeyondTwoLines() {
        // Two chips per line: lines 1 and 2 hold 4 of 6. "+2" needs 6 + 30 on
        // line 2, which only fits by dropping one more chip: 3 + "+3".
        XCTAssertEqual(visible(Array(repeating: 50, count: 6), in: 120), 3)
    }

    func testOverflowChipFitsWithoutDroppingAnotherChip() {
        // Line 2: 50 + 6 + 50 = 106, + 6 + 30 = 142 <= 150: 4 chips + "+2".
        XCTAssertEqual(visible(Array(repeating: 50, count: 6), in: 150), 4)
    }

    func testTheUsersExampleEightChipsShowFivePlusThree() {
        // Line 1: 3 chips of 60 (192 with spacing). Line 2 holds 3 chips too,
        // but "+2" (36 wide) doesn't fit after the third: 2 chips + "+3".
        let widths: [CGFloat] = Array(repeating: 60, count: 8)
        XCTAssertEqual(visible(widths, in: 200, overflow: { _ in 36 }), 5)
    }

    func testAWiderOverflowLabelCanDropOneMoreChip() {
        // "+9" fits after 4 chips, but the label for 10 hidden chips is wider.
        let widths: [CGFloat] = Array(repeating: 50, count: 14)
        let shown = visible(widths, in: 150, overflow: { $0 >= 10 ? 44 : 30 })
        XCTAssertEqual(shown, 3, "4 shown would hide 10: the 44-point \"+10\" doesn't fit, so one more goes")
    }

    func testAChipWiderThanTheLineGoesBehindTheOverflowChip() {
        XCTAssertNil(StackOverflowFlowFit.lineIndices(of: [200], containerWidth: 120, spacing: 6))
        XCTAssertEqual(visible([200], in: 120), 0, "never cut: only \"+1\"")
        XCTAssertEqual(visible([50, 200, 50], in: 120), 1, "the chips after the wide one are hidden too, keeping the order")
    }

    func testEdgeCases() {
        XCTAssertEqual(visible([], in: 100), 0)
        XCTAssertEqual(visible([50, 50], in: 100, maxLines: 0), 0)
        XCTAssertEqual(visible(Array(repeating: 50, count: 20), in: .infinity), 20)
        XCTAssertEqual(visible([50, 50, 50], in: 50, maxLines: 1), 0, "\"+3\" alone on the only line")
    }

    // MARK: - Rendering

    /// At a width where the six stores of a full account list don't fit in
    /// two lines, the card still renders the chips at their full size: two
    /// chip rows at most.
    @MainActor
    func testTheChipsWrapToTwoLinesAtMostInTheCard() throws {
        let providers: [AccountsSummary.ProviderCount] = [
            .init(provider: .apple, count: 7), .init(provider: .googlePlay, count: 2), .init(provider: .firebase, count: 4),
            .init(provider: .github, count: 1), .init(provider: .gitlab, count: 1), .init(provider: .azureDevOps, count: 1)
        ]
        func height(_ width: CGFloat, _ providers: [AccountsSummary.ProviderCount]) throws -> CGFloat {
            let flow = StackOverflowFlow(data: providers, id: \.id) { item in
                Text(verbatim: "\(item.count)").font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
            } overflow: { hidden in
                StackOverflowCountChip(hiddenCount: hidden)
            }
            let renderer = ImageRenderer(content: flow.frame(width: width))
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage).size.height
        }
        let oneLine = try height(1000, providers)
        XCTAssertEqual(try height(70, providers), oneLine * 2 + 6, accuracy: 1, "two lines, then \"+N\"")
        XCTAssertEqual(try height(10, providers), oneLine, accuracy: 1, "only \"+6\"")

        let card = StackAccountsSummaryView(summary: AccountsSummary(total: 16, needsAttention: 0, providers: providers))
        XCTAssertNotNil(ImageRenderer(content: card.frame(width: 320)).uiImage)
    }

    func testVoiceOverHearsEveryStoreEvenTheHiddenOnes() {
        let label = StackAccountsSummaryView.chipsAccessibilityLabel([
            .init(provider: .apple, count: 7), .init(provider: .firebase, count: 4), .init(provider: .azureDevOps, count: 1)
        ])
        XCTAssertTrue(label.contains("7"))
        XCTAssertTrue(label.contains(ProviderType.firebase.displayName))
        XCTAssertTrue(label.contains(ProviderType.azureDevOps.displayName))
    }
}
