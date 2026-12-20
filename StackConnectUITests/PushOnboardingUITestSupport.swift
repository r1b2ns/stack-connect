import XCTest

/// Launches and drives the StackConnect Push pages in the fake data mode
/// (`FakePushOnboardingScenario`): scripted purchases and permission, no
/// App Store, no system prompt. English, US locale and a
/// short fake delay keep every run identical.
class PushOnboardingUITestCase: XCTestCase {

    var app: XCUIApplication!

    /// Long enough for the first launch of the fake store on a cold simulator.
    let launchTimeout: TimeInterval = 30
    let stepTimeout: TimeInterval = 10

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    // MARK: Launch

    /// The push pages on their own (`-StackFakePushOnboarding YES`).
    @discardableResult
    func launchPush(profile: String = "developer", connected: String = "both", step: String? = nil,
                    extra: [String] = []) -> XCUIApplication {
        var arguments = ["-StackFakePushOnboarding", "YES",
                         "-StackFakePushProfile", profile,
                         "-StackFakePushConnected", connected]
        if let step { arguments += ["-StackFakePushStep", step] }
        return launch(arguments + extra)
    }

    /// The whole first-launch onboarding (`-StackFakeShowOnboarding YES`),
    /// with the push pages (always offered on iOS 17.2+ once an account is
    /// connected: the fake store has them), and an app lock the device "can"
    /// use (`-StackFakeAppLock available`) so its step is offered on a
    /// simulator without a passcode.
    @discardableResult
    func launchOnboarding(extra: [String] = []) -> XCUIApplication {
        launch(["-StackFakeShowOnboarding", "YES",
                "-StackFakeAppLock", "available"] + extra)
    }

    @discardableResult
    func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakePushDelay", "50",
            // Pinned OFF (default) so the fake store seeds no Google Play
            // account and Settings › Push hides its row, whatever a previous
            // run left on the simulator.
            "-featureFlag.googlePlayAccounts", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ] + arguments
        app.launchForUITests()
        self.app = app
        return app
    }

    // MARK: Elements

    /// A page's scroll view, or "Choose what sends alerts"'s list (Settings
    /// › Push's rows).
    func step(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "pushOnboarding.step.\(name)").firstMatch
    }

    /// Settings › Push's rows, shown by "Choose what sends alerts". Google
    /// Play is not one of them: its row shows only with `googlePlayAccounts`
    /// ON or a Google Play account stored, and these launches have neither.
    static let hubRows = ["pushSettings.appStoreConnect",
                          "pushSettings.github", "pushSettings.gitlab", "pushSettings.azureDevOps"]

    /// "Choose what sends alerts": Settings › Push's rows and a single Done.
    func assertConfigureStep(file: StaticString = #filePath, line: UInt = #line) {
        waitForStep("configure", file: file, line: line)
        XCTAssertTrue(app.navigationBars["Choose what sends alerts"].waitForExistence(timeout: stepTimeout),
                      "Its title", file: file, line: line)
        for identifier in Self.hubRows {
            XCTAssertTrue(element(identifier).waitForExistence(timeout: stepTimeout), identifier, file: file, line: line)
        }
        // Regression (c2015058): no Google Play row without the flag or a
        // Google Play account.
        XCTAssertFalse(element("pushSettings.googlePlay").exists, "No Google Play row", file: file, line: line)
        assertPrimary("Done", file: file, line: line)
        XCTAssertFalse(secondary.exists, "No Later", file: file, line: line)
    }

    var primary: XCUIElement { app.buttons["pushOnboarding.primary"] }
    var secondary: XCUIElement { app.buttons["pushOnboarding.secondary"] }
    var back: XCUIElement { app.buttons["pushOnboarding.back"] }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// A text whose label contains `text`, case-insensitively (eyebrows are
    /// drawn in capitals).
    func text(containing text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    // MARK: Assertions

    func waitForStep(_ name: String, timeout: TimeInterval? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(step(name).waitForExistence(timeout: timeout ?? stepTimeout), "Step \(name)", file: file, line: line)
    }

    func assertText(_ value: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(text(containing: value).waitForExistence(timeout: stepTimeout), "Text: \(value)", file: file, line: line)
    }

    func assertLabel(of identifier: String, contains values: [String], file: StaticString = #filePath, line: UInt = #line) {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: stepTimeout), identifier, file: file, line: line)
        for value in values {
            XCTAssertTrue(target.label.localizedCaseInsensitiveContains(value),
                          "\(identifier): “\(target.label)” should contain “\(value)”", file: file, line: line)
        }
    }

    func assertPrimary(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(primary.waitForExistence(timeout: stepTimeout), file: file, line: line)
        let matches = NSPredicate(format: "label == %@", title)
        let expectation = XCTNSPredicateExpectation(predicate: matches, object: primary)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: stepTimeout), .completed,
                       "Primary “\(primary.label)” should be “\(title)”", file: file, line: line)
    }

    func assertSecondary(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(secondary.waitForExistence(timeout: stepTimeout), file: file, line: line)
        XCTAssertEqual(secondary.label, title, file: file, line: line)
    }

    /// The switch's on/off state ("1" / "0").
    func assertSwitch(_ identifier: String, isOn: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches[identifier]
        XCTAssertTrue(toggle.waitForExistence(timeout: stepTimeout), identifier, file: file, line: line)
        XCTAssertEqual(toggle.value as? String, isOn ? "1" : "0", "\(identifier) on: \(isOn)", file: file, line: line)
    }

    /// Taps the primary button once it can be tapped.
    func tapPrimary(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(primary.waitForExistence(timeout: stepTimeout), file: file, line: line)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true AND isHittable == true"),
                                                object: primary)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: stepTimeout), .completed, "Primary enabled",
                       file: file, line: line)
        primary.tap()
    }

    func tapSecondary(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(secondary.waitForExistence(timeout: stepTimeout), file: file, line: line)
        secondary.tap()
    }

    /// Live → Alerts → Privacy → the notification permission (before the
    /// paywall), with the Continue button.
    func walkToPermission(file: StaticString = #filePath, line: UInt = #line) {
        waitForStep("live", timeout: launchTimeout, file: file, line: line)
        tapPrimary(file: file, line: line)
        waitForStep("alerts", file: file, line: line)
        tapPrimary(file: file, line: line)
        waitForStep("privacy", file: file, line: line)
        tapPrimary(file: file, line: line)
        waitForStep("permission", file: file, line: line)
    }

    /// Live → Alerts → Privacy → Permission → Paywall: Allow Notifications
    /// (the fake prompt allows by default), or See plans when the banner
    /// shows (`-StackFakePushPermission deny|denied`).
    func walkToPaywall(file: StaticString = #filePath, line: UInt = #line) {
        walkToPermission(file: file, line: line)
        tapPrimary(file: file, line: line)
        if !step("paywall").waitForExistence(timeout: 2) {
            // Refused: the banner shows, See plans goes on.
            XCTAssertTrue(element("pushOnboarding.permission.denied").waitForExistence(timeout: stepTimeout),
                          "The refusal banner", file: file, line: line)
            tapPrimary(file: file, line: line)
        }
        waitForStep("paywall", file: file, line: line)
    }

    /// The offer with the 14-day trial (prototype paywall, Yearly picked).
    func assertPaywallWithTrial(file: StaticString = #filePath, line: UInt = #line) {
        assertText("StackConnect Push", file: file, line: line)
        assertText("CI/CD runs live on the Lock Screen and Dynamic Island", file: file, line: line)
        assertLabel(of: "pushOnboarding.plan.yearly",
                    contains: ["Yearly", "14 days free, then US$ 9.99/year", "US$ 9.99", "Save 16%"], file: file, line: line)
        assertLabel(of: "pushOnboarding.plan.monthly",
                    contains: ["Monthly", "14 days free, then US$ 0.99/month", "US$ 0.99"], file: file, line: line)
        XCTAssertTrue(element("pushOnboarding.plan.yearly").isSelected, "Yearly is picked", file: file, line: line)
        assertLabel(of: "pushOnboarding.paywall.renewal",
                    contains: ["US$ 9.99 per year after a 14-day free trial. Renews automatically until you cancel in Settings › Apple ID › Subscriptions, at least 24 hours before the period ends."],
                    file: file, line: line)
        assertLabel(of: "pushOnboarding.paywall.redeem", contains: ["Redeem Code"], file: file, line: line)
        assertLabel(of: "pushOnboarding.paywall.restore", contains: ["Restore Purchases"], file: file, line: line)
        assertLabel(of: "pushOnboarding.paywall.terms", contains: ["Terms of Use"], file: file, line: line)
        assertLabel(of: "pushOnboarding.paywall.privacy", contains: ["Privacy Policy"], file: file, line: line)
        assertPrimary("Start 14-Day Free Trial", file: file, line: line)
        assertSecondary("Not now", file: file, line: line)
    }

    /// The push pages closed (the cover went away).
    func assertPushClosed(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(primary.waitForNonExistence(timeout: stepTimeout), "The push pages closed", file: file, line: line)
    }
}
