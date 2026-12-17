import XCTest

/// Regression: Google's 403 `PERMISSION_DENIED` on the Analytics link
/// (`analyticsDetails`) left the Analytics dashboard with Google's raw English
/// text and only Retry. On fake data with `-StackFakeFirebaseAnalyticsDenied
/// YES`, the dashboard (opened from Today's crash spike card) offers Google
/// Cloud IAM with a Share Link button, "Ask an Admin", Retry and Share Error.
final class AnalyticsPermissionDeniedUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testPermissionDeniedOffersIAMShareLinkAndAskAnAdmin() {
        app = launch()

        let card = app.buttons["today.card.crash_spike"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "The crash spike card")
        XCTAssertTrue(scrollTo(card))
        card.tap()
        XCTAssertTrue(app.navigationBars["Analytics Dashboard"].waitForExistence(timeout: 15), "The Analytics dashboard")

        XCTAssertTrue(element("consoleLink.open.iam").waitForExistence(timeout: 15), "Open Google Cloud IAM")
        XCTAssertTrue(element("consoleLink.share.iam").exists, "Share Link next to it")
        XCTAssertTrue(element("permissionRequest.share").exists, "Ask an Admin")
        XCTAssertTrue(app.buttons["Retry"].exists, "Retry stays")
        XCTAssertTrue(app.buttons["Share Error"].exists, "Share Error stays")
        let rawGoogleText = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "The caller does not have permission"))
        XCTAssertEqual(rawGoogleText.count, 0, "Google's raw text is not the message")
        let explanation = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Firebase Analytics Viewer"))
        XCTAssertGreaterThan(explanation.count, 0, "The localized explanation")
    }

    // MARK: - Helpers

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeFirebaseAnalyticsDenied", "YES",
            "-featureFlag.today", "YES",
            "-StackFakeCodeHosts", "none",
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
