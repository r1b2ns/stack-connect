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

        app.startsDeleteAllAccounts()

        app.assertsEmptyHome(context: "after the reset")

        // Relaunch without -StackFakeDataReset: no demo data seeded again.
        app.terminate()
        app = .launchedForDeleteAll(resetsFakeStore: false)
        app.assertsEmptyHome(context: "after a relaunch")
    }

    /// Regression: with many accounts the running screen of Delete All
    /// Accounts couldn't scroll. The accounts card sat outside any scroll
    /// view and squeezed the steps list to nothing. Twelve extra fake
    /// accounts (~15 or more in all, like a real device's) make the accounts
    /// overflow the screen at the default text size; the steps must still
    /// be reachable by scrolling, under the pinned header, and the deletion
    /// must still run through every account to its result.
    func testTheRunningResetScrollsToTheStepsWhenTheAccountsOverflow() {
        app = .launchedForDeleteAll(resetsFakeStore: true, extraArguments: [
            // Keeps the running screen up long enough to scroll it.
            "-StackFakeAccountDeletionHold", "60",
            // Every provider type, on top of the default accounts.
            "-StackFakeExtraAccounts", "12"
        ])
        app.startsDeleteAllAccounts()

        let progress = app.descendants(matching: .any)["accountDeletion.progress"].firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 15), "The running deletion screen with its pinned progress")

        let steps = app.descendants(matching: .any)["accountDeletion.steps"].firstMatch
        var swipes = 0
        while !(steps.exists && steps.isHittable) && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(steps.exists && steps.isHittable, "The steps list scrolls into view below the accounts")
        XCTAssertTrue(progress.isHittable, "The progress stays pinned at the top while scrolling")

        // Once the hold is over, every account is gone and the result shows.
        let startOver = app.buttons["accountDeletion.done"].firstMatch
        XCTAssertTrue(startOver.waitForExistence(timeout: 90), "The result screen after the hold")
        startOver.tap()
        app.assertsEmptyHome(context: "after deleting the crowded accounts")
    }
}

private extension XCUIApplication {

    /// Fake data with flag `projects` ON, the Apps tab as the first tab,
    /// in English, without the connection guide.
    static func launchedForDeleteAll(resetsFakeStore: Bool, extraArguments: [String] = []) -> XCUIApplication {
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
        app.launchArguments += extraArguments
        app.launchForUITests()
        return app
    }

    /// Settings › Delete All Accounts, confirmed.
    func startsDeleteAllAccounts(file: StaticString = #filePath, line: UInt = #line) {
        let settingsTab = tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10), "The Settings tab", file: file, line: line)
        settingsTab.tap()

        // The row sits near the bottom of a lazy List: scroll it into the
        // hierarchy first.
        XCTAssertTrue(buttons["settings.accounts"].firstMatch.waitForExistence(timeout: 15), "Settings is up", file: file, line: line)
        let deleteAll = buttons["settings.deleteAllAccounts"].firstMatch
        var swipes = 0
        while !(deleteAll.exists && deleteAll.isHittable) && swipes < 15 {
            swipeUp()
            swipes += 1
        }
        XCTAssertTrue(deleteAll.waitForExistence(timeout: 5), "Delete All Accounts shows with accounts", file: file, line: line)
        deleteAll.tap()

        let confirm = buttons["settings.confirmDeleteAllAccounts"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "The confirmation's Delete All button", file: file, line: line)
        confirm.tap()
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
