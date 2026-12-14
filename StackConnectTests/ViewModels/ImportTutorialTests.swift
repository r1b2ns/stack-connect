import XCTest
@testable import StackConnect

/// Pins the ".scexport" import tutorial ("How to import?") to the app's real
/// paths, and the wizard's "Choose File" hand-over to its picker.
@MainActor
final class ImportTutorialTests: XCTestCase {

    private var source: TutorialBlock { ImportTutorial.blocks[0] }
    private var target: TutorialBlock { ImportTutorial.blocks[1] }

    private func allText() -> String {
        ImportTutorial.blocks.flatMap(\.steps).map { "\($0.text) \($0.detail ?? "")" }.joined(separator: "\n")
    }

    func testTheSourceDeviceExportsFromSettingsAccounts() {
        XCTAssertEqual(source.steps[1].text, "In Settings › Accounts, open the account and tap Export Account, then set a password.")
        XCTAssertEqual(source.steps[1].detail, "Accounts added with Sign in with Google, or imported from a file, can't be exported.")
    }

    func testTheTargetDeviceSteps() {
        XCTAssertEqual(target.steps.map(\.text), [
            "Open StackConnect on the target device (iPhone or iPad).",
            "Go to Settings › Accounts and tap Import StackConnect Export File (or Add Account › Import from Another Device).",
            "Select the .scexport file and enter the password you set"
        ])
    }

    func testNoWindowsAppAndNoArrows() {
        let all = allText()

        XCTAssertFalse(all.contains("Windows"), all)
        XCTAssertFalse(all.contains("→"), all)
    }

    func testOnlyTheLastTargetStepChoosesTheFile() {
        let actions = ImportTutorial.blocks.flatMap(\.steps).map(\.action)

        XCTAssertEqual(actions.compactMap { $0 }, [.importFile(title: "Choose File", button: .importTutorialChooseFile)])
        XCTAssertEqual(target.steps.last?.action?.analyticsButton, .importTutorialChooseFile)
        XCTAssertEqual(AnalyticsButton.importTutorialChooseFile.rawValue, "import_tutorial_choose_file")
    }

    func testTheShareTextsLeaveTheButtonOut() {
        XCTAssertFalse(ImportTutorial.fullShareText.contains("Choose File"), ImportTutorial.fullShareText)
        XCTAssertFalse(TutorialGuideView.makeShareText(for: target).contains("Choose File"))
        XCTAssertTrue(ImportTutorial.fullShareText.contains("3. Select the .scexport file and enter the password you set"),
                      ImportTutorial.fullShareText)
    }

    // MARK: - Choose File from the wizard

    func testChooseFileClosesTheSheetAndOpensThePickerOnceItIsGone() {
        let coordinator = AccountWizardCoordinator(onClose: {})
        coordinator.presentImportTutorial()

        coordinator.chooseFileFromImportTutorial()

        XCTAssertFalse(coordinator.isShowingImportTutorial)
        XCTAssertFalse(coordinator.isShowingFileImporter, "Not while the sheet is still dismissing")

        coordinator.importTutorialDidDismiss()

        XCTAssertTrue(coordinator.isShowingFileImporter)
        XCTAssertFalse(coordinator.opensFileImporterAfterTutorial)
    }

    func testClosingTheSheetOtherwiseOpensNoPicker() {
        let coordinator = AccountWizardCoordinator(onClose: {})
        coordinator.presentImportTutorial()
        coordinator.isShowingImportTutorial = false

        coordinator.importTutorialDidDismiss()

        XCTAssertFalse(coordinator.isShowingFileImporter)
    }
}
