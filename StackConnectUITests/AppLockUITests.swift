import XCTest

/// The app lock (Settings › Security › Require Face ID) on the fake data
/// mode, turned on by `-StackFakeAppLock YES`: a fake authenticator that
/// always succeeds and never prompts on its own, so the lock screen stays
/// until Unlock is tapped.
final class AppLockUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    private func launch(locked: Bool = true, authenticator: Bool = false, language: String = "en", locale: String = "en_US") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeAppLock", locked ? "YES" : "NO",
            "-featureFlag.authenticator", authenticator ? "YES" : "NO",
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale
        ]
        app.launch()
        self.app = app
        return app
    }

    private func unlock(_ app: XCUIApplication) {
        let unlock = app.buttons["appLock.unlock"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 30), "The lock screen's Unlock button")
        unlock.tap()
        XCTAssertTrue(unlock.waitForNonExistence(timeout: 10), "The lock screen goes away")
    }

    func testLockScreenAtLaunchThenUnlockShowsHome() {
        let app = launch()

        let unlock = app.buttons["appLock.unlock"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 30), "Locked at launch")
        XCTAssertTrue(unlock.isHittable)
        XCTAssertTrue(app.staticTexts["StackConnect is locked"].exists)
        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertFalse(settingsTab.exists && settingsTab.isHittable, "The tab bar is under the lock screen")

        unlock.tap()

        XCTAssertTrue(unlock.waitForNonExistence(timeout: 10), "Unlocked")
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10))
        XCTAssertTrue(settingsTab.isHittable, "Home is usable once unlocked")
    }

    func testNoLockScreenWhileTheLockIsOff() {
        let app = launch(locked: false)

        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["appLock.unlock"].exists, "No lock screen unless the lock is on")
    }

    /// The lock covers what is presented over the root too (a sheet), and
    /// leaves it as it was: unlocking shows the same sheet again.
    func testLockCoversAPresentedSheet() {
        let app = launch(authenticator: true)
        unlock(app)

        let tab = app.tabBars.buttons["Authenticator"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        let add = app.buttons["authenticator.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let sheetButton = app.buttons["authenticator.add.importGoogle"]
        XCTAssertTrue(sheetButton.waitForExistence(timeout: 10), "The Add Code sheet")

        // Background, then back: "Lock After" is Immediately.
        XCUIDevice.shared.press(.home)
        app.activate()

        let unlockButton = app.buttons["appLock.unlock"]
        XCTAssertTrue(unlockButton.waitForExistence(timeout: 10), "Locked again over the sheet")
        XCTAssertTrue(unlockButton.isHittable, "The lock screen is above the sheet")
        XCTAssertFalse(sheetButton.isHittable, "The sheet is under the lock screen")

        unlockButton.tap()

        XCTAssertTrue(unlockButton.waitForNonExistence(timeout: 10))
        XCTAssertTrue(sheetButton.waitForExistence(timeout: 5), "The sheet is still there")
        XCTAssertTrue(sheetButton.isHittable)
    }

    func testSettingsShowsTheAppLockRows() {
        let app = launch()
        unlock(app)

        app.tabBars.buttons["Settings"].tap()

        let toggle = app.switches["settings.appLock"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "Settings › Security › Require Face ID")
        XCTAssertEqual(toggle.value as? String, "1", "On")
        XCTAssertTrue(app.staticTexts["Require Face ID"].exists)
        XCTAssertTrue(app.buttons["settings.appLockInterval"].exists || app.otherElements["settings.appLockInterval"].exists
                      || app.staticTexts["Lock After"].exists, "Lock After")
    }

    /// Screenshots for review (pt-BR): the lock screen and Settings › Security.
    func testScreenshotsInBrazilianPortuguese() {
        let app = launch(language: "pt-BR", locale: "pt_BR")

        let unlock = app.buttons["appLock.unlock"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 30))
        attachScreenshot(named: "applock-lock-screen-pt-BR")

        unlock.tap()
        XCTAssertTrue(unlock.waitForNonExistence(timeout: 10))
        let settingsTab = app.tabBars.buttons["Ajustes"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10))
        settingsTab.tap()
        let toggle = app.switches["settings.appLock"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        attachScreenshot(named: "applock-settings-pt-BR")
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
