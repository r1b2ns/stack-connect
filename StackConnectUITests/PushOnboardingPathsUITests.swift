import XCTest

/// The other ways through the StackConnect Push pages: no trial, already
/// subscribed, a redeemed code, a refused permission, a failed setup task,
/// Back, the ways out, and the onboarding without the pages (flag OFF).
final class PushOnboardingPathsUITests: PushOnboardingUITestCase {

    // MARK: Paywall

    func testNoTrialOffersSubscribe() {
        launchPush(extra: ["-StackFakePushTrial", "NO"])
        walkToPaywall()

        assertLabel(of: "pushOnboarding.plan.yearly",
                    contains: ["Yearly", "US$ 0.83/month, billed yearly", "US$ 9.99", "Save 16%"])
        assertLabel(of: "pushOnboarding.plan.monthly", contains: ["Monthly", "Billed monthly", "US$ 0.99"])
        assertLabel(of: "pushOnboarding.paywall.renewal",
                    contains: ["US$ 9.99 per year. Renews automatically until you cancel in Settings › Apple ID › Subscriptions"])
        XCTAssertFalse(element("pushOnboarding.paywall.renewal").label.contains("trial"))
        assertPrimary("Subscribe")
        assertSecondary("Not now")

        element("pushOnboarding.plan.monthly").tap()

        assertLabel(of: "pushOnboarding.paywall.renewal", contains: ["US$ 0.99 per month. Renews automatically"])
        XCTAssertTrue(element("pushOnboarding.plan.monthly").isSelected)

        tapPrimary()
        waitForStep("permission")
        assertText("Subscribed")
    }

    func testAlreadySubscribedShowsThePlanThenContinues() {
        launchPush(extra: ["-StackFakePushSubscribed", "YES"])
        walkToPaywall()

        assertText("Already subscribed")
        assertText("You already have StackConnect Push")
        // Each row is its own element: Plan, Free until, Then.
        assertText("Plan")
        assertText("Yearly")
        assertText("Free until")
        assertText("Then")
        assertText("US$ 9.99/year")
        XCTAssertFalse(element("pushOnboarding.plan.yearly").exists, "No offer for a subscriber")
        XCTAssertFalse(secondary.exists, "No Not now for a subscriber")
        assertPrimary("Continue")

        tapPrimary()

        waitForStep("permission")
        assertText("Already subscribed")
    }

    func testRedeemingACodeLeadsToThePermission() {
        launchPush()
        walkToPaywall()

        let redeem = element("pushOnboarding.paywall.redeem")
        if !redeem.isHittable { step("paywall").swipeUp() }
        redeem.tap()

        waitForStep("permission")
        assertText("Code redeemed · 3 months free")
    }

    // MARK: Permission

    func testRefusedPermissionShowsTheBannerThenTheSetupWithNotificationsOff() {
        launchPush(extra: ["-StackFakePushPermission", "deny"])
        walkToPaywall()
        tapPrimary()
        waitForStep("permission")
        assertPrimary("Allow Notifications")

        tapPrimary()

        XCTAssertTrue(element("pushOnboarding.permission.denied").waitForExistence(timeout: stepTimeout))
        assertText("Notifications are off, so push can’t reach you.")
        assertPrimary("Continue")

        tapPrimary()

        waitForStep("configure")
        XCTAssertTrue(element("pushOnboarding.configure.notificationsOff").waitForExistence(timeout: stepTimeout))
        assertText("Notifications are off. Live Activities still work")
        assertPrimary("Turn On Alerts · 2 items")
    }

    // MARK: Setup

    func testAFailedTaskStaysOnScreenThenContinues() {
        launchPush(step: "configure", extra: ["-StackFakePushApplyFailures", "repo"])
        waitForStep("configure", timeout: launchTimeout)
        assertPrimary("Turn On Alerts · 2 items")

        tapPrimary()

        waitForStep("applying")
        XCTAssertTrue(element("pushOnboarding.applying.failed").waitForExistence(timeout: stepTimeout))
        assertText("1 item couldn’t be set up. Try it again in Settings › Push.")
        assertLabel(of: "pushOnboarding.task.device.0", contains: ["Registering this iPhone with StackConnect Push"])
        assertLabel(of: "pushOnboarding.task.repo.1",
                    contains: ["Creating the webhook on acme/checkout-ios", "Couldn’t be set up. Try again in Settings › Push."])
        assertLabel(of: "pushOnboarding.task.app.2", contains: ["Turning on App Store Connect alerts for Checkout"])
        assertPrimary("Continue")

        tapPrimary()

        waitForStep("done")
        assertText("Your alerts are on")
        assertText("1 app sends alerts to this iPhone.")
    }

    func testTogglingChangesTheCountAndTheTasks() {
        launchPush(profile: "admin", step: "configure")
        waitForStep("configure", timeout: launchTimeout)
        assertText("REVENUE ALERTS · Checkout")
        assertPrimary("Turn On Alerts · 1 item")

        let checkout = app.switches["pushOnboarding.configure.app.Checkout"]
        if !checkout.isHittable { step("configure").swipeUp() }
        // The switch itself sits at the trailing edge of the row.
        checkout.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()

        assertSwitch("pushOnboarding.configure.app.Checkout", isOn: false)
        assertPrimary("Turn On Alerts · 0 items")

        tapPrimary()

        waitForStep("done")
        assertText("Nothing sends alerts yet.")
    }

    // MARK: Back

    func testBackReturnsThroughTheIntroPages() {
        launchPush()
        walkToPaywall()

        back.tap()
        waitForStep("privacy")
        back.tap()
        waitForStep("alerts")
        back.tap()
        waitForStep("live")
        XCTAssertFalse(back.exists, "No Back on the first page")
    }

    // MARK: Ways out

    func testNotNowClosesThePushPages() {
        launchPush()
        walkToPaywall()

        tapSecondary()

        assertPushClosed()
    }

    func testNotNowGoesOnToTheAppLockStep() {
        launchOnboarding()
        skipToPush()
        walkToPaywall()

        tapSecondary()

        assertAppLockStep()
    }

    func testLaterGoesOnToTheAppLockStep() {
        launchOnboarding()
        skipToPush()
        walkToPaywall()
        tapPrimary()
        waitForStep("permission")
        tapPrimary()
        waitForStep("configure")
        assertSecondary("Later")

        tapSecondary()

        assertAppLockStep()
    }

    /// Regression: the push pages are no longer behind a feature flag. With
    /// no flag launch argument, skipping through the onboarding reaches
    /// them before the app lock.
    func testThePushPagesShowWithoutAFeatureFlag() {
        launchOnboarding()

        skipToPush()

        XCTAssertTrue(step("live").exists, "The push pages are offered")
        XCTAssertTrue(primary.exists)
        XCTAssertFalse(appLockTitle.exists, "The app lock comes after them")
    }

    // MARK: Onboarding helpers

    /// Welcome → profile → connect loops by Skip until the push pages show.
    private func skipToPush(file: StaticString = #filePath, line: UInt = #line) {
        skipOnboardingSteps(until: step("live"), file: file, line: line)
    }

    private func skipOnboardingSteps(until target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let skip = app.buttons["onboarding.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: launchTimeout), "The onboarding", file: file, line: line)
        for _ in 0..<10 {
            if target.waitForExistence(timeout: 2) { return }
            guard skip.exists, skip.isHittable else { continue }
            skip.tap()
        }
        XCTAssertTrue(target.waitForExistence(timeout: stepTimeout), "Reached \(target)", file: file, line: line)
    }

    /// The app lock step's title (the fake authenticator reports Face ID).
    private var appLockTitle: XCUIElement { app.staticTexts["Protect StackConnect with Face ID"] }

    private func assertAppLockStep(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(appLockTitle.waitForExistence(timeout: stepTimeout), "The app lock step", file: file, line: line)
        XCTAssertTrue(app.buttons["onboarding.secondary"].exists, "Its Not Now", file: file, line: line)
        XCTAssertFalse(step("live").exists, file: file, line: line)
    }
}
