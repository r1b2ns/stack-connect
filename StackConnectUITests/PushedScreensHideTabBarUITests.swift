import XCTest

/// App-wide rule (`StackPushedScreen.swift`): the compact-width root tab bar
/// only shows on the root screen of each tab. Every pushed screen hides it,
/// nested pushes included, and it comes back when the stack pops to the root.
/// Runs on fake data.
final class PushedScreensHideTabBarUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    /// Now tab: Now › All apps and accounts (the accounts list) › an
    /// account's app list › App Detail, then back to the root one level at a
    /// time.
    func testNowTabHidesTheTabBarOnPushedScreensAndShowsItAgainAtTheRoot() {
        app = .launchedOnFakeData()

        let accounts = app.nowAllAppsRow
        XCTAssertTrue(accounts.waitForExistence(timeout: 30), "All apps and accounts on Now")
        assertTabBarVisible("Now (root)")

        accounts.tap()
        let account = app.buttons.matching(NSPredicate(format: "label == %@", "Northwind Labs, API Key · Admin")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 15), "The accounts list")
        assertTabBarHidden("Accounts (1 push)")

        account.tap()
        let trailhead = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Trailhead")).firstMatch
        XCTAssertTrue(trailhead.waitForExistence(timeout: 15), "The App Store app list")
        assertTabBarHidden("App list (2 pushes)")

        trailhead.tap()
        XCTAssertTrue(app.navigationBars.buttons["appDetail.favorite"].firstMatch.waitForExistence(timeout: 15), "App Detail")
        assertTabBarHidden("App Detail (3 pushes)")

        goBack()
        XCTAssertTrue(trailhead.waitForExistence(timeout: 10), "Back on the app list")
        assertTabBarHidden("App list after popping App Detail")

        goBack()
        XCTAssertTrue(account.waitForExistence(timeout: 10), "Back on the accounts list")
        assertTabBarHidden("Accounts after popping the app list")

        goBack()
        XCTAssertTrue(accounts.waitForExistence(timeout: 10), "Back on Now")
        assertTabBarVisible("Now after popping to the root")
    }

    /// Settings tab: Settings › Accounts, then back.
    func testSettingsTabHidesTheTabBarOnAPushedScreen() {
        app = .launchedOnFakeData()

        let settingsTab = app.tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The Settings tab")
        settingsTab.tap()

        let accounts = app.buttons["settings.accounts"].firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 10), "Settings › Accounts row")
        assertTabBarVisible("Settings (root)")

        accounts.tap()
        XCTAssertTrue(app.navigationBars["Accounts"].waitForExistence(timeout: 10), "Settings › Accounts")
        assertTabBarHidden("Settings › Accounts (1 push)")

        goBack()
        XCTAssertTrue(accounts.waitForExistence(timeout: 10), "Back on Settings")
        assertTabBarVisible("Settings after popping to the root")
    }

    // MARK: - Helpers

    /// The back button: the first button of the navigation bar.
    private func goBack(file: StaticString = #filePath, line: UInt = #line) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 10), "The back button", file: file, line: line)
        back.tap()
    }

    private func assertTabBarVisible(_ screen: String, file: StaticString = #filePath, line: UInt = #line) {
        let nowTab = app.tabBars.buttons[XCUIApplication.firstTabLabel].firstMatch
        XCTAssertTrue(nowTab.waitForExistence(timeout: 10), "\(screen): the tab bar shows", file: file, line: line)
        XCTAssertTrue(waitUntil { nowTab.isHittable }, "\(screen): the Now tab can be tapped", file: file, line: line)
        XCTAssertTrue(app.tabBars.buttons["Settings"].firstMatch.isHittable, "\(screen): the Settings tab can be tapped", file: file, line: line)
    }

    /// A hidden `UITabBar` leaves the accessibility tree (or at least stops
    /// being hittable), depending on the OS version: accept either.
    private func assertTabBarHidden(_ screen: String, file: StaticString = #filePath, line: UInt = #line) {
        let nowTab = app.tabBars.buttons[XCUIApplication.firstTabLabel].firstMatch
        let hidden = waitUntil { !nowTab.exists || !nowTab.isHittable }
        XCTAssertTrue(hidden, "\(screen): the tab bar is hidden", file: file, line: line)
    }

    /// Polls `condition` until it holds or `timeout` runs out (the tab bar
    /// animates in and out with the push).
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }
}

private extension XCUIApplication {

    /// A freshly seeded fake store, in English, without the connection guide.
    static func launchedOnFakeData() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
        return app
    }
}
