import XCTest

/// The no-accounts call to action of the first tab (Now, `TodayNoAccountsCard`):
/// one "Connect an Account" button that opens the account wizard's Type step,
/// the same whether the `appleIdSignIn` flag is ON or OFF (email and password
/// stays on App Store Connect's Method step, inside the wizard).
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
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "today.empty").firstMatch.waitForExistence(timeout: 20),
                      "Now's no-accounts card", file: file, line: line)

        let connect = app.nowConnectAccountButton
        XCTAssertTrue(connect.exists, "Connect an Account", file: file, line: line)
        XCTAssertEqual(connect.label, "Connect an Account", file: file, line: line)
        XCTAssertFalse(app.firstAccountButton().exists, "No second call to action on Now", file: file, line: line)
        XCTAssertFalse(app.staticTexts["Connect App Store Connect in About a Minute"].exists, file: file, line: line)

        connect.tap()

        XCTAssertTrue(app.buttons["accountWizard.kind.apple"].waitForExistence(timeout: 10), "The Type step", file: file, line: line)
        XCTAssertTrue(app.buttons["accountWizard.kind.firebase"].exists, file: file, line: line)
        XCTAssertFalse(app.textFields["Apple ID"].exists, "No shortcut to email and password", file: file, line: line)
    }
}
