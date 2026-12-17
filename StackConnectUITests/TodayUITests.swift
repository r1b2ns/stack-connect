import XCTest

/// Now (flag `today`, formerly Today; plans `today.md` §12, `now-tab.md`) on
/// fake data: with the flag OFF the first tab is the Apps Home, unchanged;
/// with it ON it is Now, built from the fake accounts' stored data, with "All
/// apps and accounts" (the Accounts list) at the top and the Apps Home behind
/// the Numbers widget's title; with no account Now explains itself and opens
/// the account wizard.
final class TodayUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Flag OFF

    func testWithTheFlagOffTheFirstTabIsTheAppsHomeUnchanged() {
        app = launch(today: false)

        XCTAssertTrue(app.tabBars.buttons["Apps"].waitForExistence(timeout: 30), "The Apps tab")
        XCTAssertFalse(app.tabBars.buttons["Now"].exists, "No Now tab with the flag OFF")
        XCTAssertTrue(app.navigationBars["StackConnect"].waitForExistence(timeout: 10), "The Home")
        XCTAssertTrue(accountsRow.waitForExistence(timeout: 15), "The Accounts card of the Home")
        XCTAssertFalse(element("today.date").exists, "Nothing of Today")
    }

    // MARK: - Flag ON

    func testWithTheFlagOnTheFirstTabIsTodayWithItsSections() {
        app = launch(today: true)

        XCTAssertTrue(app.tabBars.buttons["Now"].waitForExistence(timeout: 30), "The Now tab")
        XCTAssertFalse(app.tabBars.buttons["Apps"].exists)
        XCTAssertTrue(app.navigationBars["Now"].waitForExistence(timeout: 10), "Now's title")
        XCTAssertTrue(element("today.date").exists, "The date kicker")

        // The fake sync stores versions in review and a rejection; the seeded
        // caches add a TestFlight build, downloads and a Remote Config publish.
        XCTAssertTrue(element("today.section.live").waitForExistence(timeout: 60), "Live")
        XCTAssertTrue(element("today.section.attention").waitForExistence(timeout: 30), "Needs attention")
        XCTAssertTrue(element("today.summary").exists, "The summary line")
        XCTAssertTrue(element("today.allApps").exists, "All apps and accounts at the top")
        XCTAssertTrue(scrollTo(element("today.section.numbers")), "Numbers")
        XCTAssertTrue(scrollTo(element("today.section.activity")), "Activity")
        XCTAssertTrue(scrollTo(element("today.section.reviews")), "New reviews")
    }

    /// The toolbar button opens the Widgets gallery now; the Apps Home is
    /// behind the Numbers widget's title.
    func testTheAppsHomeIsReachableFromTheNumbersTitle() {
        app = launch(today: true)
        XCTAssertTrue(app.navigationBars["Now"].waitForExistence(timeout: 30))

        let numbers = element("today.section.numbers.header")
        XCTAssertTrue(numbers.waitForExistence(timeout: 60), "The Numbers widget's title")
        XCTAssertTrue(scrollTo(numbers))
        numbers.tap()

        XCTAssertTrue(app.navigationBars["All Apps and Accounts"].waitForExistence(timeout: 10), "The Apps Home, pushed")
        XCTAssertTrue(accountsRow.waitForExistence(timeout: 15), "Its Accounts card")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Now"].waitForExistence(timeout: 10), "Back on Now")
    }

    func testTheRowAtTheTopOpensTheAccountsList() {
        app = launch(today: true)
        XCTAssertTrue(element("today.section.live").waitForExistence(timeout: 60))

        let row = element("today.allApps")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The row at the top")
        row.tap()

        XCTAssertTrue(app.navigationBars["Accounts"].waitForExistence(timeout: 10), "The Accounts list, pushed")
    }

    func testTheWidgetsButtonOpensTheGallery() {
        app = launch(today: true)
        XCTAssertTrue(app.navigationBars["Now"].waitForExistence(timeout: 30))

        let button = app.buttons["today.toolbar.widgets"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "The toolbar button")
        button.tap()

        XCTAssertTrue(app.buttons["now.widgets.done"].firstMatch.waitForExistence(timeout: 10), "The Widgets gallery")
    }

    func testOpeningACardShowsItsScreen() {
        app = launch(today: true)
        let card = element("today.section.attention").descendants(matching: .button).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "A Needs attention card")
        card.tap()

        XCTAssertTrue(app.navigationBars["Now"].waitForNonExistence(timeout: 10), "A screen was pushed over Now")
    }

    // MARK: - No account

    func testWithNoAccountNowExplainsItselfAndOpensTheWizard() {
        app = launch(today: true, empty: true)

        XCTAssertTrue(app.navigationBars["Now"].waitForExistence(timeout: 30))
        let connect = app.buttons["today.empty.connect"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 15), "Connect an account")
        XCTAssertFalse(element("today.section.live").exists, "No section without accounts")
        connect.tap()

        XCTAssertTrue(app.buttons["accountWizard.kind.apple"].firstMatch.waitForExistence(timeout: 10), "The account wizard's Type step")
    }

    // MARK: - Helpers

    private func launch(today: Bool, empty: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            empty ? "-StackFakeDataEmpty" : "-StackFakeDataReset", "YES",
            "-featureFlag.today", today ? "YES" : "NO",
            "-featureFlag.googlePlayAccounts", "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.appleIdSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
        return app
    }

    private var accountsRow: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Swipes up until `element` is on screen (at most a few times).
    private func scrollTo(_ element: XCUIElement) -> Bool {
        for _ in 0..<8 {
            if element.exists, element.isHittable { return true }
            app.swipeUp()
        }
        return element.exists
    }
}
