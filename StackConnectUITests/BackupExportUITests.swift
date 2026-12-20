import XCTest

/// Settings › Backup › Export backup (plan `full-backup.md` §5.2), on fake
/// data with the `fullBackup` flag ON. Written with the feature; run only
/// on request (`-only-testing:StackConnectUITests/BackupExportUITests`).
final class BackupExportUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testTheBackupSectionIsHiddenWithTheFlagOff() {
        app = .launchedForBackup(flagOn: false)
        app.opensSettings()

        XCTAssertFalse(app.buttons["settings.backup.export"].firstMatch.waitForExistence(timeout: 3),
                       "No Settings › Backup while the flag is OFF")
    }

    func testTheExportFormDefaultsAndPasswordRules() {
        app = .launchedForBackup(flagOn: true)
        app.opensBackupExport()

        let export = app.buttons["backup.export.export"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 10), "The Export button")
        XCTAssertFalse(export.isEnabled, "Disabled until a password is set (protection is ON by default)")

        let password = app.secureTextFields["backup.export.password"].firstMatch
        app.scrollToBackupElement(password)
        password.tap()
        password.typeText("Northwind-Backup-2026")
        let confirm = app.secureTextFields["backup.export.confirmPassword"].firstMatch
        confirm.tap()
        confirm.typeText("Northwind-Backup-2025")

        XCTAssertTrue(app.staticTexts["backup.export.passwordsMismatch"].firstMatch.waitForExistence(timeout: 3), "The mismatch error")
        XCTAssertFalse(export.isEnabled)

        let generate = app.buttons["backup.export.generatePassword"].firstMatch
        app.scrollToBackupElement(generate)
        generate.tap()
        XCTAssertTrue(app.descendants(matching: .any)["backup.export.generatedPassword"].firstMatch.waitForExistence(timeout: 3),
                      "The generated password shows with its copy button")
        app.scrollToBackupElement(export)
        XCTAssertTrue(export.isEnabled, "Matching passwords enable the export")
    }

    func testTurningThePasswordOffShowsTheWarning() {
        app = .launchedForBackup(flagOn: true)
        app.opensBackupExport()

        let toggle = app.switches["backup.export.protect"].firstMatch
        app.scrollToBackupElement(toggle)
        toggle.switches.firstMatch.tap()

        XCTAssertTrue(app.descendants(matching: .any)["backup.export.noPasswordWarning"].firstMatch.waitForExistence(timeout: 3),
                      "The no-password warning card")
        let export = app.buttons["backup.export.export"].firstMatch
        app.scrollToBackupElement(export)
        XCTAssertTrue(export.isEnabled)
    }

    func testAnExportWithoutPasswordShowsTheFileCreated() {
        app = .launchedForBackup(flagOn: true)
        app.opensBackupExport()

        let toggle = app.switches["backup.export.protect"].firstMatch
        app.scrollToBackupElement(toggle)
        toggle.switches.firstMatch.tap()
        let export = app.buttons["backup.export.export"].firstMatch
        app.scrollToBackupElement(export)
        export.tap()

        // Fake accounts may have no credentials: export without them.
        let without = app.alerts.buttons.element(boundBy: 0)
        if without.waitForExistence(timeout: 3) { without.tap() }

        XCTAssertTrue(app.descendants(matching: .any)["backup.export.done"].firstMatch.waitForExistence(timeout: 30), "File Created")
        // The share sheet opens over it; closing it without saving shows the way out.
        let close = app.otherElements["ActivityListView"].buttons["header.closeButton"].firstMatch
        if close.waitForExistence(timeout: 10) {
            close.tap()
            XCTAssertTrue(app.descendants(matching: .any)["backup.export.notSaved"].firstMatch.waitForExistence(timeout: 5),
                          "The file was not saved anywhere")
        }
    }
}

private extension XCUIApplication {

    /// Fake data in English, the `fullBackup` flag as asked.
    static func launchedForBackup(flagOn: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.fullBackup", flagOn ? "YES" : "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
        return app
    }

    func opensSettings(file: StaticString = #filePath, line: UInt = #line) {
        let settingsTab = tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The Settings tab", file: file, line: line)
        settingsTab.tap()
        XCTAssertTrue(buttons["settings.accounts"].firstMatch.waitForExistence(timeout: 15), "Settings is up", file: file, line: line)
    }

    func opensBackupExport(file: StaticString = #filePath, line: UInt = #line) {
        opensSettings(file: file, line: line)
        let row = buttons["settings.backup.export"].firstMatch
        scrollToBackupElement(row)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings › Backup › Export Backup", file: file, line: line)
        row.tap()
    }

    /// Swipes up until `element` is hittable (a lazy List builds rows late).
    func scrollToBackupElement(_ element: XCUIElement) {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < 12 {
            swipeUp()
            swipes += 1
        }
    }
}
