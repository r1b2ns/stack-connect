import XCTest

/// Regression: Settings › "Delete All Accounts" left the app half full
/// (projects, widgets, Today's caches) instead of a fresh install's state.
/// On fake data with flag `projects` ON (the Trailhead demo project), the
/// reset must bring back the empty Home, and a relaunch without
/// `-StackFakeDataReset` must not seed the demo data again.
final class DeleteAllAccountsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testDeleteAllAccountsReturnsToTheEmptyHomeAndStaysEmptyAfterRelaunch() {
        app = .launchedForDeleteAll(resetsFakeStore: true)
        let projects = app.buttons["home.projects"].firstMatch
        XCTAssertTrue(projects.waitForExistence(timeout: 20), "The seeded Home shows the Projects card")

        let settingsTab = app.tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10), "The Settings tab")
        settingsTab.tap()

        // The row sits near the bottom of a lazy List: scroll it into the
        // hierarchy first.
        XCTAssertTrue(app.buttons["settings.accounts"].firstMatch.waitForExistence(timeout: 15), "Settings is up")
        let deleteAll = app.buttons["settings.deleteAllAccounts"].firstMatch
        var swipes = 0
        while !(deleteAll.exists && deleteAll.isHittable) && swipes < 15 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(deleteAll.waitForExistence(timeout: 5), "Delete All Accounts shows with accounts")
        deleteAll.tap()

        let confirm = app.buttons["settings.confirmDeleteAllAccounts"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "The confirmation's Delete All button")
        confirm.tap()

        app.assertsEmptyHome(context: "after the reset")

        // Relaunch without -StackFakeDataReset: no demo data seeded again.
        app.terminate()
        app = .launchedForDeleteAll(resetsFakeStore: false)
        app.assertsEmptyHome(context: "after a relaunch")
    }
}

private extension XCUIApplication {

    /// Fake data with flag `projects` ON, the Apps tab as the first tab,
    /// in English, without the connection guide.
    static func launchedForDeleteAll(resetsFakeStore: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-featureFlag.projects", "YES",
            "-featureFlag.today", "NO",
            "-featureFlag.appleIdSignIn", "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        if resetsFakeStore {
            app.launchArguments += ["-StackFakeDataReset", "YES"]
        }
        app.launchForUITests()
        return app
    }

    /// The Apps tab is selected and shows the no-accounts call to action,
    /// without the Projects card nor the Accounts card.
    func assertsEmptyHome(context: String, file: StaticString = #filePath, line: UInt = #line) {
        let connect = buttons["firstAccount.addAccount"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 20), "The empty Home's call to action \(context)", file: file, line: line)
        XCTAssertFalse(buttons["home.projects"].exists, "No Projects card \(context)", file: file, line: line)
        XCTAssertFalse(buttons["Trailhead"].exists, "No demo project \(context)", file: file, line: line)
    }
}
