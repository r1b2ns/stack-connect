import XCTest

/// The StackConnect Push pages walked end to end for each profile (and Other
/// for each kind of accounts connected), against the copy of the prototype
/// (`push/Main.dc.html`): the three pages, the notification permission, the
/// paywall, then "Choose what sends alerts" (Settings › Push's rows) and
/// Done.
final class PushOnboardingProfileUITests: PushOnboardingUITestCase {

    /// What one profile shows, from the prototype.
    private struct Expectation {
        let profile: String
        var connected = "both"
        let title: String
        let body: String
        let foot: String
        /// Identifier suffix and title of the first alert of page 2.
        let firstAlert: (kind: String, title: String)
    }

    private let developerFoot = "GitHub Actions, GitLab CI/CD and Azure Pipelines. iOS 17.2 or later."
    private let pickAfter = "Pick what sends alerts after you subscribe."

    // MARK: Profiles

    func testDeveloper() {
        walk(Expectation(
            profile: "developer",
            title: "Follow your pipelines live on the Lock Screen",
            body: "Runs update by themselves until they finish, and alerts arrive when your app moves forward.",
            foot: developerFoot,
            firstAlert: ("buildFailed", "Build & Test failed")))
    }

    func testSupport() {
        walk(Expectation(
            profile: "support",
            title: "Answer reviews the moment they arrive",
            body: "Every new review on your apps, with the full text, and a reply right from the notification.",
            foot: "Mobile app reviews by country, some checked in the background.",
            firstAlert: ("lowReview", "New ★★☆☆☆ review in Brazil")))
    }

    func testMarketing() {
        walk(Expectation(
            profile: "marketing",
            title: "See every subscription and review as it happens",
            body: "New subscriptions, refunds and reviews, from every app you follow.",
            foot: "Revenue alerts for your mobile apps.",
            firstAlert: ("subscription", "New yearly subscription")))
    }

    func testManager() {
        walk(Expectation(
            profile: "manager",
            title: "Follow App Review live, from submission to release",
            body: "The review status stays on your Lock Screen, and you can release the moment it’s approved.",
            foot: "App Store Connect and TestFlight. iOS 17.2 or later.",
            firstAlert: ("approved", "Checkout 2.4 was approved")))
    }

    func testAdmin() {
        walk(Expectation(
            profile: "admin",
            title: "Approvals, refunds and billing, as they happen",
            body: "Follow App Review live and hear about refunds and billing problems right away.",
            foot: "Mobile app and revenue alerts.",
            firstAlert: ("approved", "Checkout 2.4 was approved")))
    }

    func testOtherWithStores() {
        walk(Expectation(
            profile: "other", connected: "stores",
            title: "Know the moment something happens",
            body: "Reviews, approvals and builds from every app you connected.",
            foot: pickAfter,
            firstAlert: ("approved", "Checkout 2.4 was approved")))
    }

    func testOtherWithCode() {
        walk(Expectation(
            profile: "other", connected: "code",
            title: "Follow your pipelines live on the Lock Screen",
            body: "Runs update by themselves until they finish, and you hear about failures right away.",
            foot: developerFoot,
            firstAlert: ("approved", "Checkout 2.4 was approved")))
    }

    func testOtherWithBoth() {
        walk(Expectation(
            profile: "other", connected: "both",
            title: "Know the moment your app moves forward",
            body: "Approvals, builds and reviews from every account you connected.",
            foot: pickAfter,
            firstAlert: ("approved", "Checkout 2.4 was approved")))
    }

    // MARK: Walk

    private func walk(_ expected: Expectation, file: StaticString = #filePath, line: UInt = #line) {
        launchPush(profile: expected.profile, connected: expected.connected)

        // 1 of 3: the lock-screen example.
        waitForStep("live", timeout: launchTimeout, file: file, line: line)
        assertText("StackConnect Push · 1 of 3", file: file, line: line)
        assertText(expected.title, file: file, line: line)
        assertText(expected.body, file: file, line: line)
        assertLabel(of: "pushOnboarding.live.foot", contains: [expected.foot], file: file, line: line)
        XCTAssertTrue(element("pushOnboarding.live.lockScreen").exists, file: file, line: line)
        XCTAssertFalse(back.exists, "No Back on the first page", file: file, line: line)
        assertPrimary("Continue", file: file, line: line)
        tapPrimary(file: file, line: line)

        // 2 of 3: the alerts, the profile's first on top.
        waitForStep("alerts", file: file, line: line)
        assertText("StackConnect Push · 2 of 3", file: file, line: line)
        assertText("Know the moment it happens", file: file, line: line)
        assertFirstAlert(expected.firstAlert, file: file, line: line)
        tapPrimary(file: file, line: line)

        // 3 of 3: privacy.
        waitForStep("privacy", file: file, line: line)
        assertText("Your keys never leave your iPhone", file: file, line: line)
        assertLabel(of: "pushOnboarding.privacy.keys", contains: ["Your keys stay on your iPhone"], file: file, line: line)
        assertLabel(of: "pushOnboarding.privacy.events", contains: ["Only the events you turn on"], file: file, line: line)
        assertLabel(of: "pushOnboarding.privacy.account", contains: ["No account, no e-mail"], file: file, line: line)
        assertLabel(of: "pushOnboarding.privacy.remove", contains: ["Remove it any time"], file: file, line: line)
        assertPrimary("Continue", file: file, line: line)
        tapPrimary(file: file, line: line)

        // The notification permission, before the plans.
        waitForStep("permission", file: file, line: line)
        assertText("Allow notifications", file: file, line: line)
        assertText("iOS asks once.", file: file, line: line)
        XCTAssertFalse(text(containing: "One last thing").exists, "Not the last step any more", file: file, line: line)
        XCTAssertFalse(text(containing: "Subscribed").exists, "Not subscribed yet", file: file, line: line)
        XCTAssertTrue(back.exists, "Back to privacy before the purchase", file: file, line: line)
        assertPrimary("Allow Notifications", file: file, line: line)
        tapPrimary(file: file, line: line)

        // The offer, with the 14-day trial.
        waitForStep("paywall", file: file, line: line)
        assertPaywallWithTrial(file: file, line: line)
        tapPrimary(file: file, line: line)

        // Choose what sends alerts: Settings › Push's rows, then Done.
        assertConfigureStep(file: file, line: line)
        tapPrimary(file: file, line: line)
        assertPushClosed(file: file, line: line)
    }

    private func assertFirstAlert(_ alert: (kind: String, title: String), file: StaticString, line: UInt) {
        let first = element("pushOnboarding.alert.\(alert.kind)")
        XCTAssertTrue(first.waitForExistence(timeout: stepTimeout), "Alert \(alert.kind)", file: file, line: line)
        XCTAssertTrue(first.label.contains(alert.title), "“\(first.label)” should contain “\(alert.title)”",
                      file: file, line: line)
        let kinds = ["buildFailed", "approved", "testFlightBuild", "testFlightFeedback", "lowReview",
                     "fiveStarReview", "subscription", "refund", "billing"]
        for kind in kinds where kind != alert.kind {
            let other = element("pushOnboarding.alert.\(kind)")
            if other.exists {
                XCTAssertLessThan(first.frame.minY, other.frame.minY, "\(alert.kind) comes before \(kind)",
                                  file: file, line: line)
            }
        }
    }
}
