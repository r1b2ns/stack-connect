import XCTest

/// The other ways through the StackConnect Push pages: no trial, already
/// subscribed, a redeemed code, the notification permission before the
/// paywall (refused now, refused before, allowed before), "Choose what sends
/// alerts" (Settings › Push's rows and screens inside the pages), Back, the
/// ways out, and the onboarding without the pages (flag OFF).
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
        assertConfigureStep()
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

        assertConfigureStep()
    }

    /// Regression: already subscribed, the permission is still asked first
    /// (before "Already subscribed"), and its button says Continue after a
    /// refusal (no plans to see).
    func testAlreadySubscribedIsAskedForNotificationsFirst() {
        launchPush(extra: ["-StackFakePushSubscribed", "YES", "-StackFakePushPermission", "deny"])
        walkToPermission()
        assertPrimary("Allow Notifications")

        tapPrimary()

        XCTAssertTrue(element("pushOnboarding.permission.denied").waitForExistence(timeout: stepTimeout))
        assertPrimary("Continue")
        tapPrimary()
        waitForStep("paywall")
        assertText("Already subscribed")
    }

    func testRedeemingACodeLeadsToTheChoiceOfAlerts() {
        launchPush()
        walkToPaywall()

        let redeem = element("pushOnboarding.paywall.redeem")
        if !redeem.isHittable { step("paywall").swipeUp() }
        redeem.tap()

        assertConfigureStep()
    }

    // MARK: Permission

    /// Regression: the permission comes before the paywall, and a refusal
    /// never blocks the purchase.
    func testRefusedPermissionShowsTheBannerThenThePaywall() {
        launchPush(extra: ["-StackFakePushPermission", "deny"])
        walkToPermission()
        XCTAssertFalse(step("paywall").exists, "Not subscribed yet")
        assertPrimary("Allow Notifications")

        tapPrimary()

        XCTAssertTrue(element("pushOnboarding.permission.denied").waitForExistence(timeout: stepTimeout))
        assertText("Notifications are off, so push can’t reach you.")
        assertPrimary("See plans")

        tapPrimary()

        waitForStep("paywall")
        assertPaywallWithTrial()
        tapPrimary()
        assertConfigureStep()
    }

    /// Notifications allowed before: privacy opens the plans, no
    /// permission page.
    func testNotificationsAllowedBeforeSkipThePermission() {
        launchPush(extra: ["-StackFakePushPermission", "authorized"])
        waitForStep("live", timeout: launchTimeout)
        tapPrimary()
        waitForStep("alerts")
        tapPrimary()
        waitForStep("privacy")
        assertPrimary("See plans")

        tapPrimary()

        waitForStep("paywall")
        XCTAssertFalse(step("permission").exists, "No permission page")
    }

    /// Refused before: the banner shows at once (iOS won't ask again), and
    /// See plans goes on.
    func testNotificationsRefusedBeforeShowTheBannerAtOnce() {
        launchPush(extra: ["-StackFakePushPermission", "denied"])
        walkToPermission()

        XCTAssertTrue(element("pushOnboarding.permission.denied").waitForExistence(timeout: stepTimeout))
        assertPrimary("See plans")

        tapPrimary()

        waitForStep("paywall")
    }

    // MARK: Choose what sends alerts

    /// A row pushes the same screen as Settings › Push inside the pages
    /// (their header and Done stay); Back returns to the rows.
    func testARowOpensItsSettingsScreenInsideThePagesAndBackReturns() {
        launchPush(step: "configure")
        waitForStep("configure", timeout: launchTimeout)
        assertConfigureStep()

        element("pushSettings.appStoreConnect").tap()

        XCTAssertTrue(app.navigationBars["App Store Connect"].waitForExistence(timeout: stepTimeout), "Settings › Push › App Store Connect")
        XCTAssertTrue(element("pushOnboarding.progress").exists, "The pages' header stays")
        assertPrimary("Done")

        app.navigationBars["App Store Connect"].buttons.firstMatch.tap()

        XCTAssertTrue(app.navigationBars["Choose what sends alerts"].waitForExistence(timeout: stepTimeout), "Back on the rows")

        element("pushSettings.github").tap()

        XCTAssertTrue(app.navigationBars["GitHub"].waitForExistence(timeout: stepTimeout), "Settings › Push › GitHub")
        app.navigationBars["GitHub"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Choose what sends alerts"].waitForExistence(timeout: stepTimeout))
    }

    /// Done from a row's screen ends the pages subscribed too.
    func testDoneFromARowsScreenClosesThePages() {
        launchPush(step: "configure")
        waitForStep("configure", timeout: launchTimeout)
        element("pushSettings.github").tap()
        XCTAssertTrue(app.navigationBars["GitHub"].waitForExistence(timeout: stepTimeout))

        tapPrimary()

        assertPushClosed()
    }

    // MARK: Back

    func testBackReturnsThroughTheIntroPages() {
        launchPush()
        walkToPermission()

        back.tap()
        waitForStep("privacy")
        tapPrimary()
        waitForStep("permission")
        tapPrimary()
        waitForStep("paywall")

        // The permission was answered: Back skips it.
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

    /// The first-run onboarding shows the same rows; Done goes on to the
    /// app lock.
    func testDoneGoesOnToTheAppLockStep() {
        launchOnboarding()
        skipToPush()
        walkToPaywall()
        tapPrimary()
        assertConfigureStep()

        tapPrimary()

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
