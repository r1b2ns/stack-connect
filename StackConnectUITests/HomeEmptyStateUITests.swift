import XCTest

/// The empty Home's call to action: one generic "Connect Your Accounts" card
/// whose only button, "Connect an Account", opens the account wizard's Type
/// step, the same whether the `appleIdSignIn` flag is ON or OFF (email and
/// password stays on App Store Connect's Method step, inside the wizard).
final class HomeEmptyStateUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testFlagOnShowsTheGenericCardThatOpensTheTypeStep() {
        assertGenericCardOpensTheTypeStep(appleIdSignIn: true)
    }

    func testFlagOffShowsTheGenericCardThatOpensTheTypeStep() {
        assertGenericCardOpensTheTypeStep(appleIdSignIn: false)
    }

    private func assertGenericCardOpensTheTypeStep(appleIdSignIn: Bool, file: StaticString = #filePath, line: UInt = #line) {
        app = .launchedOnEmptyStore(appleIdSignIn: appleIdSignIn)
        XCTAssertTrue(app.staticTexts["Connect Your Accounts"].waitForExistence(timeout: 20), "The card's title", file: file, line: line)

        let connect = app.firstAccountButton()
        XCTAssertTrue(connect.exists, "Connect an Account", file: file, line: line)
        XCTAssertEqual(connect.label, "Connect an Account", file: file, line: line)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'firstAccount.'")).count, 1,
                       "One button, no secondary links", file: file, line: line)
        XCTAssertFalse(app.staticTexts["Connect App Store Connect in About a Minute"].exists, file: file, line: line)

        // The card sits in the vertical middle of the visible area (between
        // the large title and the tab bar), not right under the title.
        let window = app.windows.firstMatch.frame
        let navigationBar = app.navigationBars.firstMatch
        let tabBar = app.tabBars.firstMatch
        let visibleTop = navigationBar.exists ? navigationBar.frame.maxY : window.minY
        let visibleBottom = tabBar.exists ? tabBar.frame.minY : window.maxY
        let cardMidY = (app.staticTexts["Connect Your Accounts"].frame.minY + connect.frame.maxY) / 2
        XCTAssertEqual(cardMidY, (visibleTop + visibleBottom) / 2, accuracy: window.height * 0.05,
                       "The card is vertically centered", file: file, line: line)

        connect.tap()

        XCTAssertTrue(app.buttons["accountWizard.kind.apple"].waitForExistence(timeout: 10), "The Type step", file: file, line: line)
        XCTAssertTrue(app.buttons["accountWizard.kind.firebase"].exists, file: file, line: line)
        XCTAssertFalse(app.textFields["Apple ID"].exists, "No shortcut to email and password", file: file, line: line)
    }
}
