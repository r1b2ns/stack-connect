import XCTest

/// The Authenticator tab (flag `authenticator`) on the fake data mode's
/// seeded codes (`FakeAuthenticatorCatalog`).
final class AuthenticatorTabUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch(authenticator: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.authenticator", authenticator ? "YES" : "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launch()
        return app
    }

    func testAuthenticatorTabShowsTheSeededCodes() {
        let app = launch(authenticator: true)

        let tab = app.tabBars.buttons["Authenticator"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Authenticator tab")
        tab.tap()

        XCTAssertTrue(app.navigationBars["Authenticator"].waitForExistence(timeout: 10))
        for issuer in ["Apple ID", "GitHub", "AWS"] {
            let row = app.descendants(matching: .any).matching(identifier: "authenticator.row.\(issuer)").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "The \(issuer) row")
        }
    }

    func testAuthenticatorListHasNoSettingsButton() {
        let app = launch(authenticator: true)

        let tab = app.tabBars.buttons["Authenticator"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Authenticator tab")
        tab.tap()

        let navigationBar = app.navigationBars["Authenticator"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["authenticator.add"].waitForExistence(timeout: 10), "The + button")
        XCTAssertTrue(navigationBar.buttons["Edit"].exists, "The Edit button")
        XCTAssertFalse(navigationBar.buttons["Authenticator Settings"].exists, "No settings button on the list")
        let settingsLike = navigationBar.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'settings'"))
        XCTAssertEqual(settingsLike.count, 0, "No settings button on the list")
    }

    func testSettingsOpensTheAuthenticatorSettings() {
        let app = launch(authenticator: true)

        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The Settings tab")
        settingsTab.tap()

        let iCloudSync = app.switches["settings.iCloudSync"]
        XCTAssertTrue(iCloudSync.waitForExistence(timeout: 10), "The iCloud Sync row")
        XCTAssertFalse(iCloudSync.isEnabled, "iCloud Sync is disabled (coming soon)")
        XCTAssertEqual(iCloudSync.value as? String, "0", "iCloud Sync is off")

        let row = app.buttons["settings.authenticator"]
        for _ in 0..<3 where !row.exists {
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The Authenticator Settings row")
        row.tap()

        XCTAssertTrue(app.navigationBars["Authenticator Settings"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.switches["authenticator.settings.requireFaceID"].waitForExistence(timeout: 10), "Require Face ID")
    }

    /// Regression: the Key row of "Enter Setup Key" put its field on the line
    /// below the "Key" label (a taller row). It must lay out like the Account
    /// row: field beside the label, same row height and same field x.
    func testSetupKeyFieldSitsBesideItsLabel() {
        let app = launch(authenticator: true)

        let tab = app.tabBars.buttons["Authenticator"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Authenticator tab")
        tab.tap()

        let add = app.buttons["authenticator.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "The + button")
        add.tap()

        // The option's label also carries its subtitle.
        let enterKey = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Enter Setup Key'")).firstMatch
        XCTAssertTrue(enterKey.waitForExistence(timeout: 10), "The Enter Setup Key option")
        enterKey.tap()

        let account = app.descendants(matching: .any).matching(identifier: "authenticator.entry.account").firstMatch
        let key = app.descendants(matching: .any).matching(identifier: "authenticator.entry.key").firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10), "The Account field")
        XCTAssertTrue(key.waitForExistence(timeout: 10), "The Key field")

        let accountCell = app.cells.containing(.any, identifier: "authenticator.entry.account").firstMatch
        let keyCell = app.cells.containing(.any, identifier: "authenticator.entry.key").firstMatch
        XCTAssertTrue(accountCell.exists, "The Account row")
        XCTAssertTrue(keyCell.exists, "The Key row")

        // The (empty) Key row is one line tall, like the Account row.
        XCTAssertEqual(keyCell.frame.height, accountCell.frame.height, accuracy: 2,
                       "Key row \(keyCell.frame) vs Account row \(accountCell.frame)")
        // The field starts where the Account field starts (same label column)…
        XCTAssertEqual(key.frame.minX, account.frame.minX, accuracy: 2,
                       "Key field \(key.frame) vs Account field \(account.frame)")
        // …and sits vertically centred in its row, beside the label.
        XCTAssertEqual(key.frame.midY - keyCell.frame.minY, account.frame.midY - accountCell.frame.minY, accuracy: 2,
                       "Key field \(key.frame) in \(keyCell.frame) vs Account field \(account.frame) in \(accountCell.frame)")

        // A long key wraps inside the field, but its first line stays beside the label.
        let emptyKeyTop = key.frame.minY
        key.tap()
        key.typeText("JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXPJBSWY3DP")
        XCTAssertGreaterThan(keyCell.frame.height, accountCell.frame.height, "The long key wraps onto a second line")
        XCTAssertEqual(key.frame.minY, emptyKeyTop, accuracy: 2, "The first line of a long key stays where the empty field was")
    }

    func testAuthenticatorTabIsAbsentWithoutTheFlag() {
        let app = launch(authenticator: false)

        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The tab bar is up")
        XCTAssertFalse(app.tabBars.buttons["Authenticator"].exists)
    }
}
