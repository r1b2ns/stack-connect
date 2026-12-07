import XCTest

/// The empty Home's call to action (plan `account-connection-conversion.md`
/// §2.5.1, §2.5.2): with the `appleIdSignIn` flag ON it opens the account
/// wizard straight on App Store Connect's email and password form (Back reaches
/// the Method step), "Use an API Key Instead" opens the Method step and
/// "Firebase and Other Accounts" the Type step. With the flag OFF it is the
/// "Add Account" card that opens the Type step, as before.
final class HomeEmptyStateUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Flag ON

    func testEmailAndPasswordLandsOnItsCredentialsStep() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        XCTAssertTrue(app.staticTexts["Connect App Store Connect in About a Minute"].waitForExistence(timeout: 20), "The card's title")

        let primary = app.firstAccountButton("emailAndPassword")
        XCTAssertTrue(primary.exists, "Use Email and Password")
        XCTAssertFalse(app.firstAccountButton("addAccount").exists)
        primary.tap()

        XCTAssertTrue(app.textFields["Apple ID"].waitForExistence(timeout: 10), "Email and password's Credentials step")
        XCTAssertFalse(app.buttons["accountWizard.kind.apple"].exists, "Type step skipped")
        XCTAssertFalse(app.methodCard("teamApiKey").exists, "Method step skipped")
    }

    func testBackFromEmailAndPasswordGoesToTheMethodStep() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        let primary = app.firstAccountButton("emailAndPassword")
        XCTAssertTrue(primary.waitForExistence(timeout: 20))
        primary.tap()
        XCTAssertTrue(app.textFields["Apple ID"].waitForExistence(timeout: 10))

        app.navigationBars.buttons["Back"].firstMatch.tap()

        XCTAssertTrue(app.methodCard("appleIdSignIn").waitForExistence(timeout: 10), "The Method step")
        XCTAssertTrue(app.methodCard("teamApiKey").exists, "An API key is one tap away")
        XCTAssertTrue(app.methodCard("individualApiKey").exists)
    }

    func testUseAnApiKeyInsteadLandsOnTheMethodStep() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        let apiKey = app.firstAccountButton("apiKey")
        XCTAssertTrue(apiKey.waitForExistence(timeout: 20), "Use an API Key Instead")
        apiKey.tap()

        XCTAssertTrue(app.methodCard("teamApiKey").waitForExistence(timeout: 10), "App Store Connect's Method step")
        XCTAssertTrue(app.methodCard("individualApiKey").exists)
        XCTAssertFalse(app.buttons["accountWizard.kind.apple"].exists, "Type step skipped")
    }

    func testOtherAccountsLandsOnTheTypeStep() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        let other = app.firstAccountButton("otherAccount")
        XCTAssertTrue(other.waitForExistence(timeout: 20), "Firebase and Other Accounts")
        other.tap()

        XCTAssertTrue(app.buttons["accountWizard.kind.firebase"].waitForExistence(timeout: 10), "Firebase on the Type step")
        XCTAssertTrue(app.buttons["accountWizard.kind.apple"].exists)
    }

    func testTheTwoLinksSitEvenlyAndCloseUnderTheButton() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        let primary = app.firstAccountButton("emailAndPassword")
        let apiKey = app.firstAccountButton("apiKey")
        let other = app.firstAccountButton("otherAccount")
        XCTAssertTrue(primary.waitForExistence(timeout: 20))
        XCTAssertTrue(apiKey.exists && other.exists)

        let buttonToFirstLink = apiKey.frame.minY - primary.frame.maxY
        let linkToLink = other.frame.minY - apiKey.frame.maxY
        XCTAssertGreaterThanOrEqual(linkToLink, 0, "Links in order, not overlapping")
        XCTAssertLessThanOrEqual(linkToLink, buttonToFirstLink + 1,
                                 "The gap between the links (\(linkToLink)) is not larger than the one under the button (\(buttonToFirstLink))")
        XCTAssertLessThanOrEqual(linkToLink, 24, "Compact: the links are secondary actions under the button")
    }

    // MARK: - Flag OFF

    func testFlagOffKeepsTheAddAccountCardOnTheTypeStep() {
        app = .launchedOnEmptyStore(appleIdSignIn: false)
        let addAccount = app.firstAccountButton("addAccount")
        XCTAssertTrue(addAccount.waitForExistence(timeout: 20), "Add Account")
        XCTAssertTrue(app.staticTexts["Connect your first account"].exists)
        XCTAssertFalse(app.firstAccountButton("emailAndPassword").exists)
        XCTAssertFalse(app.firstAccountButton("apiKey").exists)
        XCTAssertFalse(app.firstAccountButton("otherAccount").exists)
        XCTAssertFalse(app.staticTexts["Connect App Store Connect in About a Minute"].exists)

        addAccount.tap()

        XCTAssertTrue(app.buttons["accountWizard.kind.apple"].waitForExistence(timeout: 10), "The Type step, as before")
        XCTAssertTrue(app.buttons["accountWizard.kind.firebase"].exists)
    }
}
