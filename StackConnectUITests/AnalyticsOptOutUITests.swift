import XCTest

/// Settings › Security & Privacy › "Share usage analytics" switched OFF: the
/// opt-out sheet explains what is collected (three pages) before asking to
/// confirm. The switch never shows OFF unless "Turn Off" is tapped.
///
/// Fake data mode, English, flag `networkAudit` ON. Each test leaves
/// analytics ON (switching ON shows no sheet).
final class AnalyticsOptOutUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: - Tests

    /// Off → sheet (switch still ON) → Next and a swipe through the pages →
    /// Keep On: still ON. Then off again → Next, Next → Turn Off: OFF.
    /// Switching it back ON shows no sheet.
    func testKeepOnLeavesAnalyticsOnAndTurnOffTurnsThemOff() {
        app = .launchedForAnalyticsOptOut()
        let toggle = app.openAnalyticsToggle()

        // Off: the sheet, the switch still ON.
        app.tapSwitch(toggle)
        let sheet = app.optOutSheet
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "The opt-out sheet")
        XCTAssertTrue(app.optOutPage(0).exists, "Page 1")
        XCTAssertTrue(app.staticTexts["It doesn't identify you"].exists)
        XCTAssertEqual(toggle.value as? String, "1", "The switch never shows OFF before the confirmation")

        // Next, then a swipe.
        app.buttons["analyticsOptOut.next"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No tracking, no ads"].waitForExistence(timeout: 5), "Page 2 after Next")
        app.optOutPage(1).swipeLeft()
        let keepOn = app.buttons["analyticsOptOut.keepOn"].firstMatch
        XCTAssertTrue(keepOn.waitForExistence(timeout: 5), "Page 3 after a swipe: the question")
        XCTAssertTrue(app.staticTexts["Turn off usage analytics?"].exists)
        XCTAssertTrue(app.buttons["analyticsOptOut.openAudit"].exists, "The Audit button (flag networkAudit ON)")
        XCTAssertTrue(app.buttons["analyticsOptOut.turnOff"].exists)

        keepOn.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Keep On closes the sheet")
        XCTAssertEqual(toggle.value as? String, "1", "Keep On: still ON")

        // Off again, through Next twice, then Turn Off.
        app.tapSwitch(toggle)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        app.buttons["analyticsOptOut.next"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No tracking, no ads"].waitForExistence(timeout: 5))
        app.buttons["analyticsOptOut.next"].firstMatch.tap()
        let turnOff = app.buttons["analyticsOptOut.turnOff"].firstMatch
        XCTAssertTrue(turnOff.waitForExistence(timeout: 5))
        turnOff.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Turn Off closes the sheet")
        XCTAssertEqual(toggle.value as? String, "0", "Turn Off: OFF")

        // ON again: no sheet.
        app.tapSwitch(toggle)
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertFalse(sheet.waitForExistence(timeout: 2), "Switching ON shows no sheet")
    }

    /// Swiping the sheet down is a "Keep On": the switch stays ON.
    func testDismissingTheSheetKeepsAnalyticsOn() {
        app = .launchedForAnalyticsOptOut()
        let toggle = app.openAnalyticsToggle()

        app.tapSwitch(toggle)
        let sheet = app.optOutSheet
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))

        let top = app.optOutPage(0).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
        top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.0)))

        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Swiped away")
        XCTAssertEqual(toggle.value as? String, "1", "Dismissed: still ON")
    }

    /// The Audit button closes the sheet, keeps analytics ON and opens the
    /// Audit.
    func testOpenAuditFromTheSheetKeepsAnalyticsOnAndShowsTheAudit() {
        app = .launchedForAnalyticsOptOut()
        let toggle = app.openAnalyticsToggle()

        app.tapSwitch(toggle)
        XCTAssertTrue(app.optOutSheet.waitForExistence(timeout: 10))
        app.buttons["analyticsOptOut.next"].firstMatch.tap()
        app.buttons["analyticsOptOut.next"].firstMatch.tap()
        let openAudit = app.buttons["analyticsOptOut.openAudit"].firstMatch
        XCTAssertTrue(openAudit.waitForExistence(timeout: 5))
        openAudit.tap()

        XCTAssertTrue(app.optOutSheet.waitForNonExistence(timeout: 10), "The sheet closes")
        XCTAssertTrue(app.navigationBars["Audit"].waitForExistence(timeout: 10), "The Audit opens")
        let telemetry = app.buttons["Telemetry"].firstMatch
        XCTAssertTrue(telemetry.waitForExistence(timeout: 10), "The Telemetry filter chip")
        XCTAssertTrue(telemetry.isSelected, "The Audit opens on the Telemetry filter")
        XCTAssertFalse(app.buttons["All"].firstMatch.isSelected, "Not on All")

        app.navigationBars["Audit"].buttons.firstMatch.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "1", "Still ON")
    }

    /// Without the Audit (flag `networkAudit` OFF) the last page never
    /// mentions it, and still asks the question.
    func testWithoutTheAuditTheLastPageHasNoAuditButton() {
        app = .launchedForAnalyticsOptOut(networkAudit: false)
        let toggle = app.openAnalyticsToggle()

        app.tapSwitch(toggle)
        XCTAssertTrue(app.optOutSheet.waitForExistence(timeout: 10))
        app.buttons["analyticsOptOut.next"].firstMatch.tap()
        app.buttons["analyticsOptOut.next"].firstMatch.tap()

        let keepOn = app.buttons["analyticsOptOut.keepOn"].firstMatch
        XCTAssertTrue(keepOn.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["It helps us improve"].exists)
        XCTAssertFalse(app.buttons["analyticsOptOut.openAudit"].exists, "No Audit button")
        XCTAssertFalse(app.staticTexts["See it for yourself"].exists, "No Audit mention")

        keepOn.tap()
        XCTAssertTrue(app.optOutSheet.waitForNonExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "1")
    }
}

// MARK: - Helpers

private extension XCUIApplication {

    static func launchedForAnalyticsOptOut(networkAudit: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeAppLock", "NO",
            "-featureFlag.networkAudit", networkAudit ? "YES" : "NO",
            "-featureFlag.accountConnectionGuide", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US"
        ]
        app.launch()
        return app
    }

    var optOutSheet: XCUIElement {
        descendants(matching: .any)["analyticsOptOut.sheet"].firstMatch
    }

    func optOutPage(_ index: Int) -> XCUIElement {
        descendants(matching: .any)["analyticsOptOut.page.\(index)"].firstMatch
    }

    /// Settings › Security & Privacy › Share usage analytics, ON (a previous
    /// run may have left it OFF: switching ON shows no sheet).
    func openAnalyticsToggle(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let settingsTab = tabBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 30), "The Settings tab", file: file, line: line)
        settingsTab.tap()
        XCTAssertTrue(buttons["settings.accounts"].firstMatch.waitForExistence(timeout: 15), "Settings is up", file: file, line: line)

        let toggle = switches["settings.analytics"].firstMatch
        // Short drags (a lazy List: a full swipe can fling the row past the
        // screen and out of the hierarchy), down first, then back up.
        for delta in [-0.25, 0.25] {
            var drags = 0
            while !(toggle.exists && toggle.isHittable) && drags < 12 {
                let start = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                start.press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6 + delta)))
                drags += 1
            }
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Share usage analytics", file: file, line: line)
        if (toggle.value as? String) != "1" {
            tapSwitch(toggle)
        }
        XCTAssertEqual(toggle.value as? String, "1", "Analytics ON to start", file: file, line: line)
        return toggle
    }

    /// Taps the switch itself (tapping the row's label doesn't toggle it).
    func tapSwitch(_ toggle: XCUIElement) {
        let inner = toggle.switches.firstMatch
        if inner.exists {
            inner.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
    }
}
