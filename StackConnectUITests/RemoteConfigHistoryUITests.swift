import XCTest

/// Remote Config's version history on fake data: list → what #47 changed →
/// a long JSON value's whole diff.
final class RemoteConfigHistoryUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testFromTheListToTheWholeDiff() {
        app = XCUIApplication()
        app.launchArguments = ["-StackFakeData", "YES", "-StackFakeDataReset", "YES", "-StackFakeCodeHosts", "none",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchForUITests()

        tap(button("All Apps and Accounts"), "All Apps and Accounts")
        tap(button("Service Account Key"), "The Firebase account")
        tap(button("trailhead-prod-4f2a1"), "The Trailhead project")
        tap(button("Remote Config"), "Remote Config")
        tap(button("Version History"), "The history's row")

        tap(element("remoteConfigHistory.version.47"), "The current version")
        XCTAssertTrue(app.navigationBars["Version #47"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Changes Since #46"].waitForExistence(timeout: 15), "Compared with the one before")

        tap(element("remoteConfigHistory.openValue.map_style_config"), "View Full Diff")
        XCTAssertTrue(element("remoteConfigValue.lines").waitForExistence(timeout: 15), "The diff line by line")
        XCTAssertTrue(element("remoteConfigValue.onlyChanges").exists)
    }

    // MARK: - Helpers

    private func button(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Swipes up until `element` is on screen (at most a few times), then taps.
    private func tap(_ element: XCUIElement, _ name: String) {
        _ = element.waitForExistence(timeout: 30)
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        XCTAssertTrue(element.exists && element.isHittable, name)
        element.tap()
    }
}
