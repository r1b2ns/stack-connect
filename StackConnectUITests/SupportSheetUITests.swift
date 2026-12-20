import XCTest

/// The support sheets (`Modules/SupportSheet`), forced with
/// `-SupportSheetForce <kind>` on fake data: the sheet shows at launch (no
/// sync needed), can't be swiped away, step 1 offers only Continue (no Not
/// Now: everyone reads both steps), Continue moves to step 2, Not Now closes
/// it from step 2, and the GitHub star primary closes it (opening GitHub).
final class SupportSheetUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    private var sheet: XCUIElement { app.otherElements["supportSheet.sheet"].firstMatch }
    private var counter: XCUIElement { app.staticTexts["supportSheet.counter"].firstMatch }
    private var primary: XCUIElement { app.buttons["supportSheet.primary"].firstMatch }
    private var notNow: XCUIElement { app.buttons["supportSheet.secondary"].firstMatch }

    private func launch(forcing kind: String) {
        app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-SupportSheetForce", kind,
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
        XCTAssertTrue(sheet.waitForExistence(timeout: 30), "The forced sheet at launch")
    }

    func testTheSheetCannotBeSwipedAway() {
        launch(forcing: "openSource")
        XCTAssertEqual(counter.label, "1 of 2")

        sheet.swipeDown(velocity: .fast)

        XCTAssertFalse(sheet.waitForNonExistence(timeout: 3), "No swipe to dismiss")
        XCTAssertEqual(counter.label, "1 of 2")
    }

    func testContinueMovesToStepTwoThenNotNowCloses() {
        launch(forcing: "openSource")
        XCTAssertEqual(primary.label, "Continue")

        primary.tap()

        XCTAssertTrue(counter.waitForSupportSheetLabel("2 of 2"), "Continue moves to step 2")
        XCTAssertEqual(primary.label, "Contribute on GitHub")
        XCTAssertTrue(notNow.waitForExistence(timeout: 5), "Not Now on step 2")

        notNow.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Not Now closes the sheet")
    }

    func testStepOneHasNoNotNow() {
        launch(forcing: "appStoreRating")
        XCTAssertEqual(counter.label, "1 of 2")
        XCTAssertEqual(primary.label, "Continue")

        XCTAssertFalse(notNow.exists, "Step 1's only way on is Continue")

        // The second dot can't skip step 1 either.
        let secondDot = app.descendants(matching: .any)["supportSheet.dot.2"].firstMatch
        XCTAssertTrue(secondDot.exists, "The page dots")
        secondDot.tap()
        XCTAssertEqual(counter.label, "1 of 2")
        XCTAssertFalse(notNow.exists)
    }

    func testTheGitHubStarPrimaryCloses() {
        launch(forcing: "gitHubStar")
        primary.tap()
        XCTAssertTrue(counter.waitForSupportSheetLabel("2 of 2"))
        XCTAssertTrue(app.descendants(matching: .any)["supportSheet.repositoryCard"].firstMatch.exists, "The repository card")
        XCTAssertEqual(primary.label, "Open on GitHub")

        primary.tap()

        // GitHub opens outside the app; back in it, the sheet is gone.
        app.activate()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "The primary closes the sheet")
    }
}

private extension XCUIElement {
    func waitForSupportSheetLabel(_ label: String, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "label == %@", label)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
