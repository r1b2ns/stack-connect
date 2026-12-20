import XCTest

/// The onboarding's restore from a backup (plan `full-backup.md` §7), over
/// the fake data (`-StackFakeShowOnboarding YES`). Written to run on
/// request only (see CLAUDE.md, UI Tests).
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
        app = .launchedOnboarding(flagOn: true)

        let restore = app.buttons["onboarding.secondary"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 30), "Already a user: restore from a backup")
        restore.tap()

        XCTAssertTrue(app.buttons["backup.import.chooseFile"].firstMatch.waitForExistence(timeout: 10), "The import flow, on Choose File")
        app.buttons["backup.import.close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["onboarding.primary"].firstMatch.waitForExistence(timeout: 5), "Back on the welcome page")
    }

    func testNoRestoreWithTheFlagOff() {
        app = .launchedOnboarding(flagOn: false)

        XCTAssertTrue(app.buttons["onboarding.primary"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["onboarding.secondary"].firstMatch.exists)
    }

    func testAnIncomingBackupIsRestoredInsideTheOnboarding() {
        app = .launchedOnboarding(flagOn: true, incoming: "plain")

        XCTAssertTrue(app.descendants(matching: .any)["backup.import.preview.header"].firstMatch.waitForExistence(timeout: 30),
                      "The incoming backup opens over the onboarding")
        let importButton = app.buttons["backup.import.preview.import"].firstMatch
        var swipes = 0
        while !(importButton.exists && importButton.isHittable) && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
        importButton.tap()

        let done = app.buttons["backup.import.result.doneButton"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 60), "The result screen")
        done.tap()

        // On to the profile, then the first connect loop lists the accounts
        // that came from the backup.
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.profile.developer"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["onboarding.profile.developer"].firstMatch.tap()
        app.buttons["onboarding.primary"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.connect.fromBackup"].firstMatch.waitForExistence(timeout: 10),
                      "From backup · N")
    }
}

private extension XCUIApplication {

    static func launchedOnboarding(flagOn: Bool, incoming: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeShowOnboarding", "YES",
            "-StackFakePushDelay", "0",
            "-featureFlag.fullBackup", flagOn ? "YES" : "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        if let incoming {
            app.launchArguments += ["-StackFakeBackupIncoming", incoming]
        }
        app.launchForUITests()
        return app
    }
}
