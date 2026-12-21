import XCTest

/// Settings › Backup › Export backup (plan `full-backup.md` §5.2, §6.6), on
/// fake data. Run on request only
/// (`-only-testing:StackConnectUITests/BackupExportUITests`).
final class BackupExportUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Flag

    func testTheBackupSectionIsHiddenWithTheFlagOff() {
        app = BackupUITest.launch(flagOn: false)
        app.openSettingsTab()

        app.scrollToBackup(app.buttons["settings.deleteAllAccounts"].firstMatch)
        XCTAssertFalse(app.buttons["settings.backup.export"].firstMatch.exists, "No Settings › Backup while the flag is OFF")
        XCTAssertFalse(app.buttons["settings.backup.import"].firstMatch.exists)
    }

    // MARK: - Form

    func testTheFormDefaults() {
        app = BackupUITest.launch()
        app.openExportFromSettings()

        let firstAccount = app.buttons["backup.export.account"].firstMatch
        XCTAssertTrue(firstAccount.waitForExistence(timeout: 10), "The accounts list")
        XCTAssertTrue(firstAccount.isSelected, "Every account is checked")

        let projects = app.buttons["backup.export.data.projects"].firstMatch
        app.scrollToBackup(projects)
        XCTAssertTrue(projects.isSelected, "Projects checked by default")
        let authenticator = app.buttons["backup.export.data.authenticator"].firstMatch
        app.scrollToBackup(authenticator)
        XCTAssertTrue(authenticator.isSelected, "Authenticator checked by default (D2, changed 2026-12-21)")

        let protect = app.switches["backup.export.protect"].firstMatch
        app.scrollToBackup(protect)
        XCTAssertEqual(protect.value as? String, "1", "Password protection ON by default")

        let export = app.buttons["backup.export.export"].firstMatch
        app.scrollToBackup(export)
        XCTAssertTrue(export.exists, "The Export button")
        XCTAssertFalse(export.isEnabled, "Disabled until a password is set")
    }

    func testSelectAllAndDeselectAll() {
        app = BackupUITest.launch()
        app.openExportFromSettings()

        let firstAccount = app.buttons["backup.export.account"].firstMatch
        XCTAssertTrue(firstAccount.waitForExistence(timeout: 10))
        let toggle = app.buttons["backup.export.selectAll"].firstMatch
        XCTAssertEqual(toggle.label, "Deselect All")

        toggle.tap()
        XCTAssertFalse(firstAccount.isSelected, "Deselect All clears the accounts")
        XCTAssertEqual(toggle.label, "Select All")

        toggle.tap()
        XCTAssertTrue(firstAccount.isSelected, "Select All checks them again")

        firstAccount.tap()
        XCTAssertFalse(firstAccount.isSelected, "One account can be unchecked")
        XCTAssertEqual(toggle.label, "Select All")
    }

    func testPasswordMismatchStrengthAndGenerate() {
        app = BackupUITest.launch()
        app.openExportFromSettings()

        let password = app.secureTextFields["backup.export.password"].firstMatch
        app.scrollToBackup(password)
        password.tap()
        password.typeText("Northwind-Backup-2026")
        XCTAssertTrue(app.backup("passwordStrength").waitForExistence(timeout: 3), "The strength meter")

        let confirm = app.secureTextFields["backup.export.confirmPassword"].firstMatch
        confirm.tap()
        confirm.typeText("Northwind-Backup-2025")
        XCTAssertTrue(app.backup("backup.export.passwordsMismatch").waitForExistence(timeout: 3), "The mismatch error")

        let export = app.buttons["backup.export.export"].firstMatch
        app.scrollToBackup(export)
        XCTAssertFalse(export.isEnabled, "Mismatching passwords keep Export off")

        let generate = app.buttons["backup.export.generatePassword"].firstMatch
        app.scrollUpToBackup(generate)
        generate.tap()
        XCTAssertTrue(app.backup("backup.export.generatedPassword").waitForExistence(timeout: 3),
                      "The generated password shows with its copy button")
        XCTAssertFalse(app.backup("backup.export.passwordsMismatch").exists)
        app.scrollToBackup(export)
        XCTAssertTrue(export.isEnabled, "Matching passwords enable the export")
    }

    func testTurningThePasswordOffShowsTheWarning() {
        app = BackupUITest.launch()
        app.openExportFromSettings()

        turnPasswordOff()

        XCTAssertTrue(app.backup("backup.export.noPasswordWarning").waitForExistence(timeout: 3), "The no-password warning card")
        let export = app.buttons["backup.export.export"].firstMatch
        app.scrollToBackup(export)
        XCTAssertTrue(export.isEnabled)
    }

    // MARK: - Export

    func testAnExportWithoutPasswordCreatesTheFileAndShares() {
        app = BackupUITest.launch()
        app.openExportFromSettings()
        turnPasswordOff()
        tapExport()

        assertFileCreatedAndShareSheet()
    }

    func testAnExportWithPasswordCreatesTheFile() {
        app = BackupUITest.launch()
        app.openExportFromSettings()

        let generate = app.buttons["backup.export.generatePassword"].firstMatch
        app.scrollToBackup(generate)
        generate.tap()
        tapExport()

        assertFileCreatedAndShareSheet()
    }

    func testClosingTheShareSheetWithoutSavingOffersShareAgain() {
        app = BackupUITest.launch()
        app.openExportFromSettings()
        turnPasswordOff()
        tapExport()
        assertFileCreatedAndShareSheet()

        closeShareSheet()
        XCTAssertTrue(app.backup("backup.export.notSaved").waitForExistence(timeout: 5), "The file was not saved anywhere")
        let shareAgain = app.buttons["backup.export.shareAgain"].firstMatch
        XCTAssertTrue(shareAgain.exists, "Share")
        let done = app.buttons["backup.export.doneButton"].firstMatch
        app.scrollToBackup(done)
        XCTAssertTrue(done.exists, "Done")

        app.scrollUpToBackup(shareAgain)
        shareAgain.tap()
        XCTAssertTrue(shareSheet.waitForExistence(timeout: 10), "Share opens the share sheet again")
        closeShareSheet()
        app.scrollToBackup(done)
        done.tap()
        XCTAssertTrue(app.buttons["settings.backup.export"].firstMatch.waitForExistence(timeout: 5), "Done goes back to Settings")
    }

    // MARK: - Failures

    func testMissingCredentialsCancel() {
        app = BackupUITest.launch(scenario: "missingCredential")
        app.openExportFromSettings()
        turnPasswordOff()
        tapExport()

        let alert = missingCredentialsAlert()
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.backup("backup.export.done").exists, "Nothing exported")
        XCTAssertTrue(app.buttons["backup.export.export"].firstMatch.exists, "Back on the form")
    }

    func testMissingCredentialsExportWithoutThem() {
        app = BackupUITest.launch(scenario: "missingCredential")
        app.openExportFromSettings()
        turnPasswordOff()
        tapExport()

        missingCredentialsAlert().buttons["Export Without Them"].tap()
        assertFileCreatedAndShareSheet()
    }

    func testMissingCredentialsReconnectOpensTheAccount() {
        app = BackupUITest.launch(scenario: "missingCredential")
        app.openExportFromSettings()
        turnPasswordOff()
        tapExport()

        missingCredentialsAlert().buttons["Reconnect Account"].tap()
        XCTAssertTrue(app.navigationBars[BackupUITest.accountName].firstMatch.waitForExistence(timeout: 10),
                      "The account's settings open")
        XCTAssertTrue(app.staticTexts["Firebase"].firstMatch.exists, "The Firebase account (no credentials in this scenario)")
    }

    func testAWriteFailureThenTryAgainSucceeds() {
        app = BackupUITest.launch(scenario: "writeFailure")
        app.openExportFromSettings()
        turnPasswordOff()
        tapExport()

        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 30), "Could not create the backup")
        XCTAssertFalse(app.backup("backup.export.done").exists)
        alert.buttons["Try Again"].tap()

        assertFileCreatedAndShareSheet()
    }

    // MARK: - Helpers

    private var shareSheet: XCUIElement { app.otherElements["ActivityListView"].firstMatch }

    private func turnPasswordOff() {
        let toggle = app.switches["backup.export.protect"].firstMatch
        app.scrollToBackup(toggle)
        toggle.switches.firstMatch.tap()
    }

    private func tapExport() {
        let export = app.buttons["backup.export.export"].firstMatch
        app.scrollToBackup(export)
        XCTAssertTrue(export.isEnabled, "Export is enabled")
        export.tap()
    }

    private func missingCredentialsAlert(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 20), "Some accounts can't go in the backup", file: file, line: line)
        XCTAssertTrue(alert.buttons["Export Without Them"].exists, file: file, line: line)
        XCTAssertTrue(alert.buttons["Reconnect Account"].exists, file: file, line: line)
        XCTAssertTrue(alert.buttons["Cancel"].exists, file: file, line: line)
        return alert
    }

    private func assertFileCreatedAndShareSheet(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.backup("backup.export.done").waitForExistence(timeout: 60), "File Created", file: file, line: line)
        XCTAssertTrue(shareSheet.waitForExistence(timeout: 15), "The share sheet opens over it", file: file, line: line)
    }

    private func closeShareSheet(file: StaticString = #filePath, line: UInt = #line) {
        // iOS 26 shows the share sheet as a popover without a close button:
        // tap outside it (its dismiss region). Earlier versions have a close button.
        let close = shareSheet.buttons["header.closeButton"].firstMatch
        if close.waitForExistence(timeout: 2) {
            close.tap()
        } else if app.otherElements["PopoverDismissRegion"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        } else {
            shareSheet.swipeDown(velocity: .fast)
        }
        XCTAssertTrue(shareSheet.waitForNonExistence(timeout: 10), "The share sheet closed", file: file, line: line)
    }
}
