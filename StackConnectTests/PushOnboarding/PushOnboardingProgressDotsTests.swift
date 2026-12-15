import XCTest
@testable import StackConnect

/// The header dots follow the prototype's `dots` exactly (Main.dc.html):
/// dot `k` is filled when `k <= max(i, permission or done ? 3 : -1)`.
final class PushOnboardingProgressDotsTests: XCTestCase {

    func testDotsMatchThePrototypeOnEveryStep() {
        let expected: [PushOnboardingStep: Int] = [
            .live: 1, .alerts: 2, .privacy: 3, .paywall: 4,
            .permission: 4, .configure: 0, .applying: 0, .done: 4
        ]
        for step in PushOnboardingStep.allCases {
            XCTAssertEqual(step.filledDots, expected[step], "\(step)")
        }
    }

    /// Regression: configure and applying used to show all four dots filled.
    func testConfigureAndApplyingShowEveryDotGrey() {
        XCTAssertEqual(PushOnboardingStep.configure.filledDots, 0)
        XCTAssertEqual(PushOnboardingStep.applying.filledDots, 0)
    }

    func testVoiceOverStillAnnouncesAPageWhenNoDotIsFilled() {
        XCTAssertEqual(PushOnboardingStep.configure.progressPage, PushOnboardingStep.dotCount)
        XCTAssertEqual(PushOnboardingStep.applying.progressPage, PushOnboardingStep.dotCount)
        XCTAssertEqual(PushOnboardingStep.alerts.progressPage, 2)
    }
}
