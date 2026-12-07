import XCTest

/// Flag `googlePlaySignIn`: with it OFF, adding a Google Play account offers
/// only the service account key (no Method step, no "Sign in with Google"),
/// even while `googleSignIn` is ON. With it ON, the Method step offers both.
final class GooglePlaySignInFlagUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testGooglePlayOffersOnlyTheServiceAccountKeyWhileTheFlagIsOff() {
        app = .launchedOnEmptyStore(googlePlay: true, googleSignIn: true, googlePlaySignIn: false)
        app.openAddAccountWizard(choosing: "googlePlay")

        XCTAssertTrue(app.buttons["stackKeyFileInput.import"].firstMatch.waitForExistence(timeout: 10),
                      "Straight to the service account key form")
        XCTAssertFalse(app.methodCard("googleSignIn").exists, "No Google sign-in card")
        XCTAssertFalse(app.methodCard("serviceAccount").exists, "No Method step with a single method")
        XCTAssertFalse(app.buttons["Sign in with Google"].exists, "No Sign in with Google button")
    }

    func testGooglePlayOffersGoogleSignInWhileTheFlagIsOn() {
        app = .launchedOnEmptyStore(googlePlay: true, googleSignIn: true, googlePlaySignIn: true)
        app.openAddAccountWizard(choosing: "googlePlay")

        XCTAssertTrue(app.methodCard("serviceAccount").waitForExistence(timeout: 10), "Service account card")
        XCTAssertTrue(app.methodCard("googleSignIn").exists, "Google sign-in card")
    }
}
