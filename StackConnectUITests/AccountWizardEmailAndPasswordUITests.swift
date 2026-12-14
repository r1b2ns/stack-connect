import XCTest

/// The account wizard's email and password spotlight (plan
/// `account-connection-conversion.md` §2.1, §2.3, §2.5.3, §2.5.4): only while
/// the `appleIdSignIn` flag is ON, App Store Connect lists email and password
/// first, the API key form offers to switch to it, and the first Cancel on that
/// form offers it again. With the flag OFF none of it appears. The Continue
/// button is part of the step's form, after the fields.
final class AccountWizardEmailAndPasswordUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Method step

    func testEmailAndPasswordComesFirstWithTheFlagOn() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        app.openAddAccountWizard(choosing: "apple")

        let email = app.methodCard("appleIdSignIn")
        let team = app.methodCard("teamApiKey")
        let individual = app.methodCard("individualApiKey")
        XCTAssertTrue(email.waitForExistence(timeout: 10), "Email and password card")
        XCTAssertTrue(team.exists && individual.exists, "Both key cards")
        XCTAssertLessThan(email.frame.minY, team.frame.minY, "Email and password above the keys")
        XCTAssertLessThan(team.frame.minY, individual.frame.minY)
        XCTAssertTrue(app.staticTexts["About 1 minute · No computer needed"].exists, "The plain fact of the first card")
        // The same card as the key rows: same column, same width (no bigger tinted tile).
        XCTAssertEqual(email.frame.minX, team.frame.minX, accuracy: 1)
        XCTAssertEqual(email.frame.width, team.frame.width, accuracy: 1)
    }

    func testNoApiKeyGroupWithTheFlagOff() {
        app = .launchedOnEmptyStore(appleIdSignIn: false)
        app.openAddAccountWizard(choosing: "apple")

        XCTAssertTrue(app.methodCard("teamApiKey").waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["About 1 minute · No computer needed"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Keys keep working")).firstMatch.exists,
                       "No API Key group footer while the flag is OFF")
    }

    // MARK: - Continue inside the form

    func testContinueFollowsTheFieldsOnTheApiKeyStep() {
        app = .launchedOnEmptyStore(appleIdSignIn: false)
        app.openAddAccountWizard(choosing: "apple")
        let individual = app.methodCard("individualApiKey")
        XCTAssertTrue(individual.waitForExistence(timeout: 10))
        individual.tap()

        let keyID = app.textFields["accountWizard.apiKey.keyID"]
        let primary = app.buttons["accountWizard.primaryButton"]
        XCTAssertTrue(keyID.waitForExistence(timeout: 10), "The Key ID field")
        XCTAssertTrue(primary.waitForExistence(timeout: 5), "Continue is part of the form")
        XCTAssertFalse(primary.isEnabled, "Disabled until the key is filled in")
        XCTAssertGreaterThan(primary.frame.minY, keyID.frame.maxY, "Continue after the fields")
        let tutorial = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "How to generate the API key")).firstMatch
        if tutorial.exists {
            XCTAssertGreaterThan(tutorial.frame.minY, primary.frame.maxY, "The tutorial comes after Continue")
        }
    }

    // MARK: - Email and password: fields and Continue first

    func testEmailAndPasswordFieldsAndContinueComeFirst() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        openEmailAndPasswordCredentials()

        let appleID = app.textFields["Apple ID"]
        let password = app.secureTextFields["Password"]
        let savePassword = app.switches["Save password on this device"]
        let primary = app.buttons["accountWizard.primaryButton"]
        XCTAssertTrue(password.exists && savePassword.exists, "Password and its save toggle")
        XCTAssertTrue(primary.waitForExistence(timeout: 5), "Continue is part of the form")
        XCTAssertLessThan(appleID.frame.maxY, password.frame.minY + 1)
        XCTAssertLessThan(password.frame.maxY, savePassword.frame.minY)
        XCTAssertGreaterThan(primary.frame.minY, savePassword.frame.maxY, "Continue after the fields and the toggle")
        let securityKeyNote = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Accounts with a security key")).firstMatch
        if securityKeyNote.exists {
            XCTAssertLessThan(securityKeyNote.frame.maxY, primary.frame.minY + 1, "The security-key note before Continue")
        }
        XCTAssertTrue(primary.isHittable, "Continue above the fold")
    }

    func testTrustPanelAndHowItWorksComeAfterContinue() {
        app = .launchedOnEmptyStore(appleIdSignIn: true, connectionGuide: true)
        openEmailAndPasswordCredentials()

        let appleID = app.textFields["Apple ID"]
        let primary = app.buttons["accountWizard.primaryButton"]
        XCTAssertTrue(primary.waitForExistence(timeout: 5))
        XCTAssertTrue(appleID.isHittable, "The Apple ID field above the fold, before the trust panel")
        XCTAssertTrue(primary.isHittable, "Continue above the fold, before the trust panel")

        let usage = app.buttons["How Your Password Is Used"].firstMatch
        let howItWorks = app.buttons["How It Works"].firstMatch
        var swipes = 0
        while !(usage.exists && usage.isHittable && howItWorks.exists && howItWorks.isHittable) && swipes < 5 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(usage.exists, "The trust panel is still there (App Review)")
        XCTAssertTrue(howItWorks.exists)
        if primary.exists {
            XCTAssertGreaterThan(usage.frame.minY, primary.frame.maxY, "The trust panel below Continue")
        }
        XCTAssertGreaterThan(howItWorks.frame.minY, usage.frame.maxY, "How It Works last")
    }

    // MARK: - Switch on the API key form

    func testTheApiKeyFormSwitchesToEmailAndPassword() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        openTeamKeyCredentials()

        let switchRow = app.buttons["accountWizard.switchToEmailAndPassword"]
        XCTAssertTrue(switchRow.waitForExistence(timeout: 10), "The switch row on top of the key form")
        switchRow.tap()

        XCTAssertTrue(app.textFields["Apple ID"].waitForExistence(timeout: 10), "Email and password's Credentials step")
        XCTAssertFalse(app.textFields["accountWizard.apiKey.issuerID"].exists)
    }

    func testNoSwitchRowWithTheFlagOff() {
        app = .launchedOnEmptyStore(appleIdSignIn: false)
        openTeamKeyCredentials()

        XCTAssertFalse(app.buttons["accountWizard.switchToEmailAndPassword"].exists)
    }

    // MARK: - Rescue on cancel

    func testCancelOnTheApiKeyFormOffersEmailAndPasswordOnce() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        openTeamKeyCredentials()

        app.navigationBars.buttons["Cancel"].firstMatch.tap()
        let rescue = app.alerts["Don't have a key at hand?"]
        XCTAssertTrue(rescue.waitForExistence(timeout: 5), "The rescue prompt")
        rescue.buttons["Use Email and Password"].firstMatch.tap()

        XCTAssertTrue(app.textFields["Apple ID"].waitForExistence(timeout: 10), "Switched to email and password")
    }

    func testCancelAnywayClosesTheWizard() {
        app = .launchedOnEmptyStore(appleIdSignIn: true)
        openTeamKeyCredentials()

        app.navigationBars.buttons["Cancel"].firstMatch.tap()
        let rescue = app.alerts["Don't have a key at hand?"]
        XCTAssertTrue(rescue.waitForExistence(timeout: 5))
        rescue.buttons["Cancel Anyway"].firstMatch.tap()

        XCTAssertTrue(app.textFields["accountWizard.apiKey.issuerID"].waitForNonExistence(timeout: 10), "The wizard closed")
    }

    func testCancelWithTheFlagOffClosesAtOnce() {
        app = .launchedOnEmptyStore(appleIdSignIn: false)
        openTeamKeyCredentials()

        app.navigationBars.buttons["Cancel"].firstMatch.tap()

        XCTAssertFalse(app.alerts["Don't have a key at hand?"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.textFields["accountWizard.apiKey.issuerID"].waitForNonExistence(timeout: 10), "The wizard closed")
    }

    // MARK: - Steps

    /// Empty Home › the Type step › App Store Connect › the email and
    /// password card › (the guide's Skip, when it shows) › the Apple ID form.
    private func openEmailAndPasswordCredentials() {
        app.openAddAccountWizard(choosing: "apple")
        let email = app.methodCard("appleIdSignIn")
        XCTAssertTrue(email.waitForExistence(timeout: 10), "Email and password card")
        email.tap()
        let skip = app.buttons["Skip"].firstMatch
        if skip.waitForExistence(timeout: 5) {
            skip.tap()
        }
        XCTAssertTrue(app.textFields["Apple ID"].waitForExistence(timeout: 10), "Email and password's Credentials step")
    }

    private func openTeamKeyCredentials() {
        app.openAddAccountWizard(choosing: "apple")
        let team = app.methodCard("teamApiKey")
        XCTAssertTrue(team.waitForExistence(timeout: 10), "Team API Key card")
        team.tap()
        XCTAssertTrue(app.textFields["accountWizard.apiKey.issuerID"].waitForExistence(timeout: 10), "The team key form")
    }
}
