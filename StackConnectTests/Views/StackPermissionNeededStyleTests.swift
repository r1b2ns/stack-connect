import SwiftUI
import UIKit
import XCTest
@testable import StackConnect

/// Regression: the permission pill of `StackPermissionNeededSheet` used the
/// provider's tint as its text colour, so GitHub's near-black permission
/// ("Starring, Watching, Administration: Read and write") vanished on the
/// dark sheet. The pill's text must read (WCAG AA, 4.5:1) on its fill over
/// the sheet's background, in light and dark, elevated or not.
final class StackPermissionNeededStyleTests: XCTestCase {

    func testPillTextReadsOnItsFillInEveryAppearance() {
        for traits in Self.appearances {
            let background = StackPermissionNeededStyle.sheetBackground.resolvedColor(with: traits)
            let fill = Self.composite(StackPermissionNeededStyle.pillFill.resolvedColor(with: traits), over: background)
            let text = Self.composite(StackPermissionNeededStyle.pillText.resolvedColor(with: traits), over: fill)
            let ratio = Self.contrast(text, fill)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "Pill contrast \(ratio) in \(traits.userInterfaceStyle.rawValue)/\(traits.userInterfaceLevel.rawValue)")
        }
    }

    /// The old pill: GitHub's tint as text on 12% of itself, on the dark
    /// sheet. Proves the check above catches the reported bug.
    func testTheProviderTintFailedOnTheDarkSheet() {
        let dark = UITraitCollection { $0.userInterfaceStyle = .dark; $0.userInterfaceLevel = .elevated }
        let background = StackPermissionNeededStyle.sheetBackground.resolvedColor(with: dark)
        let github = UIColor(StackCodeHostBrand.github.color)
        let fill = Self.composite(github.withAlphaComponent(0.12), over: background)
        XCTAssertLessThan(Self.contrast(github, fill), 4.5)
    }

    func testTheSheetBackgroundIsOpaque() {
        for traits in Self.appearances {
            var alpha: CGFloat = 0
            StackPermissionNeededStyle.sheetBackground.resolvedColor(with: traits).getRed(nil, green: nil, blue: nil, alpha: &alpha)
            XCTAssertEqual(alpha, 1, accuracy: 0.001, "The glass sheet let the list behind bleed through")
        }
    }

    /// Regression: GitHub's near-black icon tile lost its edge on the dark
    /// sheet. In dark, a visible hairline (at least 1.5:1 against the sheet
    /// and against GitHub's tile); in light, none.
    func testTheIconTileHasAHairlineInDarkModeOnly() throws {
        XCTAssertNil(StackPermissionNeededStyle.iconTileBorder(for: .light))
        XCTAssertGreaterThan(StackPermissionNeededStyle.iconTileBorderWidth, 0)

        let border = try XCTUnwrap(StackPermissionNeededStyle.iconTileBorder(for: .dark))
        let github = UIColor(StackCodeHostBrand.github.color)
        for level in [UIUserInterfaceLevel.base, .elevated] {
            let traits = UITraitCollection { $0.userInterfaceStyle = .dark; $0.userInterfaceLevel = level }
            let background = StackPermissionNeededStyle.sheetBackground.resolvedColor(with: traits)
            let tile = github.resolvedColor(with: traits)
            let resolved = border.resolvedColor(with: traits)
            XCTAssertGreaterThan(Self.rgba(resolved).a, 0, "The border isn't clear")
            // The stroke sits inside the tile's edge (`strokeBorder`), over the tile.
            let hairline = Self.composite(resolved, over: Self.composite(tile, over: background))
            XCTAssertGreaterThanOrEqual(Self.contrast(hairline, background), 1.5, "Border vs sheet, level \(level.rawValue)")
            XCTAssertGreaterThanOrEqual(Self.contrast(hairline, tile), 1.5, "Border vs GitHub tile, level \(level.rawValue)")
        }
    }

    // MARK: - Helpers

    private static let appearances: [UITraitCollection] = [UIUserInterfaceStyle.light, .dark].flatMap { style in
        [UIUserInterfaceLevel.base, .elevated].map { level in
            UITraitCollection { $0.userInterfaceStyle = style; $0.userInterfaceLevel = level }
        }
    }

    private static func rgba(_ color: UIColor) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    /// `top` blended over an opaque `bottom`.
    private static func composite(_ top: UIColor, over bottom: UIColor) -> UIColor {
        let t = rgba(top), b = rgba(bottom)
        return UIColor(red: t.r * t.a + b.r * (1 - t.a), green: t.g * t.a + b.g * (1 - t.a),
                       blue: t.b * t.a + b.b * (1 - t.a), alpha: 1)
    }

    private static func luminance(_ color: UIColor) -> CGFloat {
        func channel(_ c: CGFloat) -> CGFloat {
            let c = min(max(c, 0), 1)
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let c = rgba(color)
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    private static func contrast(_ a: UIColor, _ b: UIColor) -> CGFloat {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
