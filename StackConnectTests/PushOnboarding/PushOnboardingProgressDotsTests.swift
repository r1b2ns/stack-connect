import XCTest
@testable import StackConnect

/// The header dots follow the prototype's `dots` (Main.dc.html): dot `k` is
/// filled when `k <= max(i, permission ? 3 : -1)`.
final class PushOnboardingProgressDotsTests: XCTestCase {

    func testDotsMatchThePrototypeOnEveryStep() {
        let expected: [PushOnboardingStep: Int] = [
            .live: 1, .alerts: 2, .privacy: 3, .paywall: 4,
            .permission: 4, .configure: 0
        ]
        XCTAssertEqual(Set(PushOnboardingStep.allCases), Set(expected.keys), "No setup or done page any more")
        for step in PushOnboardingStep.allCases {
            XCTAssertEqual(step.filledDots, expected[step], "\(step)")
        }
    }

    /// Regression: configure used to show all four dots filled.
    func testConfigureShowsEveryDotGrey() {
        XCTAssertEqual(PushOnboardingStep.configure.filledDots, 0)
    }

    func testVoiceOverStillAnnouncesAPageWhenNoDotIsFilled() {
        XCTAssertEqual(PushOnboardingStep.configure.progressPage, PushOnboardingStep.dotCount)
        XCTAssertEqual(PushOnboardingStep.alerts.progressPage, 2)
    }
}
