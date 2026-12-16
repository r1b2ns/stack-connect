import SwiftUI
import UIKit
import XCTest
@testable import StackConnect

/// Regression: inside the push subscription flow, a Settings › Push screen
/// with no account (an empty list under the "No App Store Connect Account"
/// overlay) showed white between the flow's gray header and Done bar. The
/// pushed screens now sit on `StackGroupedBackground`, which must be the
/// grouped gray of Settings and of the flow, in light and dark, and never
/// the plain (white / black) system background.
///
/// The visual part (the modifier actually applied to the hub's destinations
/// and to the configure step's stack) is covered by reading
/// `PushSettingsHubDestinationView` and `PushOnboardingConfigureView`; no UI
/// test asserts a background color.
final class StackGroupedBackgroundTests: XCTestCase {

    private static let appearances: [UITraitCollection] = [
        UITraitCollection(userInterfaceStyle: .light),
        UITraitCollection(userInterfaceStyle: .dark)
    ]

    func testIsTheSystemGroupedBackgroundInEveryAppearance() {
        for traits in Self.appearances {
            XCTAssertEqual(StackGroupedBackground.uiColor.resolvedColor(with: traits),
                           UIColor.systemGroupedBackground.resolvedColor(with: traits),
                           "Appearance \(traits.userInterfaceStyle.rawValue)")
        }
    }

    func testIsNotThePlainBackgroundInLightMode() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        XCTAssertNotEqual(StackGroupedBackground.uiColor.resolvedColor(with: light),
                          UIColor.systemBackground.resolvedColor(with: light))
    }

    func testSwiftUIColorMatchesTheUIKitColor() {
        for traits in Self.appearances {
            XCTAssertEqual(UIColor(StackGroupedBackground.color).resolvedColor(with: traits),
                           StackGroupedBackground.uiColor.resolvedColor(with: traits),
                           "Appearance \(traits.userInterfaceStyle.rawValue)")
        }
    }
}
