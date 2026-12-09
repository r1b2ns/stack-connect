import XCTest

/// Today's current release card (flag `today`, plan `today.md` phase 5) on
/// fake data with `projects` and Google Play ON: the project "Trailhead
/// Release" has its App Store phased release and its Google Play rollout in
/// motion, shown once as a Live card that opens the project.
final class TodayCurrentReleaseUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testTheProjectsReleaseAcrossStoresIsOneLiveCardThatOpensTheProject() {
        app = launch()

        let live = element("today.section.live")
        XCTAssertTrue(live.waitForExistence(timeout: 60), "Live")
        let card = live.descendants(matching: .any)["today.card.current_release"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "The current release card")
        XCTAssertTrue(card.label.contains(FakeIds.projectName), "The project: \(card.label)")

        XCTAssertTrue(scrollTo(card))
        card.tap()

        XCTAssertTrue(element("projectHome.header").waitForExistence(timeout: 15), "The project home opens")
    }

    // MARK: - Helpers

    private enum FakeIds {
        static let projectName = "Trailhead Release"
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-featureFlag.today", "YES",
            "-featureFlag.projects", "YES",
            "-featureFlag.googlePlayAccounts", "YES",
            "-featureFlag.githubAccounts", "NO",
            "-featureFlag.gitlabAccounts", "NO",
            "-featureFlag.azureDevOpsAccounts", "NO",
            "-featureFlag.authenticator", "NO",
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
