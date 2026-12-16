#if DEBUG
import XCTest
@testable import StackConnect

final class UITestAnimationsTests: XCTestCase {

    func testOffWithoutTheArgument() {
        XCTAssertFalse(UITestAnimations.isDisabled(arguments: ["StackConnect"]))
        XCTAssertFalse(UITestAnimations.isDisabled(arguments: ["StackConnect", "-StackFakeData", "YES"]))
    }

    func testOnWithYesTrueOrOne() {
        for value in ["YES", "yes", "true", "1", " YES "] {
            XCTAssertTrue(UITestAnimations.isDisabled(arguments: ["StackConnect", "-UITestsDisableAnimations", value]), value)
        }
    }

    func testOffWithNoOrAnUnknownValue() {
        for value in ["NO", "false", "0", "maybe"] {
            XCTAssertFalse(UITestAnimations.isDisabled(arguments: ["-UITestsDisableAnimations", value]), value)
        }
    }

    func testOffWhenTheValueIsMissing() {
        XCTAssertFalse(UITestAnimations.isDisabled(arguments: ["StackConnect", "-UITestsDisableAnimations"]))
    }

    func testTheLastOccurrenceWins() {
        XCTAssertFalse(UITestAnimations.isDisabled(arguments: ["-UITestsDisableAnimations", "YES", "-UITestsDisableAnimations", "NO"]))
        XCTAssertTrue(UITestAnimations.isDisabled(arguments: ["-UITestsDisableAnimations", "NO", "-UITestsDisableAnimations", "YES"]))
    }

    func testTheKeyMatchesTheUITestsLaunchArgument() {
        XCTAssertEqual(UITestAnimations.argumentKey, "UITestsDisableAnimations")
    }

    /// The unit-test host is launched without the switch: animations stay on.
    func testTheUnitTestHostKeepsAnimations() {
        XCTAssertFalse(UITestAnimations.isDisabledForCurrentProcess)
    }
}
#endif
