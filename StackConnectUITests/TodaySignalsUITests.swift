import XCTest

/// Today's attention signals (flag `today`, plan `today.md` phase 5) on fake
/// data: the Northwind CI distribution certificate that expires in 9 days
/// with 2 profiles depending on it, and the Trailhead 4.2.0 crash spike from
/// GA4. Both sit in Needs attention and open their screens.
final class TodaySignalsUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testTheCertificateAndTheCrashSpikeAreInNeedsAttention() {
        app = launch()

        let attention = element("today.section.attention")
        XCTAssertTrue(attention.waitForExistence(timeout: 60), "Needs attention")
        let certificate = attention.descendants(matching: .any)["today.card.certificate_expiring"].firstMatch
        XCTAssertTrue(certificate.waitForExistence(timeout: 60), "The certificate about to expire")
        XCTAssertTrue(certificate.label.contains("Expires in 9 days"), "Its expiry: \(certificate.label)")
        XCTAssertTrue(certificate.label.contains("2 profiles depend on it"), "Its profiles: \(certificate.label)")
        let spike = attention.descendants(matching: .any)["today.card.crash_spike"].firstMatch
        XCTAssertTrue(spike.waitForExistence(timeout: 60), "The crash spike")
        XCTAssertTrue(spike.label.contains("4.2.0"), "The version: \(spike.label)")
    }

    func testOpeningTheCertificateShowsItsDetail() {
        app = launch()

        let card = app.buttons["today.card.certificate_expiring"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "The certificate card")
        XCTAssertTrue(scrollTo(card))
        card.tap()

        XCTAssertTrue(app.navigationBars["Certificate"].waitForExistence(timeout: 15), "The certificate detail")
    }

    func testOpeningTheCrashSpikeShowsTheAnalyticsDashboard() {
        app = launch()

        let card = app.buttons["today.card.crash_spike"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "The crash spike card")
        XCTAssertTrue(scrollTo(card))
        card.tap()

        XCTAssertTrue(app.navigationBars["Analytics Dashboard"].waitForExistence(timeout: 15), "The Analytics dashboard")
    }

    // MARK: - Helpers

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.today", "YES",
            "-featureFlag.githubAccounts", "NO",
            "-featureFlag.gitlabAccounts", "NO",
            "-featureFlag.azureDevOpsAccounts", "NO",
            "-featureFlag.projects", "NO",
            "-featureFlag.authenticator", "NO",
            "-featureFlag.googlePlayAccounts", "NO",
            "-featureFlag.googleSignIn", "NO",
            "-featureFlag.appleIdSignIn", "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launch()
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
