import SwiftUI
import XCTest
@testable import StackConnect

/// Regression: Button rows of a List/Form (Select Testers, Visible Apps, the
/// build pickers, Localizations…) were drawn in the accent tint, because the
/// rows' `.primary/.secondary/.tertiary` hierarchical styles resolved against
/// the button's tint. `stackDataRow()` gives those rows an explicit, untinted
/// base colour. Text colour cannot be read back from a rendered List in a unit
/// test, so this pins the configuration the modifier applies.
final class StackDataRowModifierTests: XCTestCase {

    func testEnabledRowResolvesAgainstThePrimaryLabelColour() {
        let color = StackDataRowModifier.baseColor(isEnabled: true)

        XCTAssertEqual(color, Color.primary, "Title in .primary, subtitle in .secondary — never the tint")
        XCTAssertNotEqual(color, Color.accentColor)
    }

    func testDisabledRowIsDimmed() {
        let color = StackDataRowModifier.baseColor(isEnabled: false)

        XCTAssertEqual(color, Color.secondary, "A disabled row dims like a disabled button")
        XCTAssertNotEqual(color, Color.accentColor)
    }

    func testSelectedRowIsReportedAsSelected() {
        XCTAssertEqual(StackDataRowModifier.traits(isSelected: true), .isSelected)
    }

    func testUnselectedOrNonSelectableRowAddsNoTrait() {
        XCTAssertEqual(StackDataRowModifier.traits(isSelected: false), [])
        XCTAssertEqual(StackDataRowModifier.traits(isSelected: nil), [])
    }
}
