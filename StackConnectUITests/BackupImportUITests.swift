import XCTest

/// Backup import (plan `full-backup.md` §5.2, §6), on fake data with the
/// `fullBackup` flag ON. The file comes from `-StackFakeBackupIncoming`: a
/// backup of the fake data built at launch and opened as if from Files.
/// Written with the feature; run only on request
/// (`-only-testing:StackConnectUITests/BackupImportUITests`).
final class BackupImportUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testTheImportRowIsHiddenWithTheFlagOff() {
        app = .launchedForBackupImport(flagOn: false)
        app.opensSettingsForImport()

        XCTAssertFalse(app.buttons["settings.backup.import"].firstMatch.waitForExistence(timeout: 3),
                       "No Settings › Backup while the flag is OFF")
    }

    func testTheImportRowOpensChooseFile() {
        app = .launchedForBackupImport(flagOn: true)
        app.opensSettingsForImport()
        let row = app.buttons["settings.backup.import"].firstMatch
        app.scrollToImportElement(row)
        row.tap()

        XCTAssertTrue(app.buttons["backup.import.chooseFile"].firstMatch.waitForExistence(timeout: 5), "Choose File")
        app.buttons["backup.import.close"].firstMatch.tap()
        XCTAssertFalse(app.buttons["backup.import.chooseFile"].firstMatch.waitForExistence(timeout: 2), "Cancel closes the flow")
    }

    func testAFileWithoutPasswordOpensThePreviewWithAccountsAlreadyHere() {
        app = .launchedForBackupImport(flagOn: true, incoming: "plain")

        XCTAssertTrue(app.descendants(matching: .any)["backup.import.preview.header"].firstMatch.waitForExistence(timeout: 30),
                      "The preview of the incoming file")
        XCTAssertTrue(app.descendants(matching: .any)["backup.import.preview.alreadyHere"].firstMatch.exists,
                      "The fake accounts are already on this iPhone")
        let importButton = app.buttons["backup.import.preview.import"].firstMatch
        app.scrollToImportElement(importButton)
        XCTAssertTrue(importButton.isEnabled)
    }

    func testAProtectedFileAsksForThePassword() {
        app = .launchedForBackupImport(flagOn: true, incoming: "protected")

        let field = app.secureTextFields["backup.import.password"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30), "The password screen")
        XCTAssertFalse(app.buttons["backup.import.openButton"].firstMatch.isEnabled, "Open needs a password")

        field.tap()
        field.typeText("Wrong-Password")
        app.buttons["backup.import.openButton"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["backup.import.wrongPassword"].firstMatch.waitForExistence(timeout: 10), "Incorrect password")

        app.buttons["backup.import.forgotPassword"].firstMatch.tap()
        XCTAssertTrue(app.buttons["backup.import.forgot.connectManually"].firstMatch.waitForExistence(timeout: 3), "Forgot password sheet")
        app.buttons["Close"].firstMatch.tap()

        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        field.typeText("Northwind-Backup-2026")
        app.buttons["backup.import.openButton"].firstMatch.tap()

        XCTAssertTrue(app.descendants(matching: .any)["backup.import.preview.header"].firstMatch.waitForExistence(timeout: 30),
                      "The right password opens the preview")
    }

    func testImportingShowsTheResult() {
        app = .launchedForBackupImport(flagOn: true, incoming: "plain")
        XCTAssertTrue(app.descendants(matching: .any)["backup.import.preview.header"].firstMatch.waitForExistence(timeout: 30))

        let importButton = app.buttons["backup.import.preview.import"].firstMatch
        app.scrollToImportElement(importButton)
        importButton.tap()

        let done = app.buttons["backup.import.result.doneButton"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 60), "The result screen")
        XCTAssertTrue(app.descendants(matching: .any)["backup.import.result.done"].firstMatch.exists)
        done.tap()
        XCTAssertFalse(done.waitForExistence(timeout: 3), "Done closes the flow")
    }

    func testAWriteFailureStopsTheImportWithoutChanges() {
        app = .launchedForBackupImport(flagOn: true, incoming: "plain", scenario: "restoreFailure")
        XCTAssertTrue(app.descendants(matching: .any)["backup.import.preview.header"].firstMatch.waitForExistence(timeout: 30))

        let importButton = app.buttons["backup.import.preview.import"].firstMatch
        app.scrollToImportElement(importButton)
        importButton.tap()

        XCTAssertTrue(app.descendants(matching: .any)["backup.import.stopped"].firstMatch.waitForExistence(timeout: 30),
                      "Import stopped. Nothing was changed on this iPhone.")
        app.buttons["backup.import.stopped.back"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["backup.import.preview.header"].firstMatch.waitForExistence(timeout: 10),
                      "Back to the selection")
    }
}

private extension XCUIApplication {

    /// Fake data in English, the `fullBackup` flag as asked and, when set,
    /// a fake incoming backup (`plain` or `protected`).
    static func launchedForBackupImport(flagOn: Bool, incoming: String? = nil, scenario: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.fullBackup", flagOn ? "YES" : "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        if let incoming {
            app.launchArguments += ["-StackFakeBackupIncoming", incoming]
        }
        if let scenario {
            app.launchArguments += ["-StackFakeBackupScenario", scenario]
        }
        app.launchForUITests()
        return app
    }

    func opensSettingsForImport(file: StaticString = #filePath, line: UInt = #line) {
        let settingsTab = tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The Settings tab", file: file, line: line)
        settingsTab.tap()
        XCTAssertTrue(buttons["settings.accounts"].firstMatch.waitForExistence(timeout: 15), "Settings is up", file: file, line: line)
    }

    /// Swipes up until `element` is hittable (a lazy List builds rows late).
    func scrollToImportElement(_ element: XCUIElement) {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < 12 {
            swipeUp()
            swipes += 1
        }
    }
}
