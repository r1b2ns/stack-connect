import XCTest
@testable import StackConnect

/// Pins the Firebase "How to generate the JSON key" tutorial to the current
/// Firebase console: Settings (gear in the left menu) › Service accounts ›
/// Firebase Admin SDK › Generate new private key › Generate key. The old path
/// (gear next to "Project Overview", scrolling down) no longer exists.
@MainActor
final class FirebaseKeyTutorialTests: XCTestCase {

    private func text(of steps: [TutorialStep]) -> String {
        steps.map { "\($0.text) \($0.detail ?? "")" }.joined(separator: "\n")
    }

    func testTheTutorialHasFourSteps() {
        XCTAssertEqual(FirebaseKeyTutorial.steps.count, 4)
    }

    func testTheSecondStepGoesThroughSettingsToServiceAccounts() {
        let step = FirebaseKeyTutorial.steps[1]

        XCTAssertTrue(step.text.contains("Service accounts"), step.text)
        XCTAssertTrue(step.detail?.contains("Settings") == true, step.detail ?? "")
    }

    func testNoStepUsesTheOldConsolePath() {
        let all = text(of: FirebaseKeyTutorial.steps)

        XCTAssertFalse(all.contains("Project Overview"), all)
        XCTAssertFalse(all.contains("Scroll down"), all)
    }

    func testTheThirdStepGeneratesAndConfirmsTheKey() {
        let step = FirebaseKeyTutorial.steps[2]
        let all = "\(step.text) \(step.detail ?? "")"

        XCTAssertTrue(all.contains("Generate new private key"), all)
        XCTAssertTrue(step.detail?.contains("\"Generate key\"") == true, step.detail ?? "")
    }

    func testTheLastStepImportsTheJsonFile() {
        let step = FirebaseKeyTutorial.steps.last
        let all = "\(step?.text ?? "") \(step?.detail ?? "")"

        XCTAssertTrue(all.contains("Import .json file"), all)
    }

    func testTheCaptionCoversTheAnalyticsSetup() {
        let caption = FirebaseKeyTutorial.caption

        XCTAssertTrue(caption.contains("Google Analytics Data API"), caption)
        XCTAssertTrue(caption.contains("client_email"), caption)
    }
}
