import XCTest

/// The Authenticator intro sheet: shown on the first visit of the
/// Authenticator tab (`-StackFakeAuthenticatorIntro YES`: the fake data mode
/// marks it seen otherwise, so the other Authenticator UI tests never meet
/// it), pages with "Continue" and the page dots, closes with Skip or its last
/// button, and is not shown again. Fake data, where codes exist (the last
/// page says "Get Started").
final class AuthenticatorIntroUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    private var sheet: XCUIElement { app.otherElements["authenticatorIntro.sheet"].firstMatch }
    private var counter: XCUIElement { app.staticTexts["authenticatorIntro.counter"].firstMatch }
    private var primary: XCUIElement { app.buttons["authenticatorIntro.next"].firstMatch }
    private var authenticatorTab: XCUIElement { app.tabBars.buttons["Authenticator"].firstMatch }
    private var codeRow: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "authenticator.row.Northwind ID").firstMatch
    }

    private func launch(extraArguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = extraArguments + [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
        XCTAssertTrue(authenticatorTab.waitForExistence(timeout: 30), "The Authenticator tab")
        authenticatorTab.tap()
    }

    private func launchWithIntro() {
        launch(extraArguments: ["-StackFakeAuthenticatorIntro", "YES"])
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "The intro sheet on the first visit")
    }

    func testTheIntroPagesThenSkipClosesItForGood() {
        launchWithIntro()
        XCTAssertEqual(counter.label, "1 of 4")
        XCTAssertTrue(app.otherElements["authenticatorIntro.page.1"].exists, "The first page")
        XCTAssertEqual(primary.label, "Continue")

        primary.tap()
        XCTAssertTrue(counter.waitForLabel("2 of 4"), "Continue moves to the second page")

        app.buttons["authenticatorIntro.dot.3"].firstMatch.tap()
        XCTAssertTrue(counter.waitForLabel("3 of 4"), "The third dot moves to the third page")
        XCTAssertEqual(primary.label, "Continue", "The third page is not the last")

        app.buttons["authenticatorIntro.dot.4"].firstMatch.tap()
        XCTAssertTrue(counter.waitForLabel("4 of 4"), "The fourth dot moves to the last page")
        XCTAssertTrue(app.otherElements["authenticatorIntro.page.4"].exists, "The tap to copy page")
        XCTAssertEqual(primary.label, "Get Started", "Codes exist: the last page only closes")

        app.buttons["authenticatorIntro.dot.1"].firstMatch.tap()
        XCTAssertTrue(counter.waitForLabel("1 of 4"), "The first dot moves back")

        app.buttons["authenticatorIntro.skip"].firstMatch.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Skip closes the intro")
        XCTAssertTrue(codeRow.waitForExistence(timeout: 10), "The codes list under it")

        reopenAuthenticator()
        XCTAssertTrue(codeRow.waitForExistence(timeout: 15), "The codes list again")
        XCTAssertFalse(sheet.waitForExistence(timeout: 3), "The intro is not shown again")
    }

    func testGetStartedOnTheLastPageClosesTheIntro() {
        launchWithIntro()

        for label in ["2 of 4", "3 of 4", "4 of 4"] {
            XCTAssertEqual(primary.label, "Continue")
            primary.tap()
            XCTAssertTrue(counter.waitForLabel(label))
        }
        XCTAssertEqual(primary.label, "Get Started")

        primary.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Get Started closes the intro")
        XCTAssertFalse(app.navigationBars["Add Code"].exists, "Get Started opens no Add sheet")

        reopenAuthenticator()
        XCTAssertFalse(sheet.waitForExistence(timeout: 3), "The intro is not shown again")
    }

    func testTheIntroIsNotShownWithoutTheSwitch() {
        launch()

        XCTAssertTrue(codeRow.waitForExistence(timeout: 15), "The codes list")
        XCTAssertFalse(sheet.waitForExistence(timeout: 3), "The fake data mode marks the intro seen")
    }

    /// The first tab, then the Authenticator tab again.
    private func reopenAuthenticator() {
        let firstTab = app.tabBars.buttons[XCUIApplication.firstTabLabel].firstMatch
        XCTAssertTrue(firstTab.waitForExistence(timeout: 10), "The first tab")
        firstTab.tap()
        authenticatorTab.tap()
    }
}

private extension XCUIElement {
    /// Waits until the element's label is `label`.
    func waitForLabel(_ label: String, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "label == %@", label)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
