import XCTest

/// The Authenticator tab (flag `authenticator`) on the fake data mode's
/// seeded codes (`FakeAuthenticatorCatalog`).
final class AuthenticatorTabUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = extraArguments + [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
        return app
    }

    func testAuthenticatorTabShowsTheSeededCodes() {
        let app = launch()

        let tab = app.tabBars.buttons["Authenticator"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Authenticator tab")
        tab.tap()

        XCTAssertTrue(app.navigationBars["Authenticator"].waitForExistence(timeout: 10))
        for issuer in ["Northwind ID", "Repovale", "Basalt Cloud"] {
            let row = app.descendants(matching: .any).matching(identifier: "authenticator.row.\(issuer)").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "The \(issuer) row")
        }
    }

    func testAuthenticatorListHasNoSettingsButton() {
        let app = launch()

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
        let app = launch()

        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The Settings tab")
        settingsTab.tap()

        // Regression: the iCloud Sync preview row is hidden in every build.
        XCTAssertTrue(app.buttons["settings.accounts"].firstMatch.waitForExistence(timeout: 10), "The Accounts row")
        XCTAssertFalse(app.switches["settings.iCloudSync"].exists, "No iCloud Sync row")

        let row = app.buttons["settings.authenticator"]
        for _ in 0..<3 where !row.exists {
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The Authenticator Settings row")
        row.tap()

        XCTAssertTrue(app.navigationBars["Authenticator Settings"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.switches["authenticator.settings.hideCodes"].waitForExistence(timeout: 10), "Hide Codes Until Tapped")
        XCTAssertFalse(app.switches["authenticator.settings.requireFaceID"].exists, "No lock of its own: the app lock (Settings › Security) covers the codes")
    }

    /// Regression: the Key row of "Enter Setup Key" put its field on the line
    /// below the "Key" label (a taller row). It must lay out like the Account
    /// row: field beside the label, same row height and same field x.
    func testSetupKeyFieldSitsBesideItsLabel() {
        let app = launch()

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

    /// The Add Code sheet offers both imports, and the Google Authenticator
    /// one opens the scanner in import mode. The Simulator has no camera: its
    /// no-camera state still shows the import title and Choose Photo.
    func testAddCodeOffersTheImportsAndOpensTheGoogleImportScanner() {
        let app = launch()

        let tab = app.tabBars.buttons["Authenticator"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Authenticator tab")
        tab.tap()

        let add = app.buttons["authenticator.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "The + button")
        add.tap()

        let importGoogle = app.buttons["authenticator.add.importGoogle"]
        let importBitwarden = app.buttons["authenticator.add.importBitwarden"]
        XCTAssertTrue(importGoogle.waitForExistence(timeout: 10), "Import from Google Authenticator")
        XCTAssertTrue(importBitwarden.exists, "Import from Bitwarden")
        XCTAssertTrue(importGoogle.label.hasPrefix("Import from Google Authenticator"), importGoogle.label)
        XCTAssertTrue(importBitwarden.label.hasPrefix("Import from Bitwarden"), importBitwarden.label)

        importGoogle.tap()

        XCTAssertTrue(app.navigationBars["Import from Google Authenticator"].waitForExistence(timeout: 10), "The scanner in import mode")
        let choosePhoto = app.buttons.matching(identifier: "authenticator.scanner.choosePhoto").firstMatch
        XCTAssertTrue(choosePhoto.waitForExistence(timeout: 10), "Choose Photo, for a screenshot of the export code")
        XCTAssertFalse(app.buttons["Enter Key Instead"].exists, "No setup key entry while importing")
    }

    /// The row's copy button copies (toast, list stays), a tap on the rest of
    /// the row opens the detail, and the trailing swipe offers Rename and
    /// Delete; Rename changes the service shown in the list.
    func testRowCopyButtonTapToOpenAndSwipeRename() {
        let app = launch()

        let tab = app.tabBars.buttons["Authenticator"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Authenticator tab")
        tab.tap()
        let listBar = app.navigationBars["Authenticator"]
        XCTAssertTrue(listBar.waitForExistence(timeout: 10))

        // Copy button: toast, still on the list.
        let copy = app.buttons["authenticator.row.copy.Repovale"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "The Repovale copy button")
        XCTAssertTrue(copy.label.hasPrefix("Copy Code"), copy.label)
        XCTAssertGreaterThanOrEqual(copy.frame.width, 44)
        XCTAssertGreaterThanOrEqual(copy.frame.height, 44)
        copy.tap()
        XCTAssertTrue(app.staticTexts["Code copied"].waitForExistence(timeout: 5), "The Code copied toast")
        XCTAssertTrue(listBar.exists, "Copying stays on the list")
        XCTAssertFalse(app.navigationBars["Repovale"].exists, "Copying doesn't open the detail")

        // Row tap: the detail.
        let row = app.descendants(matching: .any).matching(identifier: "authenticator.row.Repovale").firstMatch
        XCTAssertTrue(row.exists, "The Repovale row")
        row.tap()
        XCTAssertTrue(app.navigationBars["Repovale"].waitForExistence(timeout: 10), "The row opens the detail")
        app.navigationBars["Repovale"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(listBar.waitForExistence(timeout: 10), "Back on the list")

        // Swipe: Rename and Delete.
        let cell = app.cells.containing(.any, identifier: "authenticator.row.Repovale").firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "The Repovale cell")
        cell.swipeLeft()
        let rename = app.buttons["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "Rename in the swipe actions")
        XCTAssertTrue(app.buttons["Delete"].exists, "Delete in the swipe actions")
        XCTAssertFalse(app.buttons["Details"].exists, "No Details swipe action anymore")
        rename.tap()

        let alert = app.alerts["Rename Code"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "The rename alert")
        // Alert fields don't expose their identifiers: Service, then Account.
        let service = alert.textFields.element(boundBy: 0)
        XCTAssertTrue(service.waitForExistence(timeout: 5), "The Service field")
        XCTAssertEqual(service.value as? String, "Repovale", "Prefilled")
        XCTAssertEqual(alert.textFields.count, 2, "Service and Account fields")
        XCTAssertEqual(alert.textFields.element(boundBy: 1).value as? String, "northwind-dana", "Account prefilled")
        // The field is focused with the cursor after "Repovale": erase it.
        service.tap()
        service.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        XCTAssertEqual(service.value as? String ?? "", service.placeholderValue ?? "", "Service emptied")
        let save = app.alerts.buttons["Save"]
        XCTAssertFalse(save.isEnabled, "Save is disabled without a service")
        service.typeText("Repovale Enterprise")
        XCTAssertTrue(save.isEnabled)
        save.tap()

        let renamed = app.descendants(matching: .any).matching(identifier: "authenticator.row.Repovale Enterprise").firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "The list shows the new service name")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "authenticator.row.Repovale").firstMatch.exists)
    }

    /// Regression (iOS 26): the delete confirmation is a popover anchored to
    /// the swiped row, not to the whole list (it showed at the top of the
    /// screen). On iOS 17–18 it is an action sheet at the bottom.
    func testSwipeDeleteConfirmationIsAnchoredToTheRow() {
        let app = launch()

        let tab = app.tabBars.buttons["Authenticator"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Authenticator tab")
        tab.tap()
        XCTAssertTrue(app.navigationBars["Authenticator"].waitForExistence(timeout: 10))

        let cell = app.cells.containing(.any, identifier: "authenticator.row.Driftwood Deploy").firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "The Driftwood Deploy cell")
        // The last row sits under the floating tab bar (iOS 26): a swipe there
        // lands on the tab bar and switches tabs. Scroll it clear first.
        let tabBar = app.tabBars.firstMatch
        let window = app.windows.firstMatch
        for _ in 0..<5 where cell.frame.maxY > tabBar.frame.minY {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
        XCTAssertLessThanOrEqual(cell.frame.maxY, tabBar.frame.minY, "The row is clear of the tab bar")
        let cellFrame = cell.frame
        cell.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "Delete in the swipe actions")
        delete.tap()

        let confirm = app.buttons["authenticator.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "The confirmation")
        let confirmFrame = confirm.frame
        let screen = app.windows.firstMatch.frame
        let summary = "confirm \(confirmFrame), row \(cellFrame), screen \(screen)"
        if #available(iOS 26, *) {
            let distance = min(abs(confirmFrame.minY - cellFrame.maxY), abs(cellFrame.minY - confirmFrame.maxY))
            XCTAssertLessThan(distance, screen.height * 0.25, "Next to the swiped row: \(summary)")
        } else {
            XCTAssertGreaterThan(confirmFrame.midY, screen.midY, "The action sheet at the bottom: \(summary)")
        }

        confirm.tap()
        let row = app.descendants(matching: .any).matching(identifier: "authenticator.row.Driftwood Deploy").firstMatch
        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: gone, object: row)], timeout: 10), .completed,
                       "The code is deleted")
    }

    /// Regression: the Bitwarden import preview showed the system Back
    /// chevron and a Cancel button side by side, squeezing the title. It is a
    /// pushed step: Back only. The sample export replaces the file picker
    /// (`-StackFakeBitwardenExport`, DEBUG only).
    func testBitwardenImportPreviewHasBackButNoCancel() {
        let app = launch(extraArguments: ["-StackFakeBitwardenExport", "YES"])

        let tab = app.tabBars.buttons["Authenticator"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "The Authenticator tab")
        tab.tap()

        let add = app.buttons["authenticator.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "The + button")
        add.tap()

        let importBitwarden = app.buttons["authenticator.add.importBitwarden"]
        XCTAssertTrue(importBitwarden.waitForExistence(timeout: 10), "Import from Bitwarden")
        importBitwarden.tap()

        let navigationBar = app.navigationBars["Import from Bitwarden"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 10), "The import preview")
        XCTAssertTrue(app.buttons["authenticator.import.confirm"].waitForExistence(timeout: 10), "The Import button")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "authenticator.import.row.Dropbox").firstMatch.exists, "A code of the sample export")

        XCTAssertFalse(navigationBar.buttons["Cancel"].exists, "No Cancel beside the Back button")
        let back = navigationBar.buttons.element(boundBy: 0)
        XCTAssertTrue(back.exists, "The system Back button")
        XCTAssertTrue(["Add Code", "Back"].contains(back.label), "The first bar button is Back: \(back.label)")

        back.tap()
        XCTAssertTrue(app.navigationBars["Add Code"].waitForExistence(timeout: 10), "Back returns to the options")
    }

    /// The Authenticator is always on: its tab is there without any flag.
    func testAuthenticatorTabIsAlwaysPresent() {
        let app = launch()

        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The tab bar is up")
        XCTAssertTrue(app.tabBars.buttons["Authenticator"].exists)
    }
}
