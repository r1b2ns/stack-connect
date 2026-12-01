import XCTest

/// The App Store Connect Method step: the key kind is chosen first (Team API
/// Key, Individual API Key, plus email and password when the `appleIdSignIn`
/// flag is ON), and the Credentials step shows only that kind's fields.
final class AccountWizardMethodUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testAppStoreConnectOffersThreeMethodsWithTheAppleIdFlagOn() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        app.openAddAccountWizard(choosing: "apple")

        XCTAssertTrue(app.methodCard("teamApiKey").waitForExistence(timeout: 10), "Team API Key card")
        XCTAssertTrue(app.methodCard("individualApiKey").exists, "Individual API Key card")
        XCTAssertTrue(app.methodCard("appleIdSignIn").exists, "Email and password card")
    }

    func testAppStoreConnectOffersTwoMethodsWithTheAppleIdFlagOff() {
        app = .launchedOnEmptyStore(appleIdSignIn: false)
        app.openAddAccountWizard(choosing: "apple")

        XCTAssertTrue(app.methodCard("teamApiKey").waitForExistence(timeout: 10), "Team API Key card")
        XCTAssertTrue(app.methodCard("individualApiKey").exists, "Individual API Key card")
        XCTAssertFalse(app.methodCard("appleIdSignIn").exists, "No email and password card while the flag is OFF")
    }

    func testIndividualKeyHasNoIssuerIDField() {
        app = .launchedOnEmptyStore(appleIdSignIn: false)
        app.openAddAccountWizard(choosing: "apple")
        let individual = app.methodCard("individualApiKey")
        XCTAssertTrue(individual.waitForExistence(timeout: 10))

        individual.tap()

        XCTAssertTrue(app.textFields["accountWizard.apiKey.keyID"].waitForExistence(timeout: 10), "The Key ID field")
        XCTAssertFalse(app.textFields["accountWizard.apiKey.issuerID"].exists, "An individual key has no Issuer ID")
    }

    func testTeamKeyAsksForTheIssuerID() {
        app = .launchedOnEmptyStore(appleIdSignIn: false)
        app.openAddAccountWizard(choosing: "apple")
        let team = app.methodCard("teamApiKey")
        XCTAssertTrue(team.waitForExistence(timeout: 10))

        team.tap()

        XCTAssertTrue(app.textFields["accountWizard.apiKey.issuerID"].waitForExistence(timeout: 10), "The Issuer ID field")
        XCTAssertTrue(app.textFields["accountWizard.apiKey.keyID"].exists, "The Key ID field")
    }
}
