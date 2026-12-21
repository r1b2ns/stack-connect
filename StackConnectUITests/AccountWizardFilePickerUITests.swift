import XCTest

/// Regression tests for the bug "Import .p8 file does nothing in the Add
/// Account wizard": the wizard's own `.scexport` `.fileImporter` was attached
/// to an ancestor of `StackKeyFileInput`'s `.fileImporter`, so SwiftUI only
/// ever presented the outer one and tapping "Import .p8 file" (or "Import
/// .json file") never opened the Files picker.
///
/// Each test starts the app on an empty fake store (`-StackFakeData YES
/// -StackFakeDataEmpty YES`: no account, no network, no Keychain), opens the
/// wizard from the empty Now's "Connect an Account" (App Store Connect: picks the
/// key kind on the Method step), taps the import button and waits for the
/// system document picker, then cancels it.
final class AccountWizardFilePickerUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = .launchedOnEmptyStore(appleIdSignIn: false)
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Tests

    func testImportP8FileOpensTheFilesPicker_bugImportP8DoesNothing() throws {
        openWizardCredentials(kind: "apple")
        let teamKey = app.methodCard("teamApiKey")
        XCTAssertTrue(teamKey.waitForExistence(timeout: 10), "The Team API Key card of the Method step")
        teamKey.tap()

        tapImportButton(app.buttons["stackKeyFileInput.import"])

        assertDocumentPickerAppearsThenCancel()
    }

    func testImportFirebaseJSONOpensTheFilesPicker_bugImportP8DoesNothing() throws {
        openWizardCredentials(kind: "firebase")

        tapImportButton(app.buttons["stackKeyFileInput.import"])

        assertDocumentPickerAppearsThenCancel()
    }

    func testImportFromAnotherDeviceStillOpensTheFilesPicker_bugImportP8DoesNothing() throws {
        openWizardCredentials(kind: "importFile")

        tapImportButton(app.buttons["accountWizard.import.chooseFile"])

        assertDocumentPickerAppearsThenCancel()
    }

    // MARK: - Steps

    /// Empty Now › Connect an Account › the store (or the import) on the Type step.
    private func openWizardCredentials(kind: String) {
        app.openAddAccountWizard(choosing: kind)
    }

    private func tapImportButton(_ button: XCUIElement) {
        XCTAssertTrue(button.waitForExistence(timeout: 10), "The import button of the Credentials step")
        var swipes = 0
        while !button.isHittable && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(button.isHittable, "The import button can be tapped")
        button.tap()
    }

    /// The system document picker (Files): its Browse / Recents tabs, or its
    /// navigation. The wizard may have a Cancel button of its own, so Cancel alone
    /// can't tell that the picker is up.
    private func assertDocumentPickerAppearsThenCancel() {
        let picker = documentPickerMarker()
        XCTAssertTrue(picker.waitForExistence(timeout: 10),
                      "The Files picker should open. Hierarchy:\n\(app.debugDescription)")

        // Close it. The picker runs in another process: its Cancel is either
        // in its navigation bar, or only reachable as a proxy element of the
        // app's tree, below the wizard's own Cancel. Tap it by coordinate.
        let pickerBarCancel = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].buttons["Cancel"]
        if pickerBarCancel.waitForExistence(timeout: 2), pickerBarCancel.isHittable {
            pickerBarCancel.tap()
        } else {
            // The wizard's leading item: Back on Credentials (Cancel only on
            // the first step), on the same row as the picker's own Cancel.
            let wizardBack = app.buttons["Back"].firstMatch
            let wizardCancelY = (wizardBack.exists ? wizardBack : app.buttons["Cancel"].firstMatch).frame.midY
            let candidates = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "Cancel"))
                .allElementsBoundByIndex
                .filter { $0.exists && abs($0.frame.midY - wizardCancelY) > 4 && !$0.frame.isEmpty }
            if let pickerCancel = candidates.last {
                pickerCancel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            } else {
                app.swipeDown(velocity: .fast)
            }
        }
        XCTAssertTrue(picker.waitForNonExistence(timeout: 10), "The Files picker should close on Cancel")
    }

    private func documentPickerMarker() -> XCUIElement {
        let labels = ["Browse", "Recents", "Shared"]
        let predicate = NSPredicate(format: "label IN %@ OR identifier IN %@", labels, labels)
        return app.descendants(matching: .any).matching(predicate).firstMatch
    }
}
