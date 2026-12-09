import XCTest
import SwiftUI
@testable import StackConnect

/// Regression: at the accessibility text sizes the Home Accounts card clipped
/// its icon (a fixed tile under a growing glyph) and broke "Contas"
/// mid-word beside it. The tile now scales with Dynamic Type and the card
/// stacks vertically at those sizes.
final class StackAccountsSummaryLayoutTests: XCTestCase {

    func testTheCardStacksVerticallyOnlyAtTheAccessibilitySizes() {
        for size in DynamicTypeSize.allCases {
            XCTAssertEqual(StackAccountsSummaryView.stacksVertically(at: size), size.isAccessibilitySize, "\(size)")
        }
        XCTAssertFalse(StackAccountsSummaryView.stacksVertically(at: .xxxLarge))
        XCTAssertTrue(StackAccountsSummaryView.stacksVertically(at: .accessibility5))
    }

    @MainActor
    func testTheIconIsNotClippedAtTheLargestSize() throws {
        let card = StackAccountsSummaryView(summary: AccountsSummary(
            total: 3, needsAttention: 0, providers: [.init(provider: .apple, count: 2), .init(provider: .firebase, count: 1)]
        ))
        func tileHeight(_ size: DynamicTypeSize) throws -> CGFloat {
            let renderer = ImageRenderer(content: StackIconTile(systemName: "person.2.fill", color: .blue)
                .environment(\.dynamicTypeSize, size))
            return try XCTUnwrap(renderer.uiImage).size.height
        }
        XCTAssertGreaterThan(try tileHeight(.accessibility5), try tileHeight(.large) * 2, "the tile grows with its glyph")
        let renderer = ImageRenderer(content: card.frame(width: 390).environment(\.dynamicTypeSize, .accessibility5))
        XCTAssertNotNil(renderer.uiImage, "the card renders at AX5")
    }
}
