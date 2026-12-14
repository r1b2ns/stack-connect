import XCTest
@testable import StackConnect

/// Pins the Firebase "How to generate the JSON key" tutorial to the current
/// Firebase console: a link straight to Settings › Service accounts (through
/// Firebase's project picker), then Firebase Admin SDK › Generate new private
/// key › Generate key, then the import. The old path (gear next to "Project
/// Overview", scrolling down) no longer exists.
@MainActor
final class FirebaseKeyTutorialTests: XCTestCase {

    private func text(of steps: [TutorialStep]) -> String {
        steps.map { "\($0.text) \($0.detail ?? "")" }.joined(separator: "\n")
    }

    func testTheTutorialHasThreeSteps() {
        XCTAssertEqual(FirebaseKeyTutorial.steps.map(\.text), [
            "Open Service accounts",
            "Generate new private key",
            "Import the .json file"
        ])
    }

    func testTheFirstStepLinksToServiceAccountsThroughTheProjectPicker() {
        let step = FirebaseKeyTutorial.steps[0]

        XCTAssertEqual(step.action?.url?.absoluteString,
                       "https://console.firebase.google.com/project/_/settings/serviceaccounts/adminsdk")
        XCTAssertTrue(step.detail?.contains("Settings › Service accounts") == true, step.detail ?? "")
        guard case .link(let link) = step.action else { return XCTFail("Expected a link") }
        XCTAssertEqual(link.item.title, "Open Service accounts in Firebase")
        XCTAssertEqual(link.item.systemImage, "safari")
        XCTAssertEqual(link.item.button, .tutorialFirebaseServiceAccounts)
        XCTAssertEqual(link.copyButton, .copyTutorialFirebaseServiceAccounts)
        XCTAssertEqual(step.action?.analyticsButton, .tutorialFirebaseServiceAccounts)
    }

    func testNoStepUsesTheOldConsolePath() {
        let all = text(of: FirebaseKeyTutorial.steps)

        XCTAssertFalse(all.contains("Project Overview"), all)
        XCTAssertFalse(all.contains("Scroll down"), all)
        XCTAssertFalse(all.contains("console.firebase.google.com"), "The link replaces the typed address:\n\(all)")
    }

    func testTheSecondStepGeneratesAndConfirmsTheKey() {
        let step = FirebaseKeyTutorial.steps[1]
        let all = "\(step.text) \(step.detail ?? "")"

        XCTAssertTrue(all.contains("Generate new private key"), all)
        XCTAssertTrue(step.detail?.contains("\"Generate key\"") == true, step.detail ?? "")
        XCTAssertNil(step.action)
    }

    func testTheLastStepImportsTheJsonFile() {
        let step = FirebaseKeyTutorial.steps.last

        XCTAssertEqual(step?.action, .importFile(title: "Import .json file"))
        XCTAssertEqual(step?.action?.analyticsButton, .tutorialImportFile)
        XCTAssertTrue(step?.detail?.contains("Files › Downloads") == true, step?.detail ?? "")
        XCTAssertTrue(step?.detail?.contains("AirDrop") == true, step?.detail ?? "")
    }

    func testOnlyTheLastStepImports() {
        let imports = FirebaseKeyTutorial.steps.indices.filter {
            if case .importFile = FirebaseKeyTutorial.steps[$0].action { return true }
            return false
        }
        XCTAssertEqual(imports, [FirebaseKeyTutorial.steps.count - 1])
    }

    func testTheCaptionCoversTheAnalyticsSetup() {
        let caption = FirebaseKeyTutorial.caption

        XCTAssertTrue(caption.contains("Google Analytics Data API"), caption)
        XCTAssertTrue(caption.contains("client_email"), caption)
    }

    func testTheCaptionLinksToTheAnalyticsDataAPI() {
        let link = FirebaseKeyTutorial.captionLink

        XCTAssertEqual(link.item.title, "Open the Google Analytics Data API")
        XCTAssertEqual(link.url.absoluteString,
                       "https://console.cloud.google.com/apis/library/analyticsdata.googleapis.com")
        XCTAssertEqual(link.item.button, .tutorialAnalyticsDataAPI)
        XCTAssertEqual(link.copyButton, .copyTutorialAnalyticsDataAPI)
    }
}
