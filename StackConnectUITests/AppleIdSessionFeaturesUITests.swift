import XCTest

/// What an App Store Connect account added with email and password (an Apple
/// ID session) can't use is shown disabled with its reason, not hidden
/// (`AccountFeature`): App Detail's Analytics row, its footer and the "Add an
/// API Key" way out. Runs on fake data with `-StackFakeAppleIdSession YES`,
/// which seeds "Jordan Avery (Personal)" as a session account; "Northwind
/// Labs" keeps its API key.
final class AppleIdSessionFeaturesUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testAnalyticsIsDisabledWithItsReasonForASessionAccount() {
        app = .launchedOnFakeDataWithSessionAccount()
        app.openAppDetail(account: "Jordan Avery (Personal)", app: "Tide Tables")

        let analytics = app.revealButton("appDetail.analytics")
        XCTAssertFalse(analytics.isEnabled, "Analytics is shown, but disabled")
        let reason = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Analytics needs an App Store Connect API key")).firstMatch
        XCTAssertTrue(reason.exists, "The footer says why")

        let addKey = app.revealButton("appDetail.addApiKey")
        XCTAssertTrue(addKey.isEnabled)
        addKey.tap()
        let skip = app.buttons["Skip"].firstMatch
        if skip.waitForExistence(timeout: 3) {
            skip.tap()
        }
        XCTAssertTrue(app.textFields["accountWizard.apiKey.issuerID"].waitForExistence(timeout: 10),
                      "\"Add an API Key\" opens the team API key form")
        // The person already has an email-and-password account and came for
        // a key: the form never suggests email and password (flag ON).
        XCTAssertFalse(app.buttons["accountWizard.switchToEmailAndPassword"].exists,
                       "No \"Use email and password\" row on this entry")

        // Cancel just closes: no "Don't have a key at hand?" rescue.
        app.navigationBars.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.textFields["accountWizard.apiKey.issuerID"].waitForNonExistence(timeout: 10), "The wizard closed")
        XCTAssertFalse(app.alerts["Don't have a key at hand?"].exists, "No rescue prompt")
        XCTAssertTrue(app.buttons["appDetail.addApiKey"].waitForExistence(timeout: 10), "Back on the App Detail")
    }

    func testAnalyticsStaysEnabledForAnApiKeyAccount() {
        app = .launchedOnFakeDataWithSessionAccount()
        app.openAppDetail(account: "Northwind Labs", app: "Trailhead")

        let analytics = app.revealButton("appDetail.analytics")
        XCTAssertTrue(analytics.isEnabled)
        XCTAssertFalse(app.buttons["appDetail.addApiKey"].exists, "No footer for an API key account")
    }
}

private extension XCUIApplication {

    /// A freshly seeded fake store whose personal App Store Connect account
    /// is an Apple ID session account, in English, without the connection guide,
    /// email and password offered (flag `appleIdSignIn` ON).
    static func launchedOnFakeDataWithSessionAccount() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeAppleIdSession", "YES",
            // ON so the "Add an API Key" assertions mean something: the
            // regular API key form would offer email and password.
            "-featureFlag.appleIdSignIn", "YES",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launchForUITests()
        return app
    }

    /// Home › Accounts › `account` › `app`.
    func openAppDetail(account: String, app appName: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts")).firstMatch, "Accounts", file: file, line: line)
        tap(buttons.matching(NSPredicate(format: "label CONTAINS %@", account)).firstMatch, account, file: file, line: line)
        tap(buttons.matching(NSPredicate(format: "label CONTAINS %@", appName)).firstMatch, appName, file: file, line: line)
    }

    /// The button `identifier`, swiped into view.
    ///
    /// Visibility is read from the frame, not `isHittable`: right after the
    /// push, a row of the lazy list can exist with no layout yet, and
    /// `isHittable` then fails the test ("Activation point invalid") instead
    /// of returning false.
    func revealButton(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let button = buttons[identifier].firstMatch
        let screen = windows.firstMatch.frame
        func isOnScreen() -> Bool {
            guard button.exists else { return false }
            let frame = button.frame
            return !frame.isEmpty && screen.contains(frame)
        }
        var swipes = 0
        while !isOnScreen() && swipes < 6 {
            swipeUp()
            swipes += 1
        }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "The \(identifier) button", file: file, line: line)
        return button
    }

    private func tap(_ element: XCUIElement, _ label: String, file: StaticString, line: UInt) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "The \"\(label)\" row", file: file, line: line)
        element.tap()
    }
}
