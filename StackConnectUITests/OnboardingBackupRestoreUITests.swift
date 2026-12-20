import XCTest

/// The onboarding's restore from a backup (plan `full-backup.md` §7), over
/// the fake data (`-StackFakeShowOnboarding YES`). The fake incoming backup
/// carries the Marketing role, three code hosts, two App Store Connect
/// accounts, one Firebase account and the seeded projects. Run on request
/// only (`-only-testing:StackConnectUITests/OnboardingBackupRestoreUITests`).
final class OnboardingBackupRestoreUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testWelcomeOpensTheImportFlow() {
        app = BackupUITest.launch(onboarding: true)

        let restore = app.buttons["onboarding.secondary"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 30), "Already a user: restore from a backup")
        XCTAssertEqual(restore.label, "Already a user: restore from a backup")
        restore.tap()

        XCTAssertTrue(app.buttons["backup.import.chooseFile"].firstMatch.waitForExistence(timeout: 10), "The import flow, on Choose File")
        app.buttons["backup.import.close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["onboarding.primary"].firstMatch.waitForExistence(timeout: 5), "Back on the welcome page")
    }

    func testNoRestoreWithTheFlagOff() {
        app = BackupUITest.launch(flagOn: false, onboarding: true)

        XCTAssertTrue(app.buttons["onboarding.primary"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["onboarding.secondary"].firstMatch.exists)
    }

    func testAnIncomingBackupIsRestoredInsideTheOnboarding() {
        app = BackupUITest.launch(incoming: "plain", onboarding: true)

        app.waitForBackupPreview()
        app.tapImportOnPreview()
        app.waitForImportResult()
        app.finishImport()

        assertTheOnboardingGoesOnWithTheBackup()
    }

    func testAFreshDeviceRestoresThroughTheOnboarding() {
        // Launch 1 builds the backup of the seeded fake data.
        app = BackupUITest.launch(incoming: "plain")
        app.waitForBackupPreview()
        app.terminate()

        // Launch 2: a fresh device, the onboarding, the file from launch 1.
        app = BackupUITest.launch(incoming: "plain", emptyStore: true, reset: false, onboarding: true)
        app.waitForBackupPreview()
        XCTAssertFalse(app.backup("backup.import.preview.alreadyHere").exists, "Nothing is already here")
        app.tapImportOnPreview()
        app.waitForImportResult()
        app.finishImport()

        assertTheOnboardingGoesOnWithTheBackup()
    }

    // MARK: - Helpers

    /// Profile (role from the backup) → Code, Mobile and Analytics loops
    /// with their "From backup · N" → "Your projects are back".
    private func assertTheOnboardingGoesOnWithTheBackup(file: StaticString = #filePath, line: UInt = #line) {
        let marketing = app.buttons["onboarding.profile.marketing"].firstMatch
        XCTAssertTrue(marketing.waitForExistence(timeout: 15), "On to the profile", file: file, line: line)
        XCTAssertTrue(marketing.isSelected, "The role from the backup is pre-selected", file: file, line: line)
        let primary = app.buttons["onboarding.primary"].firstMatch
        XCTAssertTrue(primary.isEnabled, file: file, line: line)
        primary.tap()

        for count in [3, 2, 1] {
            let header = app.backupText(containing: "From backup · \(count)")
            XCTAssertTrue(header.waitForExistence(timeout: 10), "A connect loop with From backup · \(count)", file: file, line: line)
            XCTAssertTrue(app.backupText(containing: "These came from your backup").exists, file: file, line: line)
            let status = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Synced", "Syncing", "Sync failed"])).firstMatch
            XCTAssertTrue(status.exists, "Each restored account shows its sync status", file: file, line: line)
            XCTAssertTrue(primary.waitForExistence(timeout: 5), file: file, line: line)
            XCTAssertTrue(primary.isEnabled, "Restored accounts don't lock Continue", file: file, line: line)
            primary.tap()
        }

        XCTAssertTrue(app.backupText(containing: "Your projects are back").waitForExistence(timeout: 10),
                      "Projects: Your projects are back", file: file, line: line)
        XCTAssertTrue(app.backup("onboarding.projects.restored").exists, file: file, line: line)
        XCTAssertEqual(app.buttons["onboarding.secondary"].firstMatch.label, "Create another project", file: file, line: line)
    }
}
