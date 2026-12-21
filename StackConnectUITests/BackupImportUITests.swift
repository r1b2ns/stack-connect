import XCTest

/// Backup import (plan `full-backup.md` §5.2, §6), on fake data. The file
/// comes from `-StackFakeBackupIncoming`: a backup of the fake data built at
/// launch and opened as if from Files (so every account is "Already here"),
/// or a `.scexport`. A fresh device is `-StackFakeDataEmpty YES` after a
/// launch that built the file. Run on request only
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

    // MARK: - Entry

    func testTheImportRowIsHiddenWithTheFlagOff() {
        app = BackupUITest.launch(flagOn: false)
        app.openSettingsTab()

        app.scrollToBackup(app.buttons["settings.deleteAllAccounts"].firstMatch)
        XCTAssertFalse(app.buttons["settings.backup.import"].firstMatch.exists, "No Import Backup while the flag is OFF")
    }

    func testChooseFileOpensThePicker() {
        app = BackupUITest.launch()
        app.openImportFromSettings()

        let chooseFile = app.buttons["backup.import.chooseFile"].firstMatch
        XCTAssertTrue(chooseFile.waitForExistence(timeout: 5), "Choose File")
        chooseFile.tap()
        // The system picker (iOS 26: an X button labeled Close; earlier: Cancel).
        // Our own Cancel (`backup.import.close`) is left out of the match.
        let pickerClose = app.buttons.matching(NSPredicate(
            format: "(label == 'Close' OR label == 'Cancel') AND identifier != 'backup.import.close'"
        )).firstMatch
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10), "The system file picker")
        XCTAssertTrue(pickerClose.waitForExistence(timeout: 5), "The picker's close button")
        pickerClose.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 10), "The picker closed")
        XCTAssertTrue(chooseFile.isHittable, "Back on Choose File")

        app.buttons["backup.import.close"].firstMatch.tap()
        XCTAssertTrue(chooseFile.waitForNonExistence(timeout: 3), "Cancel closes the flow")
    }

    func testAnIncomingFileWithTheFlagOffIsNotAvailable() {
        app = BackupUITest.launch(flagOn: false, incoming: "plain")

        let alert = app.alerts["Backups are not available yet"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 45), "Backups are not available yet")
        alert.buttons["OK"].tap()
        XCTAssertFalse(app.backup("backup.import.preview.header").exists, "No import")
    }

    func testAnAccountExportIsNotABackup() {
        app = BackupUITest.launch(incoming: "scexport")

        let alert = app.alerts["This file is not a backup"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 30), "This file is not a backup")
        XCTAssertTrue(alert.buttons["Import the Account"].exists)
        alert.buttons["Choose Another File"].tap()
        XCTAssertTrue(app.buttons["backup.import.chooseFile"].firstMatch.waitForExistence(timeout: 5), "Back on Choose File")
    }

    // MARK: - Preview

    func testAPlainFileOpensThePreviewWithAccountsAlreadyHere() {
        app = BackupUITest.launch(incoming: "plain")
        app.waitForBackupPreview()

        XCTAssertTrue(app.backup("backup.import.preview.alreadyHere").exists, "The fake accounts are already on this iPhone")
        let picker = app.segmentedControls["backup.import.preview.conflictChoice"].firstMatch
        XCTAssertTrue(picker.exists, "Replace / Keep both / Skip")
        XCTAssertTrue(picker.buttons["Replace"].isSelected, "Replace by default")

        let importButton = app.buttons["backup.import.preview.import"].firstMatch
        app.scrollToBackup(importButton)
        XCTAssertTrue(importButton.isEnabled)
    }

    func testDeselectingEverythingDisablesImport() {
        app = BackupUITest.launch(incoming: "plain")
        app.waitForBackupPreview()

        let selectAll = app.buttons["backup.import.preview.selectAll"].firstMatch
        app.scrollToBackup(selectAll)
        selectAll.tap()
        XCTAssertFalse(app.buttons["backup.import.preview.account"].firstMatch.isSelected, "Accounts unchecked")

        for item in ["projects", "home", "favorites", "push", "authenticator", "preferences"] {
            let row = app.buttons["backup.import.preview.data.\(item)"].firstMatch
            app.scrollToBackup(row, maxSwipes: 6)
            if row.exists && row.isSelected { row.tap() }
        }

        let importButton = app.buttons["backup.import.preview.import"].firstMatch
        app.scrollToBackup(importButton)
        XCTAssertFalse(importButton.isEnabled, "Nothing selected: Import is off")
    }

    // MARK: - Password

    func testAProtectedFileWrongPasswordForgotAndRightPassword() {
        app = BackupUITest.launch(incoming: "protected")

        let field = app.secureTextFields["backup.import.password"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 45), "The password screen")
        XCTAssertFalse(app.buttons["backup.import.openButton"].firstMatch.isEnabled, "Open needs a password")

        field.tap()
        field.typeText("Wrong-Password")
        app.buttons["backup.import.openButton"].firstMatch.tap()
        XCTAssertTrue(app.backup("backup.import.wrongPassword").waitForExistence(timeout: 20), "Incorrect password or damaged file")
        XCTAssertTrue(app.buttons["backup.import.anotherFile"].firstMatch.exists, "Another File")

        app.buttons["backup.import.forgotPassword"].firstMatch.tap()
        XCTAssertTrue(app.buttons["backup.import.forgot.connectManually"].firstMatch.waitForExistence(timeout: 3), "Forgot password sheet")
        XCTAssertTrue(app.buttons["backup.import.forgot.anotherFile"].firstMatch.exists)
        app.buttons["Close"].firstMatch.tap()

        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20))
        field.typeText(BackupUITest.password)
        app.buttons["backup.import.openButton"].firstMatch.tap()

        app.waitForBackupPreview(timeout: 30)
    }

    func testWrongPasswordThenAnotherFileGoesBackToChooseFile() {
        app = BackupUITest.launch(incoming: "protected")

        let field = app.secureTextFields["backup.import.password"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 45))
        field.tap()
        field.typeText("Wrong-Password")
        app.buttons["backup.import.openButton"].firstMatch.tap()
        let another = app.buttons["backup.import.anotherFile"].firstMatch
        XCTAssertTrue(another.waitForExistence(timeout: 20))
        another.tap()

        XCTAssertTrue(app.buttons["backup.import.chooseFile"].firstMatch.waitForExistence(timeout: 5)
                      || app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 5),
                      "Choose File again (or the picker itself)")
    }

    func testANewerBackupAsksToUpdate() {
        app = BackupUITest.launch(incoming: "plain", scenario: "newerSchema")

        let alert = app.alerts["Update StackConnect"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 45), "Update StackConnect")
        XCTAssertTrue(alert.buttons["Open the App Store"].exists)
        alert.buttons["Cancel"].tap()
        XCTAssertFalse(app.backup("backup.import.preview.header").exists, "Nothing opened")
    }

    // MARK: - Conflicts and result

    func testReplaceImportsEverything() {
        app = BackupUITest.launch(incoming: "plain")
        app.waitForBackupPreview()
        app.tapImportOnPreview()
        app.waitForImportResult()

        XCTAssertTrue(app.backupText(containing: "items imported").exists)
        let summary = app.backupText(containing: "items imported").label
        let numbers = summary.split(separator: " ").compactMap { Int($0) }
        XCTAssertEqual(numbers.count, 2, summary)
        XCTAssertEqual(numbers.first, numbers.last, "Every item imported: \(summary)")
        XCTAssertFalse(app.backup("backup.import.result.notImportedItem").exists)

        app.finishImport()
        app.openAccountsList()
        XCTAssertTrue(app.backupText(containing: BackupUITest.accountName).waitForExistence(timeout: 10))
        XCTAssertFalse(app.backupText(containing: "\(BackupUITest.accountName) (2)").exists, "Replace adds no copy")
    }

    /// Regression: tapping "Import N items" pushed a blank screen that never
    /// imported (an empty `.importing` body never ran `start()`). The progress
    /// screen must show right away, then the result.
    func testImportShowsTheProgressThenTheResult() {
        app = BackupUITest.launch(incoming: "plain", extra: ["-StackFakeBackupStepPause", "1"])
        app.waitForBackupPreview()
        app.tapImportOnPreview()

        XCTAssertTrue(app.backup("backup.import.progress").waitForExistence(timeout: 15), "The import progress shows after Import")
        app.waitForImportResult()
        XCTAssertTrue(app.backupText(containing: "items imported").exists)
    }

    func testKeepBothAddsACopy() {
        app = BackupUITest.launch(incoming: "plain")
        app.waitForBackupPreview()

        let picker = app.segmentedControls["backup.import.preview.conflictChoice"].firstMatch
        picker.buttons["Keep Both"].tap()
        XCTAssertTrue(picker.buttons["Keep Both"].isSelected)
        app.tapImportOnPreview()
        app.waitForImportResult()
        app.finishImport()

        app.openAccountsList()
        XCTAssertTrue(app.backupText(containing: "\(BackupUITest.accountName) (2)").waitForExistence(timeout: 10),
                      "Keep both adds \"Northwind Labs (2)\" in Settings › Accounts")
    }

    func testSkipLeavesTheAccountAsItIs() {
        app = BackupUITest.launch(incoming: "plain")
        app.waitForBackupPreview()

        app.segmentedControls["backup.import.preview.conflictChoice"].firstMatch.buttons["Skip"].tap()
        app.tapImportOnPreview()
        app.waitForImportResult()

        let skipped = app.backupText(containing: "Skipped")
        app.scrollToBackup(skipped)
        XCTAssertTrue(skipped.exists, "Not imported: Skipped, kept as it was on this iPhone")
        XCTAssertTrue(app.backup("backup.import.result.notImportedItem").exists)
    }

    func testTheResultOffersRestorePurchasesAndNotifications() {
        app = BackupUITest.launch(incoming: "plain")
        app.waitForBackupPreview()
        app.tapImportOnPreview()
        app.waitForImportResult()

        let restore = app.buttons["backup.import.result.restorePurchases"].firstMatch
        app.scrollToBackup(restore)
        XCTAssertTrue(restore.exists, "Restore Purchases")
        let notifications = app.buttons["backup.import.result.allowNotifications"].firstMatch
        app.scrollToBackup(notifications)
        XCTAssertTrue(notifications.exists, "Allow Notifications")

        restore.tap()
        XCTAssertTrue(app.backupText(containing: "restore").waitForExistence(timeout: 10)
                      || app.backupText(containing: "Restore").exists, "Restore runs and answers")
    }

    // MARK: - Failures

    func testAStoppedImportCanTryAgain() {
        app = BackupUITest.launch(incoming: "plain", scenario: "restoreFailure")
        app.waitForBackupPreview()
        app.tapImportOnPreview()

        XCTAssertTrue(app.backup("backup.import.stopped").waitForExistence(timeout: 60),
                      "Import stopped. Nothing was changed on this iPhone.")
        app.buttons["backup.import.stopped.tryAgain"].firstMatch.tap()
        app.waitForImportResult()
    }

    func testAStoppedImportCanGoBackToTheSelection() {
        app = BackupUITest.launch(incoming: "plain", scenario: "restoreFailure")
        app.waitForBackupPreview()
        app.tapImportOnPreview()

        XCTAssertTrue(app.backup("backup.import.stopped").waitForExistence(timeout: 60))
        app.buttons["backup.import.stopped.back"].firstMatch.tap()

        let importButton = app.buttons["backup.import.preview.import"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 10), "Back to the selection")
        importButton.tap()
        app.waitForImportResult()
    }

    func testAnItemThatFailsIsListedAsNotImported() {
        app = BackupUITest.launch(incoming: "plain", scenario: "itemFailure")
        app.waitForBackupPreview()
        app.tapImportOnPreview()
        app.waitForImportResult()

        let failed = app.backupText(containing: "Could not be saved on this iPhone")
        app.scrollToBackup(failed)
        XCTAssertTrue(failed.exists, "Not imported: Could not be saved on this iPhone")
    }

    func testAFailedFirstSyncNeedsAttention() {
        app = BackupUITest.launch(incoming: "plain", scenario: "firstSyncFailure")
        app.waitForBackupPreview()
        app.tapImportOnPreview()
        app.waitForImportResult()

        XCTAssertTrue(app.backup("backup.import.result.attention").waitForExistence(timeout: 60), "Needs attention")
    }

    // MARK: - Fresh device

    func testAFreshDeviceImportsEverythingWithTheFromBackupBadge() {
        // Launch 1 builds the backup of the seeded fake data.
        app = BackupUITest.launch(incoming: "plain")
        app.waitForBackupPreview()
        app.terminate()

        // Launch 2: an empty store opens the file the first launch built.
        app = BackupUITest.launch(incoming: "plain", emptyStore: true, reset: false)
        app.waitForBackupPreview()
        XCTAssertFalse(app.backup("backup.import.preview.alreadyHere").exists, "Nothing is already here")
        app.tapImportOnPreview()
        app.waitForImportResult()
        XCTAssertFalse(app.backup("backup.import.result.notImportedItem").exists, "Everything imported")
        app.finishImport()

        app.openAccountsList()
        let account = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", BackupUITest.accountName)).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "The restored accounts are in Settings › Accounts")
        account.tap()
        let gear = app.buttons["accountSettingsButton"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 15), "The account's content screen")
        gear.tap()
        XCTAssertTrue(app.backup("accountDetail.fromBackup").waitForExistence(timeout: 10), "From backup badge")
    }
}
