import XCTest

/// The account expiry sheet (`Modules/AccountExpirySheet`), forced with
/// `-AccountExpiryForce <kind>` on fake data: it shows at launch over the
/// Home (it replaced two Home alerts), can't be swiped away, step 1 offers
/// only Continue, Not Now closes it from step 2, and Re-import File closes it
/// and opens the accounts list.
final class AccountExpirySheetUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    private var sheet: XCUIElement { app.otherElements["accountExpirySheet.sheet"].firstMatch }
    private var counter: XCUIElement { app.staticTexts["accountExpirySheet.counter"].firstMatch }
    private var primary: XCUIElement { app.buttons["accountExpirySheet.primary"].firstMatch }
    private var notNow: XCUIElement { app.buttons["accountExpirySheet.secondary"].firstMatch }

    private func launch(forcing kind: String) {
        app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-AccountExpiryForce", kind,
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
        XCTAssertTrue(sheet.waitForExistence(timeout: 30), "The forced sheet at launch")
    }

    func testExpiredSheetCannotBeSwipedAwayAndStepOneHasOnlyContinue() {
        launch(forcing: "expired")
        XCTAssertEqual(counter.label, "1 of 2")
        XCTAssertTrue(app.staticTexts["Account Expired"].firstMatch.exists, "The old alert's title")
        XCTAssertEqual(primary.label, "Continue")
        XCTAssertFalse(notNow.exists, "Step 1's only way on is Continue")

        sheet.swipeDown(velocity: .fast)

        XCTAssertFalse(sheet.waitForNonExistence(timeout: 3), "No swipe to dismiss")
        XCTAssertEqual(counter.label, "1 of 2")
    }

    func testExpiringSoonContinueThenNotNowCloses() {
        launch(forcing: "expiringSoon")
        XCTAssertTrue(app.staticTexts["Account Expiring Soon"].firstMatch.exists)

        primary.tap()

        XCTAssertTrue(counter.waitForAccountExpiryLabel("2 of 2"), "Continue moves to step 2")
        XCTAssertEqual(primary.label, "Re-import File")
        XCTAssertTrue(notNow.waitForExistence(timeout: 5), "Not Now on step 2")

        notNow.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Not Now closes the sheet")
    }

    func testReimportClosesTheSheetAndOpensTheAccounts() {
        launch(forcing: "expired")
        primary.tap()
        XCTAssertTrue(counter.waitForAccountExpiryLabel("2 of 2"))

        primary.tap()

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Re-import File closes the sheet")
        // The accounts list, with the re-import wizard over it when the
        // account can be reconnected (the forced fake account may not).
        let accountsList = app.navigationBars["Accounts"].firstMatch
        let wizard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "accountWizard")).firstMatch
        let opened = NSPredicate { _, _ in accountsList.exists || wizard.exists }
        let expectation = XCTNSPredicateExpectation(predicate: opened, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 10), .completed,
                       "The accounts list opens on the re-import")
    }
}

private extension XCUIElement {
    func waitForAccountExpiryLabel(_ label: String, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "label == %@", label)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
