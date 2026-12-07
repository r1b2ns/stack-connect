import XCTest

/// Settings › Accounts with no account: with the `appleIdSignIn` flag ON the
/// first-account card replaces the "Add Account" row (it would duplicate it)
/// and "Import StackConnect Export File" stays. With the flag OFF the screen
/// is as before: "Add Account" and the import, no card.
final class SettingsAccountsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testFlagOnHidesTheAddAccountRowUnderTheCard() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        openSettingsAccounts()

        let importFile = app.buttons["settingsAccounts.importFile"].firstMatch
        XCTAssertTrue(importFile.waitForExistence(timeout: 10), "The import stays")
        XCTAssertTrue(app.firstAccountButton("emailAndPassword").exists, "The first-account card")
        XCTAssertFalse(app.buttons["settingsAccounts.addAccount"].exists, "No \"Add Account\" row under the card")
    }

    func testFlagOffKeepsTheAddAccountRow() {
        app = .launchedOnEmptyStore(appleIdSignIn: false)
        openSettingsAccounts()

        let importFile = app.buttons["settingsAccounts.importFile"].firstMatch
        XCTAssertTrue(importFile.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["settingsAccounts.addAccount"].exists, "\"Add Account\", as before")
        XCTAssertFalse(app.firstAccountButton("emailAndPassword").exists, "No card while the flag is OFF")
    }

    /// The Settings tab › the Accounts row.
    private func openSettingsAccounts(file: StaticString = #filePath, line: UInt = #line) {
        let settingsTab = app.tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 20), "The Settings tab", file: file, line: line)
        settingsTab.tap()

        let accounts = app.buttons["settings.accounts"].firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 10), "Settings › Accounts row", file: file, line: line)
        accounts.tap()
    }
}
