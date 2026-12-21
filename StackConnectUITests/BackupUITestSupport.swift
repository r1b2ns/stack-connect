import XCTest

/// Shared launch and navigation helpers of the backup UI tests (plan
/// `full-backup.md`), over the DEBUG fake data mode. Launch arguments:
/// `-StackFakeBackupIncoming plain|protected|scexport` (a file opened as if
/// from Files), `-StackFakeBackupScenario <scenario>` (failure paths),
/// `-StackFakeDataEmpty YES` (a fresh device), `-StackFakeShowOnboarding YES`.
enum BackupUITest {

    /// The password of a `protected` fake incoming file.
    static let password = "Northwind-Backup-2026"

    /// The seeded fake accounts are all named this way.
    static let accountName = "Northwind Labs"

    /// Fake data in English with the `fullBackup` flag as asked.
    static func launch(
        flagOn: Bool = true,
        incoming: String? = nil,
        scenario: String? = nil,
        emptyStore: Bool = false,
        reset: Bool = true,
        onboarding: Bool = false,
        extra: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = [
            "-StackFakeData", "YES",
            "-featureFlag.fullBackup", flagOn ? "YES" : "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-StackFakePushDelay", "0",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        if reset { arguments += ["-StackFakeDataReset", "YES"] }
        if emptyStore { arguments += ["-StackFakeDataEmpty", "YES"] }
        if onboarding { arguments += ["-StackFakeShowOnboarding", "YES"] }
        if let incoming { arguments += ["-StackFakeBackupIncoming", incoming] }
        if let scenario { arguments += ["-StackFakeBackupScenario", scenario] }
        app.launchArguments = arguments + extra
        app.launchForUITests()
        return app
    }
}

extension XCUIApplication {

    /// Any element by accessibility identifier.
    func backup(_ identifier: String) -> XCUIElement {
        descendants(matching: .any)[identifier].firstMatch
    }

    /// Swipes up until `element` is hittable (a lazy List builds rows late).
    func scrollToBackup(_ element: XCUIElement, maxSwipes: Int = 12) {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < maxSwipes {
            swipeUp()
            swipes += 1
        }
    }

    /// Swipes down until `element` is hittable.
    func scrollUpToBackup(_ element: XCUIElement, maxSwipes: Int = 12) {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < maxSwipes {
            swipeDown()
            swipes += 1
        }
    }

    func openSettingsTab(file: StaticString = #filePath, line: UInt = #line) {
        let settingsTab = tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The Settings tab", file: file, line: line)
        settingsTab.tap()
        XCTAssertTrue(buttons["settings.accounts"].firstMatch.waitForExistence(timeout: 15), "Settings is up", file: file, line: line)
    }

    /// Settings › Backup › Import Backup.
    func openImportFromSettings(file: StaticString = #filePath, line: UInt = #line) {
        openSettingsTab(file: file, line: line)
        let row = buttons["settings.backup.import"].firstMatch
        scrollToBackup(row)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings › Backup › Import Backup", file: file, line: line)
        row.tap()
    }

    /// Settings › Backup › Export Backup.
    func openExportFromSettings(file: StaticString = #filePath, line: UInt = #line) {
        openSettingsTab(file: file, line: line)
        let row = buttons["settings.backup.export"].firstMatch
        scrollToBackup(row)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings › Backup › Export Backup", file: file, line: line)
        row.tap()
    }

    /// Waits for the preview of the incoming file.
    func waitForBackupPreview(timeout: TimeInterval = 45, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(backup("backup.import.preview.header").waitForExistence(timeout: timeout), "The backup preview", file: file, line: line)
    }

    /// "Import N items" on the preview.
    func tapImportOnPreview(file: StaticString = #filePath, line: UInt = #line) {
        let button = buttons["backup.import.preview.import"].firstMatch
        scrollToBackup(button)
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Import N items", file: file, line: line)
        button.tap()
    }

    /// Waits for the result screen after an import ("X of Y items imported").
    func waitForImportResult(timeout: TimeInterval = 90, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(backup("backup.import.result.done").waitForExistence(timeout: timeout), "The import result", file: file, line: line)
    }

    /// "Done" of the result screen.
    func finishImport(file: StaticString = #filePath, line: UInt = #line) {
        let done = buttons["backup.import.result.doneButton"].firstMatch
        scrollToBackup(done)
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Done", file: file, line: line)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10), "Done closes the flow", file: file, line: line)
    }

    /// A static text whose label contains `text`.
    func backupText(containing text: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    /// Settings › Accounts.
    func openAccountsList(file: StaticString = #filePath, line: UInt = #line) {
        openSettingsTab(file: file, line: line)
        let row = buttons["settings.accounts"].firstMatch
        scrollUpToBackup(row)
        row.tap()
    }
}
